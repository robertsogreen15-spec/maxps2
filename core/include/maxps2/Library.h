// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the game library. Stores references to the user's own game files, never copies or changes them.
#pragma once

#include "maxps2/GameInfo.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace maxps2 {

enum class CoverSource { Generated, UserPicture };

struct LibraryEntry {
	std::string id; // Stable: hash of the game file's path.
	GameInfo info;
	std::string customTitle;   // Empty = use info.title.
	bool favorite = false;
	int64_t addedAt = 0;       // Unix seconds
	int64_t lastPlayedAt = 0;  // Unix seconds, 0 = never
	uint64_t playSeconds = 0;
	uint32_t sessions = 0;
	std::string preset = "default"; // Preset id, "default" = the system-wide default
	CoverSource cover = CoverSource::Generated;
	std::string coverPath;     // Copy of the user's picture in Maxps2's own data folder
	std::string compatibility = "Not tested"; // "Not tested", "Plays", "Playable with issues", "Doesn't start"
	std::vector<std::string> collections;

	const std::string &DisplayTitle() const { return customTitle.empty() ? info.title : customTitle; }
};

enum class SortOrder { Title, RecentlyPlayed, RecentlyAdded, PlayTime, System };

struct LibraryFilter {
	GameSystem system = GameSystem::Unknown; // Unknown = all
	bool favoritesOnly = false;
	std::string search;   // Matches title or serial, case-insensitive
	std::string collection;
	SortOrder sort = SortOrder::Title;
};

struct ScanReport {
	int added = 0;
	int alreadyInLibrary = 0;
	int duplicates = 0;     // Same game (system + serial) found at another path; still added
	std::vector<std::pair<std::string, std::string>> problems; // path, plain-language reason
	int filesLooked = 0;
};

class Library {
public:
	explicit Library(std::string jsonPath) : path_(std::move(jsonPath)) {}

	bool Load(std::string *error);
	bool Save(std::string *error) const;

	// Adds one file. Returns the entry id, or empty with `error` set.
	std::string AddFile(const std::string &file, std::string *error, bool *wasDuplicate = nullptr);
	// Walks a folder (an external drive works the same as any folder) up to `maxDepth` levels.
	// `progress` gets each file name as it's examined; return false from it to stop early.
	ScanReport ScanFolder(const std::string &folder, int maxDepth = 6,
						  const std::function<bool(const std::string &)> &progress = {});

	// Removes the entry only; the game file is left where it is.
	bool Remove(const std::string &id);
	LibraryEntry *Find(const std::string &id);
	const std::vector<LibraryEntry> &Entries() const { return entries_; }
	std::vector<const LibraryEntry *> Query(const LibraryFilter &f) const;
	std::vector<const LibraryEntry *> RecentlyPlayed(size_t max) const;
	std::vector<std::string> Collections() const;

	// Checks every entry's file still exists (e.g. a USB drive was unplugged). Returns ids that are missing.
	std::vector<std::string> MissingFiles() const;

	void RecordSession(const std::string &id, int64_t startedAt, uint64_t seconds);

	void SetTitleDatabase(const TitleDatabase *db) { titles_ = db; }
	void SetClock(std::function<int64_t()> clock) { clock_ = std::move(clock); }

private:
	int64_t Now() const;
	std::string path_;
	std::vector<LibraryEntry> entries_;
	const TitleDatabase *titles_ = nullptr;
	std::function<int64_t()> clock_;
};

} // namespace maxps2
