// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: app-wide settings, stored as JSON in the user's Application Support folder.
#pragma once

#include "maxps2/LibretroHost.h"

#include <map>
#include <string>
#include <vector>

namespace maxps2 {

// Built-in looks for the dashboard. Each is a set of colours the Mac app draws with.
struct Theme {
	std::string id, name;
	uint32_t background, panel, tile, accent, text, subtleText; // 0xRRGGBB
};
const std::vector<Theme> &BuiltInThemes();
const Theme &FindTheme(const std::string &id); // Falls back to the first theme

// One keyboard key (macOS virtual key code) for each pad button.
struct KeyboardMap {
	std::map<int, PadButton> keys; // keyCode -> button
	// Left stick on keys too (W/A/S/D by default).
	int stickUp = 13, stickDown = 1, stickLeft = 0, stickRight = 2;
};
KeyboardMap DefaultKeyboardMap();
std::string KeyName(int macKeyCode); // "Return", "Z", "Left Arrow"
const char *ButtonName(PadButton b, bool psp); // "Cross", "Circle", "L", "L1"...

struct Settings {
	int version = 1;
	// First-time setup
	bool setupDone = false;
	std::string profileName;      // Shown on the dashboard
	std::string profilePicture;   // Copy of the user's picture in Maxps2's folder
	// Look and sound
	std::string theme = "midnight";
	std::string dashboard = "tiles"; // "tiles" or "classic"
	bool startupSound = true;
	bool homeMusic = false;
	std::string homeMusicFile;    // The user's own audio file
	double homeMusicVolume = 0.4;
	// Games
	std::vector<std::string> gameFolders; // Folders and drives the user added; scanned on start
	bool rescanOnStart = true;
	std::string defaultPresetPs2 = "auto"; // "auto" = chosen from the Mac's hardware
	std::string defaultPresetPsp = "auto";
	// Player
	bool fullscreenOnStart = false;
	bool keepAspect = true;
	bool performanceOverlay = false;
	bool pauseWhenInBackground = true;
	double volume = 1.0;
	KeyboardMap keyboard = DefaultKeyboardMap();
	// Per-game core option overrides: game id -> (key -> value)
	std::map<std::string, std::map<std::string, std::string>> gameOptionOverrides;
};

bool LoadSettings(const std::string &path, Settings *s, std::string *error);
bool SaveSettings(const std::string &path, const Settings &s, std::string *error);

} // namespace maxps2
