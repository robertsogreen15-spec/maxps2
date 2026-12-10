// SPDX-License-Identifier: GPL-3.0-or-later
// 0.1.1: settings migration, Mod Center (PSP cheats, texture packs), Entertainment Center (movie files).
#include "test.h"

#include "maxps2/Mods.h"
#include "maxps2/Movies.h"
#include "maxps2/Settings.h"
#include "maxps2/Storage.h"

#include <cstdlib>
#include <string>
#include <unistd.h>

using namespace maxps2;

namespace {
std::string Tmp(const char *name) {
	std::string d = "/tmp/maxps2-extra-" + std::string(name) + "-" + std::to_string(getpid());
	MakeDirs(d);
	return d;
}
} // namespace

TEST(settings_v1_starts_quiet) {
	const std::string dir = Tmp("v1");
	// A 0.1.0 settings file had the chime on.
	CHECK(WriteTextFileAtomic(dir + "/settings.json", R"({"version":1,"startupSound":true,"theme":"crimson"})", nullptr));
	Settings s;
	CHECK(LoadSettings(dir + "/settings.json", &s, nullptr));
	CHECK(!s.startupSound);
	CHECK(!s.menuSounds);
	CHECK_EQ(s.theme, std::string("crimson"));
	// From version 2 on, the user's choice sticks.
	s.startupSound = true;
	s.menuSounds = true;
	s.backgroundPicture = "/x/bg.gif";
	s.customPictures["home:psp"] = "/x/psp.gif";
	s.movieFolders = {"/Movies"};
	s.moviePositions["/Movies/a.mp4"] = 61.5;
	CHECK(SaveSettings(dir + "/settings.json", s, nullptr));
	Settings r;
	CHECK(LoadSettings(dir + "/settings.json", &r, nullptr));
	CHECK(r.startupSound);
	CHECK(r.menuSounds);
	CHECK_EQ(r.backgroundPicture, std::string("/x/bg.gif"));
	CHECK_EQ(r.customPictures["home:psp"], std::string("/x/psp.gif"));
	CHECK_EQ(r.movieFolders.size(), size_t(1));
	CHECK(r.moviePositions["/Movies/a.mp4"] > 61);
}

TEST(psp_mod_paths) {
	CHECK_EQ(PspGameId("ULUS-10041"), std::string("ULUS10041"));
	CHECK_EQ(PspGameId("ucjs 10041"), std::string("UCJS10041"));
	CHECK_EQ(PspCheatFile("/d/saved-data/PSP", "ULUS10041"), std::string("/d/saved-data/PSP/PSP/Cheats/ULUS10041.ini"));
	CHECK_EQ(PspTextureDir("/d/saved-data/PSP", "ULUS10041"), std::string("/d/saved-data/PSP/PSP/TEXTURES/ULUS10041"));
	const std::string dir = Tmp("tex");
	CHECK(!HasTexturePack(dir));
	MakeDirs(dir + "/pack");
	CHECK(WriteTextFileAtomic(dir + "/pack/textures.ini", "[options]\nhash = quick\n", nullptr));
	CHECK(HasTexturePack(dir)); // One folder down, as zips often unpack
}

TEST(cwcheat_files) {
	const std::string text = "_S ULUS-10041\r\n_G Test Game\r\n_C0 Infinite Health\r\n_L 0x20012345 0x00000063\r\n"
							 "_C1 Max Money\r\n_L 0x20000010 0x0098967F\r\n// note\r\n";
	CheatFile f = ParseCheatFile(text);
	CHECK_EQ(f.header.size(), size_t(2));
	CHECK_EQ(f.cheats.size(), size_t(2));
	CHECK(!f.cheats[0].enabled);
	CHECK(f.cheats[1].enabled);
	CHECK_EQ(f.cheats[1].name, std::string("Max Money"));
	CHECK_EQ(f.cheats[1].lines.size(), size_t(2));
	f.cheats[0].enabled = true;
	CheatFile again = ParseCheatFile(FormatCheatFile(f));
	CHECK(again.cheats[0].enabled);
	CHECK_EQ(again.cheats[0].lines[0], std::string("_L 0x20012345 0x00000063"));
	Cheat c;
	std::string err;
	CHECK(CheatFromCodes("Moon jump", "0x2001 0x63\n_L 0x10000000 0xFFFF\n", &c, &err));
	CHECK_EQ(c.lines.size(), size_t(2));
	CHECK_EQ(c.lines[0], std::string("_L 0x00002001 0x00000063"));
	CHECK(!CheatFromCodes("Bad", "hello world", &c, &err));
	CHECK(!err.empty());
	CHECK(!CheatFromCodes("", "0x1 0x2", &c, &err));
	CheatFile other = ParseCheatFile("_C1 Max Money\n_L 0x1 0x2\n_C1 New One\n_L 0x3 0x4\n");
	CHECK_EQ(MergeCheats(&f, other), 1);
	CHECK(!f.cheats.back().enabled);
}

TEST(movie_folders) {
	const std::string dir = Tmp("movies");
	MakeDirs(dir + "/Season 1");
	WriteTextFileAtomic(dir + "/b_movie.mp4", "x", nullptr);
	WriteTextFileAtomic(dir + "/Season 1/A.Show.m4v", "xy", nullptr);
	WriteTextFileAtomic(dir + "/notes.txt", "x", nullptr);
	WriteTextFileAtomic(dir + "/clip.mkv", "x", nullptr);
	auto m = ScanMovieFolders({dir, dir});
	CHECK_EQ(m.size(), size_t(2));
	CHECK_EQ(m[0].title, std::string("A Show"));
	CHECK_EQ(m[1].title, std::string("b movie"));
	CHECK_EQ(m[0].bytes, uint64_t(2));
}

