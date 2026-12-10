// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Milestones.h"

#include <algorithm>

namespace maxps2 {

std::vector<Milestone> ComputeMilestones(const Library &lib) {
	size_t games = 0, ps2 = 0, psp = 0, played = 0, favorites = 0, playedPs2 = 0, playedPsp = 0;
	uint64_t seconds = 0, longest = 0;
	for (const auto &e : lib.Entries()) {
		games++;
		ps2 += e.info.system == GameSystem::PS2;
		psp += e.info.system == GameSystem::PSP;
		favorites += e.favorite;
		if (e.sessions > 0) {
			played++;
			playedPs2 += e.info.system == GameSystem::PS2;
			playedPsp += e.info.system == GameSystem::PSP;
		}
		seconds += e.playSeconds;
		longest = std::max<uint64_t>(longest, e.playSeconds);
	}
	auto ratio = [](double have, double need) { return std::min(1.0, need > 0 ? have / need : 0.0); };
	std::vector<Milestone> m = {
		{"first_game", "Welcome aboard", "Add your first game to the library.", false, ratio(games, 1)},
		{"collector", "Collector", "Have 25 games in your library.", false, ratio(games, 25)},
		{"both_worlds", "Both worlds", "Play a PS2 game and a PSP game.", false,
		 (std::min<size_t>(playedPs2, 1) + std::min<size_t>(playedPsp, 1)) / 2.0},
		{"first_play", "Press Start", "Play any game.", false, ratio(played, 1)},
		{"explorer", "Explorer", "Play 10 different games.", false, ratio(played, 10)},
		{"hour", "Settling in", "Play for one hour in total.", false, ratio(seconds, 3600)},
		{"marathon", "Marathon", "Play one game for 10 hours.", false, ratio(longest, 36000)},
		{"century", "Century", "Play for 100 hours in total.", false, ratio(seconds, 360000)},
		{"favorites", "Favourites", "Mark 5 games as favourites.", false, ratio(favorites, 5)},
		{"ps2_shelf", "PS2 shelf", "Have 10 PS2 games in your library.", false, ratio(ps2, 10)},
		{"psp_shelf", "PSP shelf", "Have 10 PSP games in your library.", false, ratio(psp, 10)},
	};
	for (auto &x : m) {
		x.earned = x.progress >= 1.0;
	}
	return m;
}

} // namespace maxps2
