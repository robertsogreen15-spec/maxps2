// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <sys/stat.h>
#include <unistd.h>

namespace maxps2 {

bool ReadTextFile(const std::string &path, std::string *out) {
	std::ifstream in(path, std::ios::binary);
	if (!in) {
		return false;
	}
	std::ostringstream ss;
	ss << in.rdbuf();
	*out = ss.str();
	return true;
}

bool WriteTextFileAtomic(const std::string &path, const std::string &text, std::string *error) {
	MakeDirs(ParentDirOf(path));
	const std::string tmp = path + ".tmp";
	{
		std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
		if (!out) {
			if (error) {
				*error = "Maxps2 can't write to " + ParentDirOf(path) + ".";
			}
			return false;
		}
		out << text;
		out.flush();
		if (!out) {
			if (error) {
				*error = "Saving failed. The disk may be full.";
			}
			return false;
		}
	}
	if (std::rename(tmp.c_str(), path.c_str()) != 0) {
		if (error) {
			*error = std::string("Saving failed: ") + std::strerror(errno);
		}
		unlink(tmp.c_str());
		return false;
	}
	return true;
}

bool MakeDirs(const std::string &path) {
	if (path.empty() || path == "/" || path == ".") {
		return true;
	}
	struct stat st {};
	if (stat(path.c_str(), &st) == 0) {
		return S_ISDIR(st.st_mode);
	}
	if (!MakeDirs(ParentDirOf(path))) {
		return false;
	}
	return mkdir(path.c_str(), 0755) == 0 || errno == EEXIST;
}

bool FileExists(const std::string &path) {
	struct stat st {};
	return stat(path.c_str(), &st) == 0;
}

bool CopyFile(const std::string &from, const std::string &to, std::string *error) {
	std::ifstream in(from, std::ios::binary);
	if (!in) {
		if (error) {
			*error = "Maxps2 can't read " + FileNameOf(from) + ".";
		}
		return false;
	}
	MakeDirs(ParentDirOf(to));
	std::ofstream out(to, std::ios::binary | std::ios::trunc);
	out << in.rdbuf();
	if (!out) {
		if (error) {
			*error = "Copying failed. The disk may be full.";
		}
		return false;
	}
	return true;
}

} // namespace maxps2
