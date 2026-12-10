// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Movies.h"
#include "maxps2/Util.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <dirent.h>
#include <sys/stat.h>

namespace maxps2 {

using json = nlohmann::json;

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

std::string AsText(const json &v) {
	if (v.is_string()) {
		return v.get<std::string>();
	}
	if (v.is_array() && !v.empty()) {
		return AsText(v[0]);
	}
	if (v.is_number_integer()) {
		return std::to_string(v.get<long long>());
	}
	return "";
}
uint64_t AsNumber(const json &v) {
	if (v.is_number()) {
		return static_cast<uint64_t>(v.get<double>());
	}
	if (v.is_string()) {
		try {
			return std::stoull(v.get<std::string>());
		} catch (...) {
		}
	}
	return 0;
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

std::string UrlEncode(const std::string &s) {
	std::string out;
	for (unsigned char c : s) {
		if (std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
			out += static_cast<char>(c);
		} else {
			char buf[4];
			std::snprintf(buf, sizeof buf, "%%%02X", c);
			out += buf;
		}
	}
	return out;
}

std::string ArchiveSearchUrl(const std::string &query, int page, int rows) {
	std::string q = "collection:feature_films AND mediatype:movies";
	const std::string t = Trim(query);
	if (!t.empty()) {
		std::string clean;
		for (char c : t) {
			clean += (c == '"' || c == ':' || c == '(' || c == ')') ? ' ' : c;
		}
		q += " AND title:(" + clean + ")";
	}
	return "https://archive.org/advancedsearch.php?q=" + UrlEncode(q) +
		   "&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=year&fl%5B%5D=downloads&sort%5B%5D=downloads+desc&rows=" +
		   std::to_string(rows) + "&page=" + std::to_string(std::max(1, page)) + "&output=json";
}

std::vector<ArchiveMovie> ParseArchiveSearch(const std::string &text) {
	std::vector<ArchiveMovie> out;
	json j = json::parse(text, nullptr, false);
	if (j.is_discarded()) {
		return out;
	}
	auto resp = j.find("response");
	if (resp == j.end() || !resp->is_object()) {
		return out;
	}
	auto docs = resp->find("docs");
	if (docs == resp->end() || !docs->is_array()) {
		return out;
	}
	for (const auto &d : *docs) {
		ArchiveMovie m;
		if (d.contains("identifier")) m.id = AsText(d["identifier"]);
		if (d.contains("title")) m.title = SanitizeText(AsText(d["title"]));
		if (d.contains("year")) m.year = AsText(d["year"]);
		if (d.contains("downloads")) m.downloads = AsNumber(d["downloads"]);
		if (!m.id.empty()) {
			if (m.title.empty()) {
				m.title = m.id;
			}
			out.push_back(m);
		}
	}
	return out;
}

std::string ArchiveMetadataUrl(const std::string &id) { return "https://archive.org/metadata/" + UrlEncode(id); }

std::string ParseArchiveStreamUrl(const std::string &text, const std::string &id) {
	json j = json::parse(text, nullptr, false);
	if (j.is_discarded() || !j.contains("files") || !j["files"].is_array()) {
		return "";
	}
	std::string best;
	uint64_t bestSize = 0;
	int bestRank = -1;
	for (const auto &f : j["files"]) {
		const std::string name = f.contains("name") ? AsText(f["name"]) : "";
		if (!EndsWithNoCase(name, ".mp4")) {
			continue;
		}
		const std::string format = ToLower(f.contains("format") ? AsText(f["format"]) : "");
		const uint64_t size = f.contains("size") ? AsNumber(f["size"]) : 0;
		if (size > 4000000000ull) {
			continue;
		}
		// h.264 (the original or "h.264 IA") plays in AVFoundation; MPEG4 (512Kb) is a low-quality fallback.
		const int rank = format.find("h.264") != std::string::npos ? 2 : format.find("mpeg4") != std::string::npos ? 1 : 0;
		if (rank > bestRank || (rank == bestRank && size > bestSize)) {
			best = name;
			bestSize = size;
			bestRank = rank;
		}
	}
	if (best.empty()) {
		return "";
	}
	std::string path;
	for (const auto &part : Split(best, '/')) {
		path += (path.empty() ? "" : "/") + UrlEncode(part);
	}
	return "https://archive.org/download/" + UrlEncode(id) + "/" + path;
}

} // namespace maxps2
