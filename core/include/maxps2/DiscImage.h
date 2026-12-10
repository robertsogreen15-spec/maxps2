// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: reading game disc images (ISO, raw BIN, CSO) without loading them into memory.
#pragma once

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace maxps2 {

// A random-access source of 2048-byte user-data sectors.
class SectorSource {
public:
	virtual ~SectorSource() = default;
	// Reads `count` 2048-byte sectors starting at `lba` into `out`. Returns false past the end or on I/O error.
	virtual bool ReadSectors(uint32_t lba, uint32_t count, uint8_t *out) = 0;
	virtual uint64_t SectorCount() const = 0;
	virtual std::string FormatName() const = 0;
};

// Opens .iso, raw .bin (2352-byte MODE1 or MODE2 sectors) and .cso images. Returns nullptr and sets `error`
// when the file is not one of those.
std::unique_ptr<SectorSource> OpenSectorSource(const std::string &path, std::string *error);

// A minimal ISO 9660 reader: enough to find and read a file by path, which is all identification needs.
class Iso9660 {
public:
	explicit Iso9660(SectorSource &src) : src_(src) {}
	bool Open(std::string *error);
	// Path like "SYSTEM.CNF" or "PSP_GAME/PARAM.SFO"; case-insensitive; ";1" version suffixes ignored.
	std::optional<std::vector<uint8_t>> ReadFile(const std::string &path, size_t maxBytes = 1 << 20);
	bool FileExists(const std::string &path);
	const std::string &VolumeId() const { return volumeId_; }

private:
	struct Entry {
		uint32_t lba = 0;
		uint32_t size = 0;
		bool dir = false;
	};
	std::optional<Entry> Find(const std::string &path);
	std::optional<Entry> FindIn(const Entry &dir, const std::string &name);

	SectorSource &src_;
	Entry root_;
	std::string volumeId_;
	bool open_ = false;
};

} // namespace maxps2
