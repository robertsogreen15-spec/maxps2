// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: recognising PS2 and PSP games from the user's own files.
#pragma once

#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>

namespace maxps2 {

enum class GameSystem { Unknown, PS2, PSP };

const char *SystemName(GameSystem s);        // "PS2", "PSP"
const char *SystemLongName(GameSystem s);    // "PlayStation 2", "PSP"
GameSystem SystemFromName(const std::string &s);

struct GameInfo {
	GameSystem system = GameSystem::Unknown;
	std::string path;     // The file the emulator boots.
	std::string serial;   // "SLUS-20312", "ULUS-10041"
	std::string title;    // From the disc where it says (PSP), otherwise the title database or file name.
	std::string region;   // "USA", "Europe", "Japan", "Asia", "Korea" or ""
	std::string format;   // "ISO", "CSO", "BIN (Mode 2)", "PBP", ...
	std::string discVersion;
	uint64_t sizeBytes = 0;
	bool titleFromDisc = false;
};

// PARAM.SFO (PSP) key/value tables.
std::optional<std::map<std::string, std::string>> ParseSfo(const std::vector<uint8_t> &data);

// SYSTEM.CNF: returns the BOOT2 serial ("SLUS-20312"), or nothing. Sets `isPs1` when the disc boots with the
// PlayStation 1 "BOOT =" key instead.
std::optional<std::string> ParseSystemCnf(const std::string &text, bool *isPs1 = nullptr);

std::string RegionFromSerial(const std::string &serial);

// File extensions the scanner considers, lower case with the dot.
const std::vector<std::string> &SupportedExtensions();

struct IdentifyResult {
	std::optional<GameInfo> game;
	std::string error; // Plain-language reason when `game` is empty.
	bool skipped = false; // True for files that are clearly not games (e.g. the data track of a .cue), not errors.
};

// Reads only the few sectors it needs. Never modifies the file.
IdentifyResult IdentifyGame(const std::string &path);

// Serial -> title lookup for PS2 discs (which carry no title). Loaded from a TSV of "SERIAL\tTitle" lines.
class TitleDatabase {
public:
	bool LoadTsv(const std::string &path);
	void Add(const std::string &serial, const std::string &title) { titles_[serial] = title; }
	std::optional<std::string> Find(const std::string &serial) const;
	size_t Size() const { return titles_.size(); }

private:
	std::map<std::string, std::string> titles_;
};

} // namespace maxps2
