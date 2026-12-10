// SPDX-License-Identifier: GPL-3.0-or-later
#include "test.h"

#include "maxps2/DiscImage.h"
#include "maxps2/GameInfo.h"
#include "maxps2/Library.h"
#include "maxps2/Presets.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <zlib.h>

#include <cstring>
#include <fstream>
#include <map>
#include <unistd.h>

using namespace maxps2;

namespace {

std::string TempDir() {
	static std::string dir;
	if (dir.empty()) {
		char tmpl[] = "/tmp/maxps2test.XXXXXX";
		dir = mkdtemp(tmpl);
	}
	return dir;
}

void PutLE32(uint8_t *p, uint32_t v) {
	for (int i = 0; i < 4; i++) {
		p[i] = static_cast<uint8_t>(v >> (8 * i));
	}
}
void PutBoth32(uint8_t *p, uint32_t v) {
	PutLE32(p, v);
	for (int i = 0; i < 4; i++) {
		p[4 + i] = static_cast<uint8_t>(v >> (8 * (3 - i)));
	}
}

size_t DirRecord(uint8_t *p, const std::string &name, uint32_t lba, uint32_t size, bool dir) {
	const size_t nameLen = name.size();
	size_t len = 33 + nameLen;
	if (len & 1) {
		len++;
	}
	std::memset(p, 0, len);
	p[0] = static_cast<uint8_t>(len);
	PutBoth32(p + 2, lba);
	PutBoth32(p + 10, size);
	p[25] = dir ? 2 : 0;
	p[28] = 1;
	p[32] = static_cast<uint8_t>(nameLen);
	std::memcpy(p + 33, name.data(), nameLen);
	return len;
}

// Builds a small ISO 9660 image. Files may sit in one subdirectory level ("DIR/FILE").
std::vector<uint8_t> MakeIso(const std::map<std::string, std::string> &files) {
	std::map<std::string, std::map<std::string, std::string>> tree; // dir ("" = root) -> files
	for (const auto &kv : files) {
		const size_t slash = kv.first.find('/');
		if (slash == std::string::npos) {
			tree[""][kv.first] = kv.second;
		} else {
			tree[kv.first.substr(0, slash)][kv.first.substr(slash + 1)] = kv.second;
		}
	}
	std::vector<std::string> subdirs;
	for (const auto &d : tree) {
		if (!d.first.empty()) {
			subdirs.push_back(d.first);
		}
	}
	uint32_t next = 18; // root directory
	const uint32_t rootLba = next++;
	std::map<std::string, uint32_t> dirLba;
	for (const auto &d : subdirs) {
		dirLba[d] = next++;
	}
	std::map<std::string, uint32_t> fileLba;
	for (const auto &kv : files) {
		fileLba[kv.first] = next;
		next += static_cast<uint32_t>((kv.second.size() + 2047) / 2048);
		if (kv.second.empty()) {
			next++;
		}
	}
	std::vector<uint8_t> img(static_cast<size_t>(next) * 2048, 0);
	uint8_t *pvd = &img[16 * 2048];
	pvd[0] = 1;
	std::memcpy(pvd + 1, "CD001", 5);
	pvd[6] = 1;
	std::memset(pvd + 40, ' ', 32);
	std::memcpy(pvd + 40, "TESTDISC", 8);
	DirRecord(pvd + 156, std::string(1, '\0'), rootLba, 2048, true);
	uint8_t *term = &img[17 * 2048];
	term[0] = 255;
	std::memcpy(term + 1, "CD001", 5);

	auto writeDir = [&](uint32_t lba, uint32_t parent, const std::string &dirName) {
		uint8_t *p = &img[static_cast<size_t>(lba) * 2048];
		size_t pos = 0;
		pos += DirRecord(p + pos, std::string(1, '\0'), lba, 2048, true);
		pos += DirRecord(p + pos, std::string(1, '\1'), parent, 2048, true);
		if (dirName.empty()) {
			for (const auto &d : subdirs) {
				pos += DirRecord(p + pos, d, dirLba[d], 2048, true);
			}
		}
		for (const auto &f : tree[dirName]) {
			const std::string full = dirName.empty() ? f.first : dirName + "/" + f.first;
			pos += DirRecord(p + pos, f.first + ";1", fileLba[full], static_cast<uint32_t>(f.second.size()), false);
		}
	};
	writeDir(rootLba, rootLba, "");
	for (const auto &d : subdirs) {
		writeDir(dirLba[d], rootLba, d);
	}
	for (const auto &kv : files) {
		std::memcpy(&img[static_cast<size_t>(fileLba[kv.first]) * 2048], kv.second.data(), kv.second.size());
	}
	return img;
}

std::string MakeSfo(const std::vector<std::pair<std::string, std::string>> &kv) {
	std::string keys, data;
	std::vector<uint8_t> index;
	for (const auto &e : kv) {
		uint8_t ent[16] = {};
		ent[0] = static_cast<uint8_t>(keys.size());
		ent[1] = static_cast<uint8_t>(keys.size() >> 8);
		ent[2] = 0x04;
		ent[3] = 0x02;
		PutLE32(ent + 4, static_cast<uint32_t>(e.second.size() + 1));
		PutLE32(ent + 8, static_cast<uint32_t>(e.second.size() + 1));
		PutLE32(ent + 12, static_cast<uint32_t>(data.size()));
		index.insert(index.end(), ent, ent + 16);
		keys += e.first;
		keys += '\0';
		data += e.second;
		data += '\0';
	}
	uint8_t hdr[20] = {0, 'P', 'S', 'F', 1, 1, 0, 0};
	const uint32_t keyStart = 20 + static_cast<uint32_t>(index.size());
	PutLE32(hdr + 8, keyStart);
	PutLE32(hdr + 12, keyStart + static_cast<uint32_t>(keys.size()));
	PutLE32(hdr + 16, static_cast<uint32_t>(kv.size()));
	std::string out(reinterpret_cast<char *>(hdr), 20);
	out.append(index.begin(), index.end());
	out += keys;
	out += data;
	return out;
}

std::string WriteFile(const std::string &name, const std::vector<uint8_t> &bytes) {
	const std::string path = JoinPath(TempDir(), name);
	MakeDirs(ParentDirOf(path));
	std::ofstream out(path, std::ios::binary);
	out.write(reinterpret_cast<const char *>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
	return path;
}

std::vector<uint8_t> ToRawBin(const std::vector<uint8_t> &iso, uint8_t mode) {
	std::vector<uint8_t> out;
	const size_t n = iso.size() / 2048;
	for (size_t i = 0; i < n; i++) {
		uint8_t s[2352] = {};
		static const uint8_t sync[12] = {0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0};
		std::memcpy(s, sync, 12);
		s[15] = mode;
		std::memcpy(s + (mode == 2 ? 24 : 16), &iso[i * 2048], 2048);
		out.insert(out.end(), s, s + 2352);
	}
	return out;
}

std::vector<uint8_t> ToCso(const std::vector<uint8_t> &iso, uint32_t blockSize) {
	const size_t blocks = (iso.size() + blockSize - 1) / blockSize;
	std::vector<uint8_t> out(24 + (blocks + 1) * 4, 0);
	std::memcpy(out.data(), "CISO", 4);
	PutLE32(&out[4], 24);
	PutLE32(&out[8], static_cast<uint32_t>(iso.size()));
	PutLE32(&out[16], blockSize);
	out[20] = 1;
	std::vector<uint32_t> idx;
	for (size_t b = 0; b < blocks; b++) {
		idx.push_back(static_cast<uint32_t>(out.size()));
		const uint8_t *src = &iso[b * blockSize];
		const size_t len = std::min<size_t>(blockSize, iso.size() - b * blockSize);
		if (b % 3 == 2) { // Mix in stored blocks.
			idx.back() |= 0x80000000u;
			out.insert(out.end(), src, src + len);
			continue;
		}
		std::vector<uint8_t> comp(compressBound(static_cast<uLong>(len)) + 64);
		z_stream z{};
		deflateInit2(&z, 9, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY);
		z.next_in = const_cast<uint8_t *>(src);
		z.avail_in = static_cast<uInt>(len);
		z.next_out = comp.data();
		z.avail_out = static_cast<uInt>(comp.size());
		deflate(&z, Z_FINISH);
		comp.resize(z.total_out);
		deflateEnd(&z);
		out.insert(out.end(), comp.begin(), comp.end());
	}
	idx.push_back(static_cast<uint32_t>(out.size()));
	for (size_t i = 0; i < idx.size(); i++) {
		PutLE32(&out[24 + i * 4], idx[i]);
	}
	return out;
}

std::vector<uint8_t> Ps2Iso() {
	return MakeIso({{"SYSTEM.CNF", "BOOT2 = cdrom0:\\SLUS_203.12;1\r\nVER = 1.01\r\nVMODE = NTSC\r\n"},
					{"SLUS_203.12", std::string(5000, 'x')}});
}

std::vector<uint8_t> PspIso() {
	return MakeIso({{"PSP_GAME/PARAM.SFO",
					 MakeSfo({{"CATEGORY", "UG"}, {"DISC_ID", "ULUS10041"}, {"DISC_VERSION", "1.02"},
							  {"TITLE", "Test Racer Portable"}})},
					{"UMD_DATA.BIN", "ULUS-10041|0000000000000001|0001|G"}});
}

} // namespace

TEST(sfo_parses_strings) {
	const std::string s = MakeSfo({{"TITLE", "Hello"}, {"DISC_ID", "ULES00001"}});
	auto kv = ParseSfo(std::vector<uint8_t>(s.begin(), s.end()));
	CHECK(kv.has_value());
	CHECK_EQ((*kv)["TITLE"], std::string("Hello"));
	CHECK_EQ((*kv)["DISC_ID"], std::string("ULES00001"));
	CHECK(!ParseSfo({1, 2, 3}).has_value());
}

TEST(system_cnf_serials) {
	CHECK_EQ(*ParseSystemCnf("BOOT2 = cdrom0:\\SLUS_203.12;1\nVER = 1.00"), std::string("SLUS-20312"));
	CHECK_EQ(*ParseSystemCnf("boot2=cdrom0:\\SCES_500.51;1"), std::string("SCES-50051"));
	bool ps1 = false;
	CHECK(!ParseSystemCnf("BOOT = cdrom:\\SCUS_944.26;1", &ps1).has_value());
	CHECK(ps1);
}

TEST(regions) {
	CHECK_EQ(RegionFromSerial("SLUS-20312"), std::string("USA"));
	CHECK_EQ(RegionFromSerial("SCES-50051"), std::string("Europe"));
	CHECK_EQ(RegionFromSerial("SLPS-25001"), std::string("Japan"));
	CHECK_EQ(RegionFromSerial("ULJM-05001"), std::string("Japan"));
	CHECK_EQ(RegionFromSerial("NPUH-10001"), std::string("USA"));
	CHECK_EQ(RegionFromSerial("SLKA-25001"), std::string("Korea"));
}

TEST(identify_ps2_iso) {
	const std::string p = WriteFile("ps2/Game.iso", Ps2Iso());
	auto r = IdentifyGame(p);
	CHECK(r.game.has_value());
	if (r.game) {
		CHECK(r.game->system == GameSystem::PS2);
		CHECK_EQ(r.game->serial, std::string("SLUS-20312"));
		CHECK_EQ(r.game->region, std::string("USA"));
		CHECK_EQ(r.game->format, std::string("ISO"));
		CHECK_EQ(r.game->discVersion, std::string("1.01"));
		CHECK_EQ(r.game->title, std::string("Game"));
	}
}

TEST(identify_psp_iso_and_cso) {
	const auto iso = PspIso();
	for (const auto &[name, bytes] :
		 std::vector<std::pair<std::string, std::vector<uint8_t>>>{{"psp/a.iso", iso}, {"psp/a.cso", ToCso(iso, 2048)},
																	{"psp/b.cso", ToCso(iso, 8192)}}) {
		auto r = IdentifyGame(WriteFile(name, bytes));
		CHECK(r.game.has_value());
		if (r.game) {
			CHECK(r.game->system == GameSystem::PSP);
			CHECK_EQ(r.game->serial, std::string("ULUS-10041"));
			CHECK_EQ(r.game->title, std::string("Test Racer Portable"));
			CHECK(r.game->titleFromDisc);
			CHECK_EQ(r.game->region, std::string("USA"));
		} else {
			std::printf("  %s: %s\n", name.c_str(), r.error.c_str());
		}
	}
}

TEST(identify_raw_bin_modes) {
	for (uint8_t mode : {1, 2}) {
		auto r = IdentifyGame(WriteFile("ps2/raw" + std::to_string(mode) + ".bin", ToRawBin(Ps2Iso(), mode)));
		CHECK(r.game.has_value());
		if (r.game) {
			CHECK(r.game->system == GameSystem::PS2);
			CHECK_EQ(r.game->serial, std::string("SLUS-20312"));
		}
	}
}

TEST(identify_rejects_ps1_and_junk) {
	auto ps1 = IdentifyGame(WriteFile("x/ps1.iso", MakeIso({{"SYSTEM.CNF", "BOOT = cdrom:\\SCUS_944.26;1\n"}})));
	CHECK(!ps1.game.has_value());
	CHECK(ps1.error.find("PlayStation 1") != std::string::npos);
	auto junk = IdentifyGame(WriteFile("x/junk.iso", std::vector<uint8_t>(100000, 7)));
	CHECK(!junk.game.has_value());
	CHECK(!junk.error.empty());
	auto none = IdentifyGame(JoinPath(TempDir(), "does-not-exist.iso"));
	CHECK(!none.game.has_value());
}

TEST(identify_pbp) {
	const std::string sfo = MakeSfo({{"CATEGORY", "MG"}, {"DISC_ID", "NPUH10001"}, {"TITLE", "Homebrew Hero"}});
	std::vector<uint8_t> pbp(40, 0);
	std::memcpy(pbp.data(), "\0PBP", 4);
	PutLE32(&pbp[4], 0x10000);
	PutLE32(&pbp[8], 40);
	for (int i = 3; i < 10; i++) {
		PutLE32(&pbp[i * 4], static_cast<uint32_t>(40 + sfo.size()));
	}
	pbp.insert(pbp.end(), sfo.begin(), sfo.end());
	auto r = IdentifyGame(WriteFile("psp/GAME/HERO/EBOOT.PBP", pbp));
	CHECK(r.game.has_value());
	if (r.game) {
		CHECK(r.game->system == GameSystem::PSP);
		CHECK_EQ(r.game->title, std::string("Homebrew Hero"));
		CHECK_EQ(r.game->serial, std::string("NPUH-10001"));
	}
}

TEST(library_scan_save_load) {
	const std::string root = JoinPath(TempDir(), "drive");
	WriteFile("drive/PS2/Racer.iso", Ps2Iso());
	WriteFile("drive/PS2/Racer copy.iso", Ps2Iso());
	WriteFile("drive/PSP/Portable.cso", ToCso(PspIso(), 2048));
	WriteFile("drive/._Portable.cso", std::vector<uint8_t>(10, 0)); // macOS resource fork on FAT drives
	WriteFile("drive/notes.txt", std::vector<uint8_t>(10, 'a'));
	WriteFile("drive/broken.iso", std::vector<uint8_t>(50000, 1));

	TitleDatabase db;
	db.Add("SLUS-20312", "Racer Deluxe");
	const std::string libPath = JoinPath(TempDir(), "data/library.json");
	Library lib(libPath);
	lib.SetTitleDatabase(&db);
	lib.SetClock([] { return int64_t{1000}; });
	std::string err;
	CHECK(lib.Load(&err));
	ScanReport rep = lib.ScanFolder(root);
	CHECK_EQ(rep.added, 3);
	CHECK_EQ(rep.duplicates, 1);
	CHECK_EQ(rep.problems.size(), size_t{1});
	CHECK(lib.Save(&err));

	ScanReport again = lib.ScanFolder(root);
	CHECK_EQ(again.added, 0);
	CHECK_EQ(again.alreadyInLibrary, 3);

	Library lib2(libPath);
	CHECK(lib2.Load(&err));
	CHECK_EQ(lib2.Entries().size(), size_t{3});
	LibraryFilter f;
	f.system = GameSystem::PS2;
	auto ps2 = lib2.Query(f);
	CHECK_EQ(ps2.size(), size_t{2});
	CHECK_EQ(ps2[0]->DisplayTitle(), std::string("Racer Deluxe"));
	f = LibraryFilter{};
	f.search = "portable";
	CHECK_EQ(lib2.Query(f).size(), size_t{1});
	f.search = "slus-203";
	CHECK_EQ(lib2.Query(f).size(), size_t{2});

	const std::string id = lib2.Entries()[0].id;
	lib2.RecordSession(id, 5000, 120);
	CHECK_EQ(lib2.Find(id)->sessions, 1u);
	CHECK_EQ(lib2.RecentlyPlayed(5).size(), size_t{1});
	CHECK(lib2.Remove(id));
	CHECK(FileExists(JoinPath(root, "PS2/Racer.iso"))); // Removing never deletes the game file.
	CHECK(lib2.MissingFiles().empty());
}

TEST(library_damaged_file) {
	const std::string p = JoinPath(TempDir(), "bad/library.json");
	WriteTextFileAtomic(p, "{not json", nullptr);
	Library lib(p);
	std::string err;
	CHECK(!lib.Load(&err));
	CHECK(!err.empty());
	CHECK(FileExists(p + ".damaged"));
}

TEST(presets_map_to_core_options) {
	auto psp = CoreOptionsFor(GameSystem::PSP, "balanced");
	CHECK_EQ(psp["ppsspp_internal_resolution"], std::string("960x544"));
	CHECK_EQ(psp["ppsspp_backend"], std::string("opengl"));
	auto ps2 = CoreOptionsFor(GameSystem::PS2, "max_performance", {{"play_res_multi", "4x"}});
	CHECK_EQ(ps2["play_res_multi"], std::string("4x"));
	CHECK_EQ(AllPresets().size(), size_t{5});
	CHECK(FindPreset("compatibility") != nullptr);
}

TEST(hardware_recommendation) {
	HardwareProfile irisPro{"iMac16,2", "i5-5675R", 4, 4, 8ull << 30, "Intel Iris Pro Graphics 6200", "4.1", "10.12.5"};
	HardwareProfile hd6000{"iMac16,1", "i5-5250U", 2, 4, 8ull << 30, "Intel HD Graphics 6000", "4.1", "10.12.5"};
	CHECK(ClassifyHardware(irisPro) == HardwareTier::Balanced);
	CHECK(ClassifyHardware(hd6000) == HardwareTier::Minimum);
	CHECK_EQ(RecommendedPreset(irisPro, GameSystem::PSP), std::string("balanced"));
	CHECK_EQ(RecommendedPreset(hd6000, GameSystem::PS2), std::string("max_performance"));
}

TEST(util_text) {
	CHECK_EQ(SanitizeText("A\x01" "B\xff" "C"), std::string("ABC"));
	CHECK_EQ(FileExtensionLower("/a/B.ISO"), std::string(".iso"));
	CHECK_EQ(FileStemOf("/a/Game.cso"), std::string("Game"));
	CHECK_EQ(HashId("x").size(), size_t{16});
	CHECK_EQ(FormatBytes(1536), std::string("1.50 KB"));
}
