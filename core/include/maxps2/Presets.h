// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: per-game performance presets, turned into the emulator cores' own option values.
#pragma once

#include "maxps2/GameInfo.h"

#include <map>
#include <string>
#include <vector>

namespace maxps2 {

struct Preset {
	std::string id;          // "quality", "balanced", "compatibility", "performance", "max_performance"
	std::string name;        // Shown to the user
	std::string description; // One plain sentence
};

const std::vector<Preset> &AllPresets();
const Preset *FindPreset(const std::string &id);

// What the Mac can do, used to choose a sensible default.
struct HardwareProfile {
	std::string model;      // "iMac16,2"
	std::string cpu;        // "Intel(R) Core(TM) i5-5675R CPU @ 3.10GHz"
	int physicalCores = 0;
	int logicalCores = 0;
	uint64_t memoryBytes = 0;
	std::string gpu;        // "Intel Iris Pro Graphics 6200"
	std::string glVersion;  // "4.1 INTEL-10.25.24"
	std::string osVersion;  // "10.12.5"
};

enum class HardwareTier { Minimum, Balanced, Performance };
HardwareTier ClassifyHardware(const HardwareProfile &hw);
const char *TierName(HardwareTier t);
// The preset Maxps2 picks for games set to "default" on this Mac.
std::string RecommendedPreset(const HardwareProfile &hw, GameSystem system);

// Core option values (libretro "key" -> "value") for one game. Options the core doesn't declare are skipped by
// the player, which logs them, so a core update that renames an option can't break a launch.
std::map<std::string, std::string> CoreOptionsFor(GameSystem system, const std::string &presetId,
												  const std::map<std::string, std::string> &userOverrides = {});

// Front-end side of a preset.
struct PlayerSettings {
	bool vsync = true;
	bool showPerformanceOverlay = false;
	int audioLatencyMs = 64;
	float fastForwardSpeed = 2.0f;
	bool integerScaling = false;
	bool keepAspect = true;
};
PlayerSettings PlayerSettingsFor(const std::string &presetId);

} // namespace maxps2
