// SPDX-License-Identifier: GPL-3.0-or-later
#include "test.h"

#include "maxps2/AudioRing.h"
#include "maxps2/DataFolder.h"
#include "maxps2/Gamepad.h"
#include "maxps2/Milestones.h"
#include "maxps2/Settings.h"
#include "maxps2/Storage.h"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>

using namespace maxps2;

namespace {
std::string TempDir(const char *name) {
	std::string d = "/tmp/maxps2-test-" + std::string(name) + "-" + std::to_string(getpid());
	MakeDirs(d);
	return d;
}
bool Down(const PadState &s, PadButton b) { return s.buttons[static_cast<int>(b)]; }
} // namespace

TEST(settings_round_trip) {
	const std::string dir = TempDir("settings");
	Settings s;
	CHECK(LoadSettings(dir + "/settings.json", &s, nullptr)); // Missing file = defaults
	CHECK(!s.setupDone);
	CHECK_EQ(s.keyboard.keys.at(40), PadButton::B);
	s.setupDone = true;
	s.profileName = "Player One";
	s.theme = "emerald";
	s.gameFolders = {"/Volumes/USB/MAXPS2"};
	s.keyboard.keys.clear();
	s.keyboard.keys[49] = PadButton::Start;
	s.gameOptionOverrides["abc"]["ppsspp_frameskip"] = "1";
	CHECK(SaveSettings(dir + "/settings.json", s, nullptr));
	Settings r;
	CHECK(LoadSettings(dir + "/settings.json", &r, nullptr));
	CHECK(r.setupDone);
	CHECK_EQ(r.profileName, std::string("Player One"));
	CHECK_EQ(FindTheme(r.theme).name, std::string("Emerald"));
	CHECK_EQ(r.gameFolders.size(), size_t(1));
	CHECK_EQ(r.keyboard.keys.size(), size_t(1));
	CHECK_EQ(r.keyboard.keys.at(49), PadButton::Start);
	CHECK_EQ(r.gameOptionOverrides["abc"]["ppsspp_frameskip"], std::string("1"));
	// Damaged file: defaults plus a kept copy
	std::string err;
	CHECK(WriteTextFileAtomic(dir + "/settings.json", "{not json", nullptr));
	CHECK(!LoadSettings(dir + "/settings.json", &r, &err));
	CHECK(!r.setupDone);
	CHECK(FileExists(dir + "/settings.json.damaged"));
	CHECK_EQ(FindTheme("nope").id, std::string("midnight"));
	CHECK_EQ(KeyName(36), std::string("Return"));
	CHECK_EQ(std::string(ButtonName(PadButton::L1, true)), std::string("L"));
}

TEST(gamepad_profiles) {
	GamepadState ds4(ProfileFor(0x054C, 0x09CC, "Wireless Controller"));
	CHECK_EQ(ds4.Profile().name, std::string("DualShock 4"));
	ds4.SetButton(2, true); // Cross
	ds4.SetHat(2);          // Right
	ds4.SetAxis(0x30, -1.0);
	ds4.SetAxis(0x34, 0.9); // R2 trigger
	ds4.SetButton(13, true);
	PadState s = ds4.State();
	CHECK(Down(s, PadButton::B));
	CHECK(Down(s, PadButton::Right));
	CHECK(!Down(s, PadButton::Up));
	CHECK(Down(s, PadButton::R2));
	CHECK_EQ(s.leftX, int16_t(-32767));
	CHECK(ds4.GuidePressed());
	ds4.SetHat(7); // Up-left
	s = ds4.State();
	CHECK(Down(s, PadButton::Up) && Down(s, PadButton::Left) && !Down(s, PadButton::Right));
	ds4.SetHat(8); // Centred
	s = ds4.State();
	CHECK(!Down(s, PadButton::Up) && !Down(s, PadButton::Left));

	GamepadState x360(ProfileFor(0x045E, 0x028E, "Controller"));
	x360.SetButton(1, true);  // A = Cross
	x360.SetButton(12, true); // D-pad up is a button on this driver
	s = x360.State();
	CHECK(Down(s, PadButton::B) && Down(s, PadButton::Up));
	CHECK_EQ(ProfileFor(0x1234, 0x5678, "").name, std::string("Game controller"));
	CHECK_EQ(AxisToLibretro(0.1), int16_t(0));
	CHECK_EQ(AxisToLibretro(1.0), int16_t(32767));
}

TEST(audio_ring) {
	AudioRing r(4);
	int16_t in[12] = {1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6};
	r.Push(in, 3);
	CHECK_EQ(r.Buffered(), size_t(3));
	r.Push(in + 6, 3); // Overflows by 2: oldest frames dropped
	CHECK_EQ(r.Buffered(), size_t(4));
	CHECK_EQ(r.Dropped(), uint64_t(2));
	int16_t out[12] = {};
	CHECK_EQ(r.Pull(out, 6), size_t(4));
	CHECK_EQ(out[0], int16_t(3));
	CHECK_EQ(out[6], int16_t(6));
	CHECK_EQ(out[8], int16_t(0)); // Shortfall is silence
	CHECK_EQ(r.Underruns(), uint64_t(1));
	r.Push(in, 1);
	r.Pull(out, 1, 0.5f);
	CHECK_EQ(out[0], int16_t(0)); // 1 * 0.5 truncates
}

TEST(data_folder_slots) {
	DataFolder f(TempDir("data"));
	CHECK(f.Create());
	CHECK(FileExists(f.StatesDir()));
	auto slots = f.StateSlots("game1");
	CHECK_EQ(slots.size(), size_t(5));
	CHECK(!slots[0].used);
	CHECK(WriteTextFileAtomic(f.StateFile("game1", 2), "state", nullptr));
	slots = f.StateSlots("game1");
	CHECK(slots[2].used);
	CHECK_EQ(slots[2].bytes, uint64_t(5));
	CHECK(DataFolder::FolderSize(f.StatesDir()) >= 5);
	CHECK(f.DeleteState("game1", 2));
	CHECK(!f.StateSlots("game1")[2].used);
}

TEST(milestones_from_library) {
	const std::string dir = TempDir("milestones");
	Library lib(dir + "/library.json");
	auto m = ComputeMilestones(lib);
	CHECK(!m.empty());
	for (const auto &x : m) {
		CHECK(!x.earned);
	}
}
