// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Util.h"

#include <cctype>
#include <cstdio>

namespace maxps2 {

std::string ToUpper(std::string s) {
	for (char &c : s) {
		c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
	}
	return s;
}

std::string ToLower(std::string s) {
	for (char &c : s) {
		c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
	}
	return s;
}

std::string Trim(const std::string &s) {
	size_t a = 0, b = s.size();
	while (a < b && (std::isspace(static_cast<unsigned char>(s[a])) || s[a] == '\0')) {
		a++;
	}
	while (b > a && (std::isspace(static_cast<unsigned char>(s[b - 1])) || s[b - 1] == '\0')) {
		b--;
	}
	return s.substr(a, b - a);
}

std::vector<std::string> Split(const std::string &s, char sep) {
	std::vector<std::string> out;
	std::string cur;
	for (char c : s) {
		if (c == sep) {
			out.push_back(cur);
			cur.clear();
		} else {
			cur += c;
		}
	}
	out.push_back(cur);
	return out;
}

bool EndsWithNoCase(const std::string &s, const std::string &suffix) {
	return s.size() >= suffix.size() && ToLower(s.substr(s.size() - suffix.size())) == ToLower(suffix);
}

std::string FileNameOf(const std::string &path) {
	const size_t p = path.find_last_of('/');
	return p == std::string::npos ? path : path.substr(p + 1);
}

std::string FileExtensionLower(const std::string &path) {
	const std::string name = FileNameOf(path);
	const size_t p = name.find_last_of('.');
	return p == std::string::npos || p == 0 ? std::string() : ToLower(name.substr(p));
}

std::string FileStemOf(const std::string &path) {
	const std::string name = FileNameOf(path);
	const size_t p = name.find_last_of('.');
	return p == std::string::npos || p == 0 ? name : name.substr(0, p);
}

std::string ParentDirOf(const std::string &path) {
	const size_t p = path.find_last_of('/');
	if (p == std::string::npos) {
		return ".";
	}
	return p == 0 ? "/" : path.substr(0, p);
}

std::string JoinPath(const std::string &a, const std::string &b) {
	if (a.empty()) {
		return b;
	}
	if (a.back() == '/') {
		return a + b;
	}
	return a + "/" + b;
}

std::string SanitizeText(const std::string &s) {
	std::string out;
	out.reserve(s.size());
	size_t i = 0;
	while (i < s.size()) {
		const unsigned char c = static_cast<unsigned char>(s[i]);
		size_t len = 0;
		if (c < 0x80) {
			len = 1;
		} else if ((c >> 5) == 6) {
			len = 2;
		} else if ((c >> 4) == 14) {
			len = 3;
		} else if ((c >> 3) == 30) {
			len = 4;
		}
		bool ok = len > 0 && i + len <= s.size();
		for (size_t k = 1; ok && k < len; k++) {
			ok = (static_cast<unsigned char>(s[i + k]) >> 6) == 2;
		}
		if (!ok) {
			i++;
			continue;
		}
		if (len == 1 && (c < 0x20 || c == 0x7F)) {
			if (c == '\n' || c == '\t') {
				out += ' ';
			}
			i++;
			continue;
		}
		out.append(s, i, len);
		i += len;
	}
	return Trim(out);
}

std::string HashId(const std::string &s) {
	uint64_t h = 1469598103934665603ull;
	for (unsigned char c : s) {
		h ^= c;
		h *= 1099511628211ull;
	}
	char buf[17];
	std::snprintf(buf, sizeof(buf), "%016llx", static_cast<unsigned long long>(h));
	return buf;
}

std::string FormatBytes(uint64_t bytes) {
	const char *units[] = {"B", "KB", "MB", "GB", "TB"};
	double v = static_cast<double>(bytes);
	int u = 0;
	while (v >= 1024.0 && u < 4) {
		v /= 1024.0;
		u++;
	}
	char buf[32];
	if (u == 0) {
		std::snprintf(buf, sizeof(buf), "%llu B", static_cast<unsigned long long>(bytes));
	} else {
		std::snprintf(buf, sizeof(buf), "%.2f %s", v, units[u]);
	}
	return buf;
}

} // namespace maxps2
