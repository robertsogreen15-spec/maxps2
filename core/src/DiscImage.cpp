// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/DiscImage.h"
#include "maxps2/Util.h"

#include <zlib.h>

#include <algorithm>
#include <cstdio>
#include <cstring>

namespace maxps2 {

namespace {

constexpr uint32_t kSector = 2048;
constexpr uint32_t kRawSector = 2352;

class FileHandle {
public:
	explicit FileHandle(const std::string &path) { f_ = std::fopen(path.c_str(), "rb"); }
	~FileHandle() {
		if (f_) {
			std::fclose(f_);
		}
	}
	FileHandle(const FileHandle &) = delete;
	FileHandle &operator=(const FileHandle &) = delete;
	bool ok() const { return f_ != nullptr; }
	bool ReadAt(uint64_t offset, void *buf, size_t len) {
		if (!f_ || fseeko(f_, static_cast<off_t>(offset), SEEK_SET) != 0) {
			return false;
		}
		return std::fread(buf, 1, len, f_) == len;
	}
	uint64_t Size() {
		if (!f_ || fseeko(f_, 0, SEEK_END) != 0) {
			return 0;
		}
		return static_cast<uint64_t>(ftello(f_));
	}

private:
	FILE *f_ = nullptr;
};

// Plain 2048-byte sectors (.iso), or raw 2352-byte sectors (.bin) with the user data at `dataOffset`.
class FlatSource final : public SectorSource {
public:
	FlatSource(std::unique_ptr<FileHandle> f, uint64_t size, uint32_t stride, uint32_t dataOffset, std::string name)
		: f_(std::move(f)), size_(size), stride_(stride), dataOffset_(dataOffset), name_(std::move(name)) {}
	bool ReadSectors(uint32_t lba, uint32_t count, uint8_t *out) override {
		if (static_cast<uint64_t>(lba) + count > SectorCount()) {
			return false;
		}
		if (stride_ == kSector) {
			return f_->ReadAt(static_cast<uint64_t>(lba) * kSector, out, static_cast<size_t>(count) * kSector);
		}
		for (uint32_t i = 0; i < count; i++) {
			if (!f_->ReadAt(static_cast<uint64_t>(lba + i) * stride_ + dataOffset_, out + i * kSector, kSector)) {
				return false;
			}
		}
		return true;
	}
	uint64_t SectorCount() const override { return size_ / stride_; }
	std::string FormatName() const override { return name_; }

private:
	std::unique_ptr<FileHandle> f_;
	uint64_t size_;
	uint32_t stride_;
	uint32_t dataOffset_;
	std::string name_;
};

// CSO (compressed ISO, version 1): an index of block offsets, each block raw-deflated or stored.
class CsoSource final : public SectorSource {
public:
	bool Init(std::unique_ptr<FileHandle> f, std::string *error) {
		f_ = std::move(f);
		uint8_t hdr[24];
		if (!f_->ReadAt(0, hdr, sizeof(hdr)) || std::memcmp(hdr, "CISO", 4) != 0) {
			*error = "Not a CSO file.";
			return false;
		}
		totalBytes_ = ReadLE64(hdr + 8);
		blockSize_ = ReadLE32(hdr + 16);
		align_ = hdr[21];
		if (blockSize_ == 0 || blockSize_ % kSector != 0 || blockSize_ > (1u << 20)) {
			*error = "This CSO uses a block size Maxps2 can't read.";
			return false;
		}
		const uint64_t blocks = (totalBytes_ + blockSize_ - 1) / blockSize_;
		index_.resize(blocks + 1);
		std::vector<uint8_t> raw(index_.size() * 4);
		if (!f_->ReadAt(24, raw.data(), raw.size())) {
			*error = "The CSO file is cut short.";
			return false;
		}
		for (size_t i = 0; i < index_.size(); i++) {
			index_[i] = ReadLE32(raw.data() + i * 4);
		}
		block_.resize(blockSize_);
		comp_.resize(blockSize_ + 1024);
		return true;
	}
	bool ReadSectors(uint32_t lba, uint32_t count, uint8_t *out) override {
		for (uint32_t i = 0; i < count; i++) {
			const uint64_t byte = static_cast<uint64_t>(lba + i) * kSector;
			if (byte + kSector > totalBytes_) {
				return false;
			}
			const uint64_t b = byte / blockSize_;
			if (!LoadBlock(b)) {
				return false;
			}
			std::memcpy(out + i * kSector, block_.data() + (byte % blockSize_), kSector);
		}
		return true;
	}
	uint64_t SectorCount() const override { return totalBytes_ / kSector; }
	std::string FormatName() const override { return "CSO"; }

private:
	bool LoadBlock(uint64_t b) {
		if (b == cached_) {
			return true;
		}
		const uint32_t a = index_[b], n = index_[b + 1];
		const bool plain = (a & 0x80000000u) != 0;
		const uint64_t start = static_cast<uint64_t>(a & 0x7FFFFFFFu) << align_;
		const uint64_t end = static_cast<uint64_t>(n & 0x7FFFFFFFu) << align_;
		if (end < start) {
			return false;
		}
		const size_t len = static_cast<size_t>(std::min<uint64_t>(end - start, comp_.size()));
		if (plain) {
			if (!f_->ReadAt(start, block_.data(), std::min<size_t>(len, blockSize_))) {
				return false;
			}
		} else {
			if (!f_->ReadAt(start, comp_.data(), len)) {
				// The last block may be shorter than the aligned gap; read what exists.
				return false;
			}
			z_stream z{};
			if (inflateInit2(&z, -15) != Z_OK) {
				return false;
			}
			z.next_in = comp_.data();
			z.avail_in = static_cast<uInt>(len);
			z.next_out = block_.data();
			z.avail_out = blockSize_;
			const int r = inflate(&z, Z_FINISH);
			inflateEnd(&z);
			if (r != Z_STREAM_END && z.avail_out != 0) {
				return false;
			}
		}
		cached_ = b;
		return true;
	}

