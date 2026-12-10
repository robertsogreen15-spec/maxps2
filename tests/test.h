// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstdio>
#include <functional>
#include <string>
#include <vector>

namespace t {
struct Case {
	const char *name;
	std::function<void()> fn;
};
std::vector<Case> &Registry();
extern int failures;
struct Reg {
	Reg(const char *n, std::function<void()> f) { Registry().push_back({n, std::move(f)}); }
};
} // namespace t

#define TEST(name)                                                                                                     \
	static void name();                                                                                                \
	static t::Reg reg_##name(#name, name);                                                                             \
	static void name()

#define CHECK(cond)                                                                                                    \
	do {                                                                                                               \
		if (!(cond)) {                                                                                                 \
			std::printf("  %s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond);                                     \
			t::failures++;                                                                                             \
		}                                                                                                              \
	} while (0)

#define CHECK_EQ(a, b)                                                                                                 \
	do {                                                                                                               \
		const auto va = (a);                                                                                           \
		const auto vb = (b);                                                                                           \
		if (!(va == vb)) {                                                                                             \
			std::printf("  %s:%d: %s == %s failed\n", __FILE__, __LINE__, #a, #b);                                     \
			t::failures++;                                                                                             \
		}                                                                                                              \
	} while (0)
