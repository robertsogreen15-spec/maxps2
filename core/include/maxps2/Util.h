// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace maxps2 {

inline uint16_t ReadLE16(const uint8_t *p) { return static_cast<uint16_t>(p[0] | (p[1] << 8)); }
inline uint32_t ReadLE32(const uint8_t *p) {
	return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
		   (static_cast<uint32_t>(p[3]) << 24);
}
inline uint64_t ReadLE64(const uint8_t *p) { return ReadLE32(p) | (static_cast<uint64_t>(ReadLE32(p + 4)) << 32); }

std::string ToUpper(std::string s);
std::string ToLower(std::string s);
std::string Trim(const std::string &s);
std::vector<std::string> Split(const std::string &s, char sep);
bool EndsWithNoCase(const std::string &s, const std::string &suffix);
std::string FileExtensionLower(const std::string &path); // ".iso"
std::string FileNameOf(const std::string &path);
std::string FileStemOf(const std::string &path); // name without extension
std::string ParentDirOf(const std::string &path);
std::string JoinPath(const std::string &a, const std::string &b);
// Removes characters that aren't valid UTF-8 or are control characters.
std::string SanitizeText(const std::string &s);
// 64-bit FNV-1a as 16 hex digits; stable ids for library entries.
std::string HashId(const std::string &s);
std::string FormatBytes(uint64_t bytes);

} // namespace maxps2
