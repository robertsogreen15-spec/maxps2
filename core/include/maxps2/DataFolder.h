// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: where everything Maxps2 writes lives (on the Mac: ~/Library/Application Support/Maxps2).
// Game files themselves are never copied here; the library only remembers where they are.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace maxps2 {

class DataFolder {
public:
	explicit DataFolder(std::string root) : root_(std::move(root)) {}
	bool Create() const; // Makes every folder below

	const std::string &Root() const { return root_; }
	std::string LibraryFile() const { return root_ + "/library.json"; }
	std::string SettingsFile() const { return root_ + "/settings.json"; }
	std::string TitleDatabaseFile() const { return root_ + "/titles.tsv"; } // Optional, user supplied
	std::string CoreSystemDir() const { return root_ + "/system"; } // Emulator data (PPSSPP fonts etc.)
	std::string SavedDataDir() const { return root_ + "/saved-data"; } // PS2 memory cards, PSP saves
	std::string StatesDir() const { return root_ + "/states"; }
	std::string CoversDir() const { return root_ + "/covers"; }
	std::string ScreenshotsDir() const { return root_ + "/screenshots"; }
	std::string LogsDir() const { return root_ + "/logs"; }
	std::string BackupsDir() const { return root_ + "/backups"; }
	std::string PicturesDir() const { return root_ + "/pictures"; } // The user's own pictures and GIFs
	std::string MovieCacheDir() const { return root_ + "/movie-cache"; } // Thumbnails

	static constexpr int kStateSlots = 5;
	std::string StateFile(const std::string &gameId, int slot) const;       // slot 0..4
	std::string StatePicture(const std::string &gameId, int slot) const;    // PNG next to it

	struct SlotInfo {
		int slot = 0;
		bool used = false;
		int64_t savedAt = 0; // Unix seconds
		uint64_t bytes = 0;
		std::string picture; // Empty if none
	};
	std::vector<SlotInfo> StateSlots(const std::string &gameId) const;
	bool DeleteState(const std::string &gameId, int slot) const;

	// Total bytes used by a folder (for the Storage page).
	static uint64_t FolderSize(const std::string &dir);

private:
	std::string root_;
};

} // namespace maxps2
