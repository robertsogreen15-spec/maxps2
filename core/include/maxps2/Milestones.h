// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: local milestones (the Mac version of DeadPX3's achievements). Worked out from the library's own
// play history, so nothing is sent anywhere.
#pragma once

#include "maxps2/Library.h"

#include <string>
#include <vector>

namespace maxps2 {

struct Milestone {
	std::string id, name, description;
	bool earned = false;
	double progress = 0; // 0..1
};

std::vector<Milestone> ComputeMilestones(const Library &lib);

} // namespace maxps2
