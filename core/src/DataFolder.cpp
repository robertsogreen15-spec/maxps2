// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/DataFolder.h"
#include "maxps2/Storage.h"

#include <cstdio>
#include <initializer_list>
#include <dirent.h>
#include <sys/stat.h>

namespace maxps2 {

bool DataFolder::Create() const {
	bool ok = true;
	for (const auto &d : {root_, CoreSystemDir(), SavedDataDir(), StatesDir(), CoversDir(), ScreenshotsDir(),
						  LogsDir(), BackupsDir(), PicturesDir(), MovieCacheDir()}) {
		ok &= MakeDirs(d);
	}
	return ok;
}

std::string DataFolder::StateFile(const std::string &gameId, int slot) const {
	return StatesDir() + "/" + gameId + "/slot" + std::to_string(slot + 1) + ".state";
}

std::string DataFolder::StatePicture(const std::string &gameId, int slot) const {
	return StatesDir() + "/" + gameId + "/slot" + std::to_string(slot + 1) + ".png";
}

std::vector<DataFolder::SlotInfo> DataFolder::StateSlots(const std::string &gameId) const {
	std::vector<SlotInfo> out;
	for (int i = 0; i < kStateSlots; i++) {
		SlotInfo s;
		s.slot = i;
		struct stat st;
		if (stat(StateFile(gameId, i).c_str(), &st) == 0 && S_ISREG(st.st_mode)) {
			s.used = true;
			s.savedAt = static_cast<int64_t>(st.st_mtime);
			s.bytes = static_cast<uint64_t>(st.st_size);
			if (FileExists(StatePicture(gameId, i))) {
				s.picture = StatePicture(gameId, i);
			}
		}
		out.push_back(s);
	}
	return out;
}

bool DataFolder::DeleteState(const std::string &gameId, int slot) const {
	std::remove(StatePicture(gameId, slot).c_str());
	return std::remove(StateFile(gameId, slot).c_str()) == 0;
}

uint64_t DataFolder::FolderSize(const std::string &dir) {
	uint64_t total = 0;
	DIR *d = opendir(dir.c_str());
	if (!d) {
		return 0;
	}
	while (dirent *e = readdir(d)) {
		const std::string name = e->d_name;
		if (name == "." || name == "..") {
			continue;
		}
		const std::string p = dir + "/" + name;
		struct stat st;
		if (lstat(p.c_str(), &st) != 0) {
			continue;
		}
		if (S_ISDIR(st.st_mode)) {
			total += FolderSize(p);
		} else if (S_ISREG(st.st_mode)) {
			total += static_cast<uint64_t>(st.st_size);
		}
	}
	closedir(d);
	return total;
}

} // namespace maxps2
