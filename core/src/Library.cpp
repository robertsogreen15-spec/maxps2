// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Library.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <ctime>
#include <dirent.h>
#include <set>
#include <sys/stat.h>

using nlohmann::json;

namespace maxps2 {

namespace {

const char *CoverName(CoverSource c) { return c == CoverSource::UserPicture ? "user" : "generated"; }

json ToJson(const LibraryEntry &e) {
	return json{
		{"id", e.id},
		{"system", SystemName(e.info.system)},
		{"path", e.info.path},
		{"serial", e.info.serial},
		{"title", e.info.title},
		{"titleFromDisc", e.info.titleFromDisc},
		{"region", e.info.region},
		{"format", e.info.format},
		{"discVersion", e.info.discVersion},
		{"sizeBytes", e.info.sizeBytes},
		{"customTitle", e.customTitle},
		{"favorite", e.favorite},
		{"addedAt", e.addedAt},
		{"lastPlayedAt", e.lastPlayedAt},
		{"playSeconds", e.playSeconds},
		{"sessions", e.sessions},
		{"preset", e.preset},
		{"cover", CoverName(e.cover)},
		{"coverPath", e.coverPath},
		{"compatibility", e.compatibility},
		{"collections", e.collections},
	};
}

LibraryEntry FromJson(const json &j) {
	LibraryEntry e;
	e.id = j.value("id", "");
	e.info.system = SystemFromName(j.value("system", ""));
	e.info.path = j.value("path", "");
	e.info.serial = j.value("serial", "");
	e.info.title = j.value("title", "");
	e.info.titleFromDisc = j.value("titleFromDisc", false);
	e.info.region = j.value("region", "");
	e.info.format = j.value("format", "");
	e.info.discVersion = j.value("discVersion", "");
	e.info.sizeBytes = j.value("sizeBytes", uint64_t{0});
	e.customTitle = j.value("customTitle", "");
	e.favorite = j.value("favorite", false);
	e.addedAt = j.value("addedAt", int64_t{0});
	e.lastPlayedAt = j.value("lastPlayedAt", int64_t{0});
	e.playSeconds = j.value("playSeconds", uint64_t{0});
	e.sessions = j.value("sessions", uint32_t{0});
	e.preset = j.value("preset", "default");
	e.cover = j.value("cover", "generated") == "user" ? CoverSource::UserPicture : CoverSource::Generated;
	e.coverPath = j.value("coverPath", "");
	e.compatibility = j.value("compatibility", "Not tested");
	if (j.contains("collections") && j["collections"].is_array()) {
		for (const auto &c : j["collections"]) {
			if (c.is_string()) {
				e.collections.push_back(c.get<std::string>());
			}
		}
	}
	if (e.id.empty()) {
		e.id = HashId(e.info.path);
	}
	return e;
}

bool IsSupported(const std::string &path) {
	const std::string ext = FileExtensionLower(path);
	const auto &exts = SupportedExtensions();
	return std::find(exts.begin(), exts.end(), ext) != exts.end();
}

} // namespace

int64_t Library::Now() const {
	return clock_ ? clock_() : static_cast<int64_t>(std::time(nullptr));
}

bool Library::Load(std::string *error) {
	entries_.clear();
	std::string text;
	if (!ReadTextFile(path_, &text)) {
		return true; // No library yet.
	}
	json j = json::parse(text, nullptr, false);
	if (j.is_discarded() || !j.is_object()) {
		*error = "The library file is damaged. Maxps2 kept a copy and started a new library.";
		WriteTextFileAtomic(path_ + ".damaged", text, nullptr);
		return false;
	}
	for (const auto &e : j.value("games", json::array())) {
		if (e.is_object()) {
			LibraryEntry le = FromJson(e);
			if (le.info.system != GameSystem::Unknown && !le.info.path.empty()) {
				entries_.push_back(std::move(le));
			}
		}
	}
	return true;
}

bool Library::Save(std::string *error) const {
	json games = json::array();
	for (const auto &e : entries_) {
		games.push_back(ToJson(e));
	}
	json j{{"version", 1}, {"games", games}};
	return WriteTextFileAtomic(path_, j.dump(1, '\t'), error);
}

std::string Library::AddFile(const std::string &file, std::string *error, bool *wasDuplicate) {
	if (wasDuplicate) {
		*wasDuplicate = false;
	}
	const std::string id = HashId(file);
	if (Find(id)) {
		*error = "Already in your library.";
		return std::string();
	}
	IdentifyResult r = IdentifyGame(file);
	if (!r.game) {
		*error = r.error;
		return std::string();
	}
	LibraryEntry e;
	e.id = id;
	e.info = *r.game;
	if (e.info.system == GameSystem::PS2 && titles_) {
		if (auto t = titles_->Find(e.info.serial)) {
			e.info.title = *t;
		}
	}
	e.addedAt = Now();
	if (wasDuplicate && !e.info.serial.empty()) {
		for (const auto &other : entries_) {
			if (other.info.system == e.info.system && other.info.serial == e.info.serial) {
				*wasDuplicate = true;
				break;
			}
		}
	}
	entries_.push_back(std::move(e));
	return id;
}

ScanReport Library::ScanFolder(const std::string &folder, int maxDepth,
							   const std::function<bool(const std::string &)> &progress) {
	ScanReport report;
	std::vector<std::pair<std::string, int>> stack{{folder, 0}};
	std::set<std::string> seenDirs;
	bool stop = false;
	while (!stack.empty() && !stop) {
		auto [dir, depth] = stack.back();
		stack.pop_back();
		DIR *d = opendir(dir.c_str());
		if (!d) {
			report.problems.push_back({dir, "Maxps2 isn't allowed to read this folder."});
			continue;
		}
		std::vector<std::string> names;
		while (dirent *ent = readdir(d)) {
			const std::string n = ent->d_name;
			if (n.empty() || n[0] == '.') {
				continue; // Hidden files, "." and "..", macOS "._" resource forks on FAT drives.
			}
			names.push_back(n);
		}
		closedir(d);
		std::sort(names.begin(), names.end());
		for (const std::string &n : names) {
			const std::string full = JoinPath(dir, n);
			struct stat st {};
			if (stat(full.c_str(), &st) != 0) {
				continue;
			}
			if (S_ISDIR(st.st_mode)) {
				if (depth + 1 <= maxDepth && seenDirs.insert(full).second) {
					stack.push_back({full, depth + 1});
				}
				continue;
			}
			if (!S_ISREG(st.st_mode) || !IsSupported(full)) {
				continue;
			}
			report.filesLooked++;
			if (progress && !progress(n)) {
				stop = true;
				break;
			}
			if (Find(HashId(full))) {
				report.alreadyInLibrary++;
				continue;
			}
			std::string err;
			bool dup = false;
			if (!AddFile(full, &err, &dup).empty()) {
				report.added++;
				if (dup) {
					report.duplicates++;
				}
			} else {
				// Only report real problems, not the data tracks of multi-track BINs.
				const std::string ext = FileExtensionLower(full);
				if (!((ext == ".bin" || ext == ".img") && err.find("recognise") != std::string::npos)) {
					report.problems.push_back({full, err});
				}
			}
		}
	}
	return report;
}

bool Library::Remove(const std::string &id) {
	auto it = std::find_if(entries_.begin(), entries_.end(), [&](const LibraryEntry &e) { return e.id == id; });
	if (it == entries_.end()) {
		return false;
	}
	entries_.erase(it);
	return true;
}

LibraryEntry *Library::Find(const std::string &id) {
	for (auto &e : entries_) {
		if (e.id == id) {
			return &e;
		}
	}
	return nullptr;
}

std::vector<const LibraryEntry *> Library::Query(const LibraryFilter &f) const {
	std::vector<const LibraryEntry *> out;
	const std::string needle = ToLower(f.search);
	for (const auto &e : entries_) {
		if (f.system != GameSystem::Unknown && e.info.system != f.system) {
			continue;
		}
		if (f.favoritesOnly && !e.favorite) {
			continue;
		}
		if (!f.collection.empty() &&
			std::find(e.collections.begin(), e.collections.end(), f.collection) == e.collections.end()) {
			continue;
		}
		if (!needle.empty() && ToLower(e.DisplayTitle()).find(needle) == std::string::npos &&
			ToLower(e.info.serial).find(needle) == std::string::npos) {
			continue;
		}
		out.push_back(&e);
	}
	auto byTitle = [](const LibraryEntry *a, const LibraryEntry *b) {
		return ToLower(a->DisplayTitle()) < ToLower(b->DisplayTitle());
	};
	switch (f.sort) {
	case SortOrder::Title: std::stable_sort(out.begin(), out.end(), byTitle); break;
	case SortOrder::RecentlyPlayed:
		std::stable_sort(out.begin(), out.end(), [](auto a, auto b) { return a->lastPlayedAt > b->lastPlayedAt; });
		break;
	case SortOrder::RecentlyAdded:
		std::stable_sort(out.begin(), out.end(), [](auto a, auto b) { return a->addedAt > b->addedAt; });
		break;
	case SortOrder::PlayTime:
		std::stable_sort(out.begin(), out.end(), [](auto a, auto b) { return a->playSeconds > b->playSeconds; });
		break;
	case SortOrder::System:
		std::stable_sort(out.begin(), out.end(), [&](auto a, auto b) {
			if (a->info.system != b->info.system) {
				return a->info.system < b->info.system;
			}
			return byTitle(a, b);
		});
		break;
	}
	return out;
}

std::vector<const LibraryEntry *> Library::RecentlyPlayed(size_t max) const {
	LibraryFilter f;
	f.sort = SortOrder::RecentlyPlayed;
	auto all = Query(f);
	std::vector<const LibraryEntry *> out;
	for (auto *e : all) {
		if (e->lastPlayedAt > 0 && out.size() < max) {
			out.push_back(e);
		}
	}
	return out;
}

std::vector<std::string> Library::Collections() const {
	std::set<std::string> s;
	for (const auto &e : entries_) {
		s.insert(e.collections.begin(), e.collections.end());
	}
	return {s.begin(), s.end()};
}

std::vector<std::string> Library::MissingFiles() const {
	std::vector<std::string> out;
	for (const auto &e : entries_) {
		struct stat st {};
		if (stat(e.info.path.c_str(), &st) != 0) {
			out.push_back(e.id);
		}
	}
	return out;
}

void Library::RecordSession(const std::string &id, int64_t startedAt, uint64_t seconds) {
	if (LibraryEntry *e = Find(id)) {
		e->lastPlayedAt = startedAt;
		e->playSeconds += seconds;
		e->sessions++;
	}
}

} // namespace maxps2
