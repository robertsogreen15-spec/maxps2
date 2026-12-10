// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Presets.h"
#include "maxps2/Util.h"

namespace maxps2 {

const std::vector<Preset> &AllPresets() {
	static const std::vector<Preset> presets = {
		{"quality", "Best Quality", "Sharpest picture this Mac can keep smooth in lighter games."},
		{"balanced", "Balanced", "A sharper picture with speed to spare for most games."},
		{"compatibility", "Compatibility", "Accurate settings for games that glitch with the faster ones."},
		{"performance", "Performance", "Original resolution and frame skipping when a game falls behind."},
		{"max_performance", "Maximum Performance", "Every speed-up, for heavy games. Some effects may look wrong."},
	};
	return presets;
}

const Preset *FindPreset(const std::string &id) {
	for (const auto &p : AllPresets()) {
		if (p.id == id) {
			return &p;
		}
	}
	return nullptr;
}

HardwareTier ClassifyHardware(const HardwareProfile &hw) {
	const std::string gpu = ToLower(hw.gpu);
	const bool dedicated = gpu.find("radeon") != std::string::npos || gpu.find("geforce") != std::string::npos;
	const bool irisPro = gpu.find("iris pro") != std::string::npos;
	if (hw.physicalCores <= 2 || hw.memoryBytes < (6ull << 30)) {
		return HardwareTier::Minimum; // e.g. the 1.6 GHz dual-core iMac with HD Graphics 6000
	}
	if (dedicated && hw.physicalCores >= 4) {
		return HardwareTier::Performance;
	}
	if (irisPro || hw.physicalCores >= 4) {
		return HardwareTier::Balanced;
	}
	return HardwareTier::Minimum;
}

const char *TierName(HardwareTier t) {
	switch (t) {
	case HardwareTier::Minimum: return "Minimum";
	case HardwareTier::Balanced: return "Balanced";
	case HardwareTier::Performance: return "Performance";
	}
	return "";
}

std::string RecommendedPreset(const HardwareProfile &hw, GameSystem system) {
	const HardwareTier t = ClassifyHardware(hw);
	if (system == GameSystem::PS2) {
		// PS2 emulation is CPU-heavy on any Intel iMac; never start above Balanced.
		return t == HardwareTier::Minimum ? "max_performance" : "performance";
	}
	switch (t) {
	case HardwareTier::Minimum: return "performance";
	case HardwareTier::Balanced: return "balanced";
	case HardwareTier::Performance: return "quality";
	}
	return "balanced";
}

std::map<std::string, std::string> CoreOptionsFor(GameSystem system, const std::string &presetId,
												  const std::map<std::string, std::string> &userOverrides) {
	std::map<std::string, std::string> o;
	if (system == GameSystem::PSP) {
		// PPSSPP's libretro option keys. "auto" follows the player's preferred context, OpenGL core profile.
		// Never "opengl": that is PPSSPP's compatibility-profile path, which macOS doesn't offer next to
		// the 4.1 core profile, and it leaves the picture black.
		o["ppsspp_backend"] = "auto";
		o["ppsspp_cpu_core"] = "JIT";
		o["ppsspp_fast_memory"] = "enabled";
		o["ppsspp_texture_filtering"] = "Auto";
		o["ppsspp_skip_buffer_effects"] = "disabled";
		o["ppsspp_auto_frameskip"] = "disabled";
		o["ppsspp_frameskip"] = "disabled";
		o["ppsspp_texture_scaling_level"] = "disabled";
		o["ppsspp_texture_anisotropic_filtering"] = "4x";
		if (presetId == "quality") {
			o["ppsspp_internal_resolution"] = "1440x816";
			o["ppsspp_texture_anisotropic_filtering"] = "16x";
		} else if (presetId == "balanced") {
			o["ppsspp_internal_resolution"] = "960x544";
		} else if (presetId == "compatibility") {
			o["ppsspp_internal_resolution"] = "960x544";
			o["ppsspp_fast_memory"] = "disabled";
		} else if (presetId == "performance") {
			o["ppsspp_internal_resolution"] = "480x272";
			o["ppsspp_auto_frameskip"] = "enabled";
			o["ppsspp_skip_buffer_effects"] = "disabled";
			o["ppsspp_texture_anisotropic_filtering"] = "disabled";
		} else { // max_performance
			o["ppsspp_internal_resolution"] = "480x272";
			o["ppsspp_auto_frameskip"] = "enabled";
			o["ppsspp_frameskip"] = "1";
			o["ppsspp_skip_buffer_effects"] = "enabled";
			o["ppsspp_texture_anisotropic_filtering"] = "disabled";
		}
	} else if (system == GameSystem::PS2) {
		// Play!'s libretro option keys.
		o["play_presentation_mode"] = "Fit Screen";
		o["play_bilinear_filtering"] = "false";
		if (presetId == "quality") {
			o["play_res_multi"] = "2x";
			o["play_bilinear_filtering"] = "true";
		} else if (presetId == "balanced") {
			o["play_res_multi"] = "2x";
		} else {
			o["play_res_multi"] = "1x";
		}
	}
	for (const auto &kv : userOverrides) {
		o[kv.first] = kv.second;
	}
	return o;
}

PlayerSettings PlayerSettingsFor(const std::string &presetId) {
	PlayerSettings s;
	if (presetId == "performance" || presetId == "max_performance") {
		s.audioLatencyMs = 96; // More buffering hides short stalls instead of crackling.
	}
	return s;
}

} // namespace maxps2
