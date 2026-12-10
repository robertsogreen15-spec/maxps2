// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Movies.h"
#include "maxps2/Util.h"

#include <algorithm>
#include <cctype>
#include <dirent.h>
#include <sys/stat.h>

namespace maxps2 {

bool IsPlayableMovie(const std::string &path) {
	const std::string ext = FileExtensionLower(path);
	return ext == ".mp4" || ext == ".m4v" || ext == ".mov";
}

namespace {
void Walk(const std::string &dir, int depth, std::vector<MovieFile> *out) {
	if (depth > 6) {
		return;
	}
	DIR *d = opendir(dir.c_str());
	if (!d) {
		return;
	}
	while (dirent *e = readdir(d)) {
		const std::string name = e->d_name;
		if (name.empty() || name[0] == '.') {
			continue;
		}
		const std::string p = dir + "/" + name;
		struct stat st;
		if (stat(p.c_str(), &st) != 0) {
			continue;
		}
		if (S_ISDIR(st.st_mode)) {
			Walk(p, depth + 1, out);
		} else if (S_ISREG(st.st_mode) && IsPlayableMovie(p)) {
			MovieFile m;
			m.path = p;
			m.title = FileStemOf(p);
			std::replace(m.title.begin(), m.title.end(), '_', ' ');
			std::replace(m.title.begin(), m.title.end(), '.', ' ');
			m.bytes = static_cast<uint64_t>(st.st_size);
			out->push_back(m);
		}
	}
	closedir(d);
}

} // namespace

std::vector<MovieFile> ScanMovieFolders(const std::vector<std::string> &folders) {
	std::vector<MovieFile> out;
	for (const auto &f : folders) {
		Walk(f, 0, &out);
	}
	std::sort(out.begin(), out.end(), [](const MovieFile &a, const MovieFile &b) {
		return ToLower(a.title) < ToLower(b.title);
	});
	out.erase(std::unique(out.begin(), out.end(), [](const MovieFile &a, const MovieFile &b) { return a.path == b.path; }),
			  out.end());
	return out;
}

} // namespace maxps2
