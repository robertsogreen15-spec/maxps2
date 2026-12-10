// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <string>

namespace maxps2 {

bool ReadTextFile(const std::string &path, std::string *out);
// Writes to a temporary file then renames it over `path`, so a crash never leaves half a file.
bool WriteTextFileAtomic(const std::string &path, const std::string &text, std::string *error);
// mkdir -p
bool MakeDirs(const std::string &path);
bool FileExists(const std::string &path);
bool CopyFile(const std::string &from, const std::string &to, std::string *error);

} // namespace maxps2