	std::unique_ptr<FileHandle> f_;
	uint64_t totalBytes_ = 0;
	uint32_t blockSize_ = 0;
	uint8_t align_ = 0;
	std::vector<uint32_t> index_;
	std::vector<uint8_t> block_, comp_;
	uint64_t cached_ = UINT64_MAX;
};

bool IsSync(const uint8_t *p) {
	static const uint8_t sync[12] = {0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0};
	return std::memcmp(p, sync, 12) == 0;
}

} // namespace

std::unique_ptr<SectorSource> OpenSectorSource(const std::string &path, std::string *error) {
	auto f = std::make_unique<FileHandle>(path);
	if (!f->ok()) {
		*error = "Maxps2 can't open this file. Check that it still exists and that Maxps2 may read it.";
		return nullptr;
	}
	uint8_t magic[4] = {};
	f->ReadAt(0, magic, 4);
	if (std::memcmp(magic, "CISO", 4) == 0) {
		auto cso = std::make_unique<CsoSource>();
		if (!cso->Init(std::move(f), error)) {
			return nullptr;
		}
		return cso;
	}
	if (std::memcmp(magic, "ZISO", 4) == 0) {
		*error = "ZSO compressed images aren't supported yet. Convert it to ISO or CSO first.";
		return nullptr;
	}
	const uint64_t size = f->Size();
	// Raw 2352-byte sectors: look for the sync pattern at sector 16 (the volume descriptor).
	if (size >= 17ull * kRawSector && size % kRawSector == 0) {
		uint8_t raw[kRawSector];
		if (f->ReadAt(16ull * kRawSector, raw, kRawSector) && IsSync(raw)) {
			const uint32_t off = raw[15] == 2 ? 24 : 16;
			return std::make_unique<FlatSource>(std::move(f), size, kRawSector, off, raw[15] == 2 ? "BIN (Mode 2)" : "BIN (Mode 1)");
		}
	}
	if (size >= 17ull * kSector) {
		uint8_t pvd[8];
		if (f->ReadAt(16ull * kSector, pvd, sizeof(pvd)) && pvd[0] == 1 && std::memcmp(pvd + 1, "CD001", 5) == 0) {
			return std::make_unique<FlatSource>(std::move(f), size, kSector, 0, "ISO");
		}
	}
	*error = "This isn't a disc image Maxps2 recognises (ISO, BIN or CSO).";
	return nullptr;
}

bool Iso9660::Open(std::string *error) {
	uint8_t pvd[kSector];
	if (!src_.ReadSectors(16, 1, pvd) || pvd[0] != 1 || std::memcmp(pvd + 1, "CD001", 5) != 0) {
		*error = "The disc image has no ISO 9660 file system.";
		return false;
	}
	const uint8_t *rec = pvd + 156;
	root_.lba = ReadLE32(rec + 2);
	root_.size = ReadLE32(rec + 10);
	root_.dir = true;
	volumeId_ = Trim(std::string(reinterpret_cast<const char *>(pvd + 40), 32));
	open_ = true;
	return true;
}

std::optional<Iso9660::Entry> Iso9660::FindIn(const Entry &dir, const std::string &name) {
	const uint32_t sectors = (dir.size + kSector - 1) / kSector;
	if (sectors == 0 || sectors > 4096) {
		return std::nullopt;
	}
	std::vector<uint8_t> buf(static_cast<size_t>(sectors) * kSector);
	if (!src_.ReadSectors(dir.lba, sectors, buf.data())) {
		return std::nullopt;
	}
	const std::string want = ToUpper(name);
	size_t pos = 0;
	while (pos < buf.size()) {
		const uint8_t len = buf[pos];
		if (len == 0) {
			// Records never cross a sector boundary: skip to the next sector.
			pos = (pos / kSector + 1) * kSector;
			continue;
		}
		if (pos + len > buf.size() || len < 34) {
			break;
		}
		const uint8_t *r = buf.data() + pos;
		const uint8_t nameLen = r[32];
		std::string n(reinterpret_cast<const char *>(r + 33), std::min<size_t>(nameLen, len - 33));
		const size_t semi = n.find(';');
		if (semi != std::string::npos) {
			n.resize(semi);
		}
		if (!n.empty() && n.back() == '.') {
			n.pop_back();
		}
		if (ToUpper(n) == want) {
			Entry e;
			e.lba = ReadLE32(r + 2);
			e.size = ReadLE32(r + 10);
			e.dir = (r[25] & 2) != 0;
			return e;
		}
		pos += len;
	}
	return std::nullopt;
}

std::optional<Iso9660::Entry> Iso9660::Find(const std::string &path) {
	if (!open_) {
		return std::nullopt;
	}
	Entry cur = root_;
	for (const std::string &part : Split(path, '/')) {
		if (part.empty()) {
			continue;
		}
		if (!cur.dir) {
			return std::nullopt;
		}
		auto next = FindIn(cur, part);
		if (!next) {
			return std::nullopt;
		}
		cur = *next;
	}
	return cur;
}

bool Iso9660::FileExists(const std::string &path) {
	return Find(path).has_value();
}

std::optional<std::vector<uint8_t>> Iso9660::ReadFile(const std::string &path, size_t maxBytes) {
	auto e = Find(path);
	if (!e || e->dir || e->size > maxBytes) {
		return std::nullopt;
	}
	const uint32_t sectors = (e->size + kSector - 1) / kSector;
	std::vector<uint8_t> buf(static_cast<size_t>(sectors) * kSector);
	if (sectors > 0 && !src_.ReadSectors(e->lba, sectors, buf.data())) {
		return std::nullopt;
	}
	buf.resize(e->size);
	return buf;
}

} // namespace maxps2
