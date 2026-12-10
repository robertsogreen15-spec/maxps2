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
	int version = 2;
	// First-time setup
	bool setupDone = false;
	std::string profileName;      // Shown on the dashboard
	std::string profilePicture;   // Copy of the user's picture in Maxps2's folder
	// Look and sound
	std::string theme = "midnight";
	std::string dashboard = "tiles"; // "tiles" or "classic"
	bool startupSound = false;     // Start-up chime (off unless turned on)
	std::string startupSoundFile; // The user's own start-up sound, instead of the chime
	bool menuSounds = false;      // Clicks when choosing things
	double soundVolume = 0.35;    // Chime and menu sounds
	// Pictures
	double backgroundDim = 0.35;   // 0 = picture as is, 1 = hidden
	std::string appIconPicture;    // Dock icon while Maxps2 runs; empty = the built-in icon
	// Any tile or sidebar item, the background ("background") and the top-bar picture ("profile") can show the
	// user's own picture or GIF: slot key -> file in pictures/
	std::map<std::string, std::string> customPictures;
	// Avatar (glTF .glb, e.g. from 360sona); empty = the one inside the app
	std::string avatarFile;
	std::string avatarAnimation = "Idle";
	bool showAvatar = true;
	bool introVideo = true; // Start-up video
	bool introSound = true; // ...with its sound (at soundVolume)
	// Entertainment Center
	std::vector<std::string> movieFolders;
	std::map<std::string, double> moviePositions; // file or URL -> seconds watched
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
