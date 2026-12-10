// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/GameInfo.h"
#include "maxps2/DiscImage.h"
#include "maxps2/Util.h"

#include <cctype>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sys/stat.h>

namespace maxps2 {

const char *SystemName(GameSystem s) {
	switch (s) {
	case GameSystem::PS2: return "PS2";
	case GameSystem::PSP: return "PSP";
	default: return "Unknown";
	}
}

const char *SystemLongName(GameSystem s) {
	switch (s) {
	case GameSystem::PS2: return "PlayStation 2";
	case GameSystem::PSP: return "PSP";
	default: return "Unknown system";
	}
}

GameSystem SystemFromName(const std::string &s) {
	if (s == "PS2") {
		return GameSystem::PS2;
	}
	if (s == "PSP") {
		return GameSystem::PSP;
	}
	return GameSystem::Unknown;
}

std::optional<std::map<std::string, std::string>> ParseSfo(const std::vector<uint8_t> &d) {
	if (d.size() < 20 || std::memcmp(d.data(), "\0PSF", 4) != 0) {
		return std::nullopt;
	}
	const uint32_t keyTable = ReadLE32(&d[8]);
	const uint32_t dataTable = ReadLE32(&d[12]);
	const uint32_t count = ReadLE32(&d[16]);
	if (count > 256 || 20ull + count * 16ull > d.size() || keyTable > d.size() || dataTable > d.size()) {
		return std::nullopt;
	}
	std::map<std::string, std::string> out;
	for (uint32_t i = 0; i < count; i++) {
		const uint8_t *e = &d[20 + i * 16];
		const uint32_t keyOff = keyTable + ReadLE16(e);
		const uint16_t fmt = ReadLE16(e + 2);
		const uint32_t len = ReadLE32(e + 4);
		const uint32_t dataOff = dataTable + ReadLE32(e + 12);
		if (keyOff >= d.size() || dataOff > d.size() || len > d.size() - dataOff) {
			continue;
		}
		std::string key;
		for (size_t k = keyOff; k < d.size() && d[k]; k++) {
			key += static_cast<char>(d[k]);
		}
		if (fmt == 0x0404) { // uint32
			if (len >= 4) {
				out[key] = std::to_string(ReadLE32(&d[dataOff]));
			}
		} else { // utf-8 (0x0204) or utf-8 special (0x0004)
			std::string v(reinterpret_cast<const char *>(&d[dataOff]), len);
			const size_t z = v.find('\0');
			if (z != std::string::npos) {
				v.resize(z);
			}
			out[key] = SanitizeText(v);
		}
	}
	return out;
}

namespace {

// "cdrom0:\SLUS_203.12;1" -> "SLUS-20312"
std::string SerialFromBootPath(std::string v) {
	const size_t colon = v.find(':');
	if (colon != std::string::npos) {
		v = v.substr(colon + 1);
	}
	while (!v.empty() && (v[0] == '\\' || v[0] == '/')) {
		v.erase(0, 1);
	}
	const size_t slash = v.find_last_of("\\/");
	if (slash != std::string::npos) {
		v = v.substr(slash + 1);
	}
	const size_t semi = v.find(';');
	if (semi != std::string::npos) {
		v.resize(semi);
	}
	std::string letters, digits;
	for (char c : v) {
		if (std::isalpha(static_cast<unsigned char>(c)) && digits.empty()) {
			letters += static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
		} else if (std::isdigit(static_cast<unsigned char>(c))) {
			digits += c;
		}
	}
	if (letters.size() != 4 || digits.size() < 5) {
		return Trim(v);
	}
	return letters + "-" + digits;
}

} // namespace

std::optional<std::string> ParseSystemCnf(const std::string &text, bool *isPs1) {
	if (isPs1) {
		*isPs1 = false;
	}
	std::optional<std::string> boot1;
	for (std::string line : Split(text, '\n')) {
		line = Trim(line);
		const size_t eq = line.find('=');
		if (eq == std::string::npos) {
			continue;
		}
		const std::string key = ToUpper(Trim(line.substr(0, eq)));
		const std::string val = Trim(line.substr(eq + 1));
		if (key == "BOOT2") {
			return SerialFromBootPath(val);
		}
		if (key == "BOOT") {
			boot1 = SerialFromBootPath(val);
		}
	}
	if (boot1 && isPs1) {
		*isPs1 = true;
	}
	return std::nullopt;
}

std::string RegionFromSerial(const std::string &serial) {
	const std::string p = ToUpper(serial.substr(0, 4));
	if (p.size() < 4) {
		return "";
	}
	// PS2 discs: S?US / S?ES / S?PS / S?PM / S?KA / S?AJ; PSP: U?US / U?ES / U?JS / U?JM / NP?H etc.
	const char r = p[2];
	if (p == "SCAJ" || p == "SLAJ" || p == "ULAS" || p == "UCAS") {
		return "Asia";
	}
	if (p == "SLKA" || p == "SCKA" || p == "ULKS" || p == "UCKS") {
		return "Korea";
	}
	if (p[0] == 'N' && p[1] == 'P') { // PSP digital: NPUH, NPEH, NPJH...
		switch (p[2]) {
		case 'U': return "USA";
		case 'E': return "Europe";
		case 'J': return "Japan";
		case 'H': return "Asia";
		default: return "";
		}
	}
	switch (r) {
	case 'U': return "USA";
	case 'E': return "Europe";
	case 'P':
	case 'J': return "Japan";
	default: return "";
	}
}

const std::vector<std::string> &SupportedExtensions() {
	static const std::vector<std::string> exts = {".iso", ".cso", ".bin", ".img", ".pbp"};
	return exts;
}

namespace {

uint64_t FileSize(const std::string &path) {
	struct stat st {};
	if (stat(path.c_str(), &st) != 0) {
		return 0;
	}
	return static_cast<uint64_t>(st.st_size);
}

IdentifyResult IdentifyPbp(const std::string &path) {
	IdentifyResult r;
	std::FILE *f = std::fopen(path.c_str(), "rb");
	if (!f) {
		r.error = "Maxps2 can't open this file.";
		return r;
	}
	uint8_t hdr[40];
	const bool ok = std::fread(hdr, 1, sizeof(hdr), f) == sizeof(hdr) && std::memcmp(hdr, "\0PBP", 4) == 0;
	std::vector<uint8_t> sfo;
	if (ok) {
		const uint32_t sfoOff = ReadLE32(hdr + 8), iconOff = ReadLE32(hdr + 12);
		if (iconOff > sfoOff && iconOff - sfoOff < (1u << 20)) {
			sfo.resize(iconOff - sfoOff);
			if (fseeko(f, sfoOff, SEEK_SET) != 0 || std::fread(sfo.data(), 1, sfo.size(), f) != sfo.size()) {
				sfo.clear();
			}
		}
	}
	std::fclose(f);
	if (!ok) {
		r.error = "This .pbp file isn't a PSP game package.";
		return r;
	}
	auto kv = ParseSfo(sfo);
	if (!kv) {
		r.error = "This PSP package has no readable game information.";
		return r;
	}
	const std::string category = (*kv)["CATEGORY"];
	if (category == "ME") {
		r.error = "This is a PlayStation 1 classic for PSP. Maxps2 plays PS2 and PSP games.";
		return r;
	}
	if (category == "MG" || category == "UG" || category.empty() || category == "EG" || category == "PG") {
		// Game, UMD game, homebrew/demo, game update. Updates aren't bootable on their own.
		if (category == "PG") {
			r.error = "This is a game update package, not a game. Keep it next to the game it updates.";
			return r;
		}
	}
	GameInfo g;
	g.system = GameSystem::PSP;
	g.path = path;
	g.format = "PBP";
	g.serial = (*kv)["DISC_ID"];
	if (g.serial.size() == 9 && g.serial[4] != '-') {
		g.serial = g.serial.substr(0, 4) + "-" + g.serial.substr(4);
	}
	g.title = (*kv)["TITLE"];
	g.titleFromDisc = !g.title.empty();
	g.discVersion = (*kv)["DISC_VERSION"];
	g.region = RegionFromSerial(g.serial);
	g.sizeBytes = FileSize(path);
	if (g.title.empty()) {
		g.title = FileStemOf(ParentDirOf(path));
	}
	r.game = g;
	return r;
}

} // namespace

IdentifyResult IdentifyGame(const std::string &path) {
	IdentifyResult r;
	const std::string ext = FileExtensionLower(path);
	if (ext == ".pbp") {
		return IdentifyPbp(path);
	}
	std::string err;
	auto src = OpenSectorSource(path, &err);
	if (!src) {
		if (ext == ".bin" || ext == ".img") {
			r.skipped = true; // Often audio tracks or unrelated data; not worth an error.
		}
		r.error = err;
		return r;
	}
	Iso9660 iso(*src);
	if (!iso.Open(&err)) {
		r.error = err;
		return r;
	}
	GameInfo g;
	g.path = path;
	g.format = src->FormatName();
	g.sizeBytes = FileSize(path);

	if (auto sfo = iso.ReadFile("PSP_GAME/PARAM.SFO")) {
		auto kv = ParseSfo(*sfo);
		g.system = GameSystem::PSP;
		if (kv) {
			g.serial = (*kv)["DISC_ID"];
			if (g.serial.size() == 9 && g.serial[4] != '-') {
				g.serial = g.serial.substr(0, 4) + "-" + g.serial.substr(4);
			}
			g.title = (*kv)["TITLE"];
			g.discVersion = (*kv)["DISC_VERSION"];
			g.titleFromDisc = !g.title.empty();
		}
		if (g.title.empty()) {
			g.title = FileStemOf(path);
		}
		g.region = RegionFromSerial(g.serial);
		r.game = g;
		return r;
	}
	if (iso.FileExists("UMD_VIDEO") || iso.FileExists("UMD_AUDIO")) {
		r.error = "This is a UMD video or music disc, not a game.";
		return r;
	}
	if (auto cnf = iso.ReadFile("SYSTEM.CNF", 64 * 1024)) {
		bool ps1 = false;
		auto serial = ParseSystemCnf(std::string(cnf->begin(), cnf->end()), &ps1);
		if (ps1) {
			r.error = "This is a PlayStation 1 disc. Maxps2 plays PS2 and PSP games.";
			return r;
		}
		if (serial) {
			g.system = GameSystem::PS2;
			g.serial = *serial;
			g.region = RegionFromSerial(g.serial);
			g.title = FileStemOf(path);
			for (const std::string &line : Split(std::string(cnf->begin(), cnf->end()), '\n')) {
				const size_t eq = line.find('=');
				if (eq != std::string::npos && ToUpper(Trim(line.substr(0, eq))) == "VER") {
					g.discVersion = Trim(line.substr(eq + 1));
				}
			}
			r.game = g;
			return r;
		}
	}
	r.error = "Maxps2 couldn't find a PS2 or PSP game on this disc image.";
	return r;
}

bool TitleDatabase::LoadTsv(const std::string &path) {
	std::ifstream in(path);
	if (!in) {
		return false;
	}
	std::string line;
	while (std::getline(in, line)) {
		const size_t tab = line.find('\t');
		if (tab == std::string::npos || tab == 0) {
			continue;
		}
		std::string title = line.substr(tab + 1);
		if (!title.empty() && title.back() == '\r') {
			title.pop_back();
		}
		titles_[line.substr(0, tab)] = title;
	}
	return true;
}

std::optional<std::string> TitleDatabase::Find(const std::string &serial) const {
	auto it = titles_.find(serial);
	if (it == titles_.end()) {
		return std::nullopt;
	}
	return it->second;
}

} // namespace maxps2
