// SPDX-License-Identifier: GPL-3.0-or-later
// Minimal test runner: no dependencies, works on Linux and macOS 10.12.
#include "test.h"

#include <cstdio>
#include <vector>

namespace t {
std::vector<Case> &Registry() {
	static std::vector<Case> cases;
	return cases;
}
int failures = 0;
} // namespace t

int main(int argc, char **argv) {
	int ran = 0;
	for (auto &c : t::Registry()) {
		if (argc > 1 && std::string(argv[1]) != c.name) {
			continue;
		}
		const int before = t::failures;
		c.fn();
		ran++;
		std::printf("%s %s\n", t::failures == before ? "PASS" : "FAIL", c.name);
	}
	std::printf("%d tests, %d failed checks\n", ran, t::failures);
	return t::failures == 0 && ran > 0 ? 0 : 1;
}
