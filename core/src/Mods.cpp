// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Mods.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <cctype>
#include <dirent.h>
#include <set>
#include <sstream>
#include <sys/stat.h>

namespace maxps2 {

std::string PspGameId(const std::string &serial) {
	std::string out;
	for (char c : serial) {
		if (std::isalnum(static_cast<unsigned char>(c))) {
			out += static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
		}
	}
	return out;
}

std::string PspCheatFile(const std::string &pspSaveDir, const std::string &gameId) {
	return pspSaveDir + "/PSP/Cheats/" + gameId + ".ini";
}

std::string PspTextureDir(const std::string &pspSaveDir, const std::string &gameId) {
	return pspSaveDir + "/PSP/TEXTURES/" + gameId;
}

bool HasTexturePack(const std::string &textureDir) {
	if (FileExists(textureDir + "/textures.ini")) {
		return true;
	}
	DIR *d = opendir(textureDir.c_str());
	if (!d) {
		return false;
	}
	bool found = false;
	while (dirent *e = readdir(d)) {
		const std::string name = e->d_name;
		if (name == "." || name == "..") {
			continue;
		}
		if (FileExists(textureDir + "/" + name + "/textures.ini")) {
			found = true;
			break;
		}
	}
	closedir(d);
	return found;
}

namespace {
bool StartsWith(const std::string &s, const char *p) { return s.compare(0, std::char_traits<char>::length(p), p) == 0; }

bool IsHexWord(const std::string &s) {
	std::string t = s;
	if (t.size() > 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X')) {
		t = t.substr(2);
	}
	if (t.empty() || t.size() > 8) {
		return false;
	}
	for (char c : t) {
		if (!std::isxdigit(static_cast<unsigned char>(c))) {
			return false;
		}
	}
	return true;
}
std::string HexWord(const std::string &s) {
	std::string t = s;
	if (t.size() > 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X')) {
		t = t.substr(2);
	}
	t = ToUpper(t);
	while (t.size() < 8) {
		t = "0" + t;
	}
	return "0x" + t;
}
} // namespace

CheatFile ParseCheatFile(const std::string &text) {
	CheatFile f;
	std::istringstream in(text);
	std::string line;
	Cheat *cur = nullptr;
	while (std::getline(in, line)) {
		if (!line.empty() && line.back() == '\r') {
			line.pop_back();
		}
		const std::string t = Trim(line);
		if (StartsWith(t, "_C")) {
			Cheat c;
			c.enabled = t.size() > 2 && t[2] != '0';
			c.name = Trim(t.size() > 3 ? t.substr(3) : "");
			f.cheats.push_back(c);
			cur = &f.cheats.back();
		} else if (cur) {
			if (!t.empty()) {
				cur->lines.push_back(t);
			}
		} else if (!t.empty()) {
			f.header.push_back(t);
		}
	}
	return f;
}

std::string FormatCheatFile(const CheatFile &f) {
	std::string out;
	for (const auto &h : f.header) {
		out += h + "\n";
	}
	for (const auto &c : f.cheats) {
		out += std::string(c.enabled ? "_C1 " : "_C0 ") + c.name + "\n";
		for (const auto &l : c.lines) {
			out += l + "\n";
		}
	}
	return out;
}

bool CheatFromCodes(const std::string &name, const std::string &codes, Cheat *out, std::string *error) {
	Cheat c;
	c.name = Trim(name);
	if (c.name.empty()) {
		*error = "Give the cheat a name.";
		return false;
	}
	std::istringstream in(codes);
	std::string line;
	int n = 0;
	while (std::getline(in, line)) {
		n++;
		std::string t = Trim(line);
		if (t.empty() || StartsWith(t, "//") || StartsWith(t, "#")) {
			continue;
		}
		if (StartsWith(t, "_L")) {
			t = Trim(t.substr(2));
		}
		std::istringstream ws(t);
		std::string a, b, extra;
		ws >> a >> b >> extra;
		if (!IsHexWord(a) || !IsHexWord(b) || !extra.empty()) {
			*error = "Line " + std::to_string(n) + " isn't a code. Each line should be two numbers like 0x20012345 0x00000063.";
			return false;
		}
		c.lines.push_back("_L " + HexWord(a) + " " + HexWord(b));
	}
	if (c.lines.empty()) {
		*error = "Paste at least one code line.";
		return false;
	}
	c.enabled = true;
	*out = c;
	return true;
}

int MergeCheats(CheatFile *into, const CheatFile &from) {
	std::set<std::string> have;
	for (const auto &c : into->cheats) {
		have.insert(c.name);
	}
	int added = 0;
	for (const auto &c : from.cheats) {
		if (have.insert(c.name).second) {
			Cheat copy = c;
			copy.enabled = false; // New cheats start off; the user turns on the ones they want.
			into->cheats.push_back(copy);
			added++;
		}
	}
	if (into->header.empty()) {
		into->header = from.header;
	}
	return added;
}

} // namespace maxps2
