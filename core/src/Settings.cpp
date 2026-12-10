// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Settings.h"
#include "maxps2/Storage.h"

#include <nlohmann/json.hpp>

#include <algorithm>

namespace maxps2 {

using nlohmann::json;

const std::vector<Theme> &BuiltInThemes() {
	static const std::vector<Theme> themes = {
		{"midnight", "Midnight", 0x0D1117, 0x161B22, 0x21262D, 0x2F81F7, 0xF0F6FC, 0x8B949E},
		{"crimson", "Crimson", 0x140A0C, 0x1F1013, 0x2B171B, 0xE5484D, 0xFBEFF0, 0xA8898D},
		{"emerald", "Emerald", 0x07130E, 0x0E1F17, 0x153024, 0x2FBF71, 0xEEF8F2, 0x86A796},
		{"violet", "Violet", 0x100C1A, 0x191327, 0x241B38, 0x8E6CEF, 0xF3F0FB, 0x9A92B0},
		{"daylight", "Daylight", 0xF2F3F5, 0xFFFFFF, 0xE4E7EB, 0x0A66C2, 0x1B1F24, 0x5E6772},
	};
	return themes;
}

const Theme &FindTheme(const std::string &id) {
	for (const auto &t : BuiltInThemes()) {
		if (t.id == id) {
			return t;
		}
	}
	return BuiltInThemes().front();
}

KeyboardMap DefaultKeyboardMap() {
	KeyboardMap m;
	m.keys = {
		{126, PadButton::Up}, {125, PadButton::Down}, {123, PadButton::Left}, {124, PadButton::Right},
		{40, PadButton::B},     // K = Cross
		{37, PadButton::A},     // L = Circle
		{38, PadButton::Y},     // J = Square
		{34, PadButton::X},     // I = Triangle
		{12, PadButton::L1},    // Q
		{14, PadButton::R1},    // E
		{18, PadButton::L2},    // 1
		{20, PadButton::R2},    // 3
		{6, PadButton::L3},     // Z
		{8, PadButton::R3},     // C
		{36, PadButton::Start}, // Return
		{48, PadButton::Select} // Tab
	};
	return m;
}

std::string KeyName(int code) {
	static const std::map<int, std::string> names = {
		{0, "A"},     {1, "S"},          {2, "D"},           {3, "F"},          {4, "H"},         {5, "G"},
		{6, "Z"},     {7, "X"},          {8, "C"},           {9, "V"},          {11, "B"},        {12, "Q"},
		{13, "W"},    {14, "E"},         {15, "R"},          {16, "Y"},         {17, "T"},        {18, "1"},
		{19, "2"},    {20, "3"},         {21, "4"},          {22, "6"},         {23, "5"},        {25, "9"},
		{26, "7"},    {28, "8"},         {29, "0"},          {31, "O"},         {32, "U"},        {34, "I"},
		{35, "P"},    {36, "Return"},    {37, "L"},          {38, "J"},         {40, "K"},        {41, ";"},
		{43, ","},    {44, "/"},         {45, "N"},          {46, "M"},         {47, "."},        {48, "Tab"},
		{49, "Space"}, {51, "Delete"},   {53, "Escape"},     {56, "Shift"},     {60, "Right Shift"},
		{123, "Left Arrow"}, {124, "Right Arrow"}, {125, "Down Arrow"}, {126, "Up Arrow"}};
	auto it = names.find(code);
	return it != names.end() ? it->second : "Key " + std::to_string(code);
}

const char *ButtonName(PadButton b, bool psp) {
	switch (b) {
	case PadButton::B: return "Cross";
	case PadButton::A: return "Circle";
	case PadButton::Y: return "Square";
	case PadButton::X: return "Triangle";
	case PadButton::Up: return "Up";
	case PadButton::Down: return "Down";
	case PadButton::Left: return "Left";
	case PadButton::Right: return "Right";
	case PadButton::Start: return "Start";
	case PadButton::Select: return "Select";
	case PadButton::L1: return psp ? "L" : "L1";
	case PadButton::R1: return psp ? "R" : "R1";
	case PadButton::L2: return "L2";
	case PadButton::R2: return "R2";
	case PadButton::L3: return "L3";
	case PadButton::R3: return "R3";
	default: return "?";
	}
}

namespace {
template <typename T> void Get(const json &j, const char *key, T *out) {
	auto it = j.find(key);
	if (it != j.end() && !it->is_null()) {
		try {
			*out = it->get<T>();
		} catch (const json::exception &) {
			// Keep the default for a value of the wrong type.
		}
	}
}
} // namespace

bool LoadSettings(const std::string &path, Settings *s, std::string *error) {
	*s = Settings();
	std::string text;
	if (!ReadTextFile(path, &text)) {
		return true; // First run: defaults.
	}
	json j = json::parse(text, nullptr, false);
	if (j.is_discarded() || !j.is_object()) {
		CopyFile(path, path + ".damaged", nullptr);
		if (error) {
			*error = "Settings file was damaged; a copy was kept as settings.json.damaged and defaults are in use.";
		}
		return false;
	}
	Get(j, "setupDone", &s->setupDone);
	Get(j, "profileName", &s->profileName);
	Get(j, "profilePicture", &s->profilePicture);
	Get(j, "theme", &s->theme);
	Get(j, "dashboard", &s->dashboard);
	int version = 1;
	Get(j, "version", &version);
	Get(j, "startupSound", &s->startupSound);
	Get(j, "startupSoundFile", &s->startupSoundFile);
	Get(j, "menuSounds", &s->menuSounds);
	Get(j, "soundVolume", &s->soundVolume);
	if (version < 2) {
		// 0.1.0 played the chime and menu sounds by default; people found them too much. Start quiet.
		s->startupSound = false;
		s->menuSounds = false;
	}
	Get(j, "backgroundDim", &s->backgroundDim);
	Get(j, "appIconPicture", &s->appIconPicture);
	Get(j, "customPictures", &s->customPictures);
	Get(j, "avatarFile", &s->avatarFile);
	Get(j, "avatarAnimation", &s->avatarAnimation);
	Get(j, "showAvatar", &s->showAvatar);
	Get(j, "introVideo", &s->introVideo);
	Get(j, "introSound", &s->introSound);
	Get(j, "movieFolders", &s->movieFolders);
	Get(j, "moviePositions", &s->moviePositions);
	Get(j, "homeMusic", &s->homeMusic);
	Get(j, "homeMusicFile", &s->homeMusicFile);
	Get(j, "homeMusicVolume", &s->homeMusicVolume);
	Get(j, "gameFolders", &s->gameFolders);
	Get(j, "rescanOnStart", &s->rescanOnStart);
	Get(j, "defaultPresetPs2", &s->defaultPresetPs2);
	Get(j, "defaultPresetPsp", &s->defaultPresetPsp);
	Get(j, "fullscreenOnStart", &s->fullscreenOnStart);
	Get(j, "keepAspect", &s->keepAspect);
	Get(j, "performanceOverlay", &s->performanceOverlay);
	Get(j, "pauseWhenInBackground", &s->pauseWhenInBackground);
	Get(j, "volume", &s->volume);
	Get(j, "gameOptionOverrides", &s->gameOptionOverrides);
	auto kb = j.find("keyboard");
	if (kb != j.end() && kb->is_object()) {
		KeyboardMap m;
		m.keys.clear();
		auto keys = kb->find("keys");
		if (keys != kb->end() && keys->is_object()) {
			for (auto it = keys->begin(); it != keys->end(); ++it) {
				try {
					const int code = std::stoi(it.key());
					const int b = it.value().get<int>();
					if (b >= 0 && b < static_cast<int>(PadButton::Count)) {
						m.keys[code] = static_cast<PadButton>(b);
					}
				} catch (...) {
				}
			}
		}
		Get(*kb, "stickUp", &m.stickUp);
		Get(*kb, "stickDown", &m.stickDown);
		Get(*kb, "stickLeft", &m.stickLeft);
		Get(*kb, "stickRight", &m.stickRight);
		if (!m.keys.empty()) {
			s->keyboard = m;
		}
	}
	if (s->volume < 0 || s->volume > 1) {
		s->volume = 1.0;
	}
	s->soundVolume = std::min(1.0, std::max(0.0, s->soundVolume));
	s->backgroundDim = std::min(1.0, std::max(0.0, s->backgroundDim));
	return true;
}

bool SaveSettings(const std::string &path, const Settings &s, std::string *error) {
	json j;
	j["version"] = s.version;
	j["setupDone"] = s.setupDone;
	j["profileName"] = s.profileName;
	j["profilePicture"] = s.profilePicture;
	j["theme"] = s.theme;
	j["dashboard"] = s.dashboard;
	j["startupSound"] = s.startupSound;
	j["startupSoundFile"] = s.startupSoundFile;
	j["menuSounds"] = s.menuSounds;
	j["soundVolume"] = s.soundVolume;
	j["backgroundDim"] = s.backgroundDim;
	j["appIconPicture"] = s.appIconPicture;
	j["customPictures"] = s.customPictures;
	j["avatarFile"] = s.avatarFile;
	j["avatarAnimation"] = s.avatarAnimation;
	j["showAvatar"] = s.showAvatar;
	j["introVideo"] = s.introVideo;
	j["introSound"] = s.introSound;
	j["movieFolders"] = s.movieFolders;
	j["moviePositions"] = s.moviePositions;
	j["homeMusic"] = s.homeMusic;
	j["homeMusicFile"] = s.homeMusicFile;
	j["homeMusicVolume"] = s.homeMusicVolume;
	j["gameFolders"] = s.gameFolders;
	j["rescanOnStart"] = s.rescanOnStart;
	j["defaultPresetPs2"] = s.defaultPresetPs2;
	j["defaultPresetPsp"] = s.defaultPresetPsp;
	j["fullscreenOnStart"] = s.fullscreenOnStart;
	j["keepAspect"] = s.keepAspect;
	j["performanceOverlay"] = s.performanceOverlay;
	j["pauseWhenInBackground"] = s.pauseWhenInBackground;
	j["volume"] = s.volume;
	j["gameOptionOverrides"] = s.gameOptionOverrides;
	json keys = json::object();
	for (const auto &kv : s.keyboard.keys) {
		keys[std::to_string(kv.first)] = static_cast<int>(kv.second);
	}
	j["keyboard"] = {{"keys", keys},
					 {"stickUp", s.keyboard.stickUp},
					 {"stickDown", s.keyboard.stickDown},
					 {"stickLeft", s.keyboard.stickLeft},
					 {"stickRight", s.keyboard.stickRight}};
	return WriteTextFileAtomic(path, j.dump(2), error);
}

} // namespace maxps2
