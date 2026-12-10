// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Entertainment Center data: the user's own movie files. No online movie sources.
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

} // namespace maxps2
