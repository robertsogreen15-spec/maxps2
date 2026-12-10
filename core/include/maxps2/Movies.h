// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Entertainment Center data. The user's own movie files, and public-domain films from the
// Internet Archive's Feature Films collection (no other online sources).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace maxps2 {

struct MovieFile {
	std::string path, title;
	uint64_t bytes = 0;
};
// Formats macOS can play without extra software: .mp4, .m4v, .mov.
bool IsPlayableMovie(const std::string &path);
// Looks in the folders and the folders inside them; sorted by title.
std::vector<MovieFile> ScanMovieFolders(const std::vector<std::string> &folders);

struct ArchiveMovie {
	std::string id, title, year;
	uint64_t downloads = 0;
	std::string ThumbnailUrl() const { return "https://archive.org/services/img/" + id; }
};
std::string UrlEncode(const std::string &s);
// Search the Feature Films collection (public-domain and freely licensed films), most downloaded first.
std::string ArchiveSearchUrl(const std::string &query, int page, int rows = 48);
std::vector<ArchiveMovie> ParseArchiveSearch(const std::string &json);
std::string ArchiveMetadataUrl(const std::string &id);
// Picks the file to stream from a film's metadata: an H.264 .mp4, the biggest one that's under 4 GB.
std::string ParseArchiveStreamUrl(const std::string &json, const std::string &id);

} // namespace maxps2
