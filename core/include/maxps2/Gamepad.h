// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: turns raw USB/Bluetooth game controller reports (HID buttons, axes, hat) into a PadState.
// The Mac app reads the controller with IOKit and feeds the values in here, so this stays testable anywhere.
#pragma once

#include "maxps2/LibretroHost.h"

#include <cstdint>
#include <map>
#include <string>

namespace maxps2 {

enum class Axis { LeftX, LeftY, RightX, RightY, L2, R2, None };

struct GamepadProfile {
	std::string name;                     // "DualShock 4", "Xbox 360 Controller"
	std::map<int, PadButton> buttons;     // HID button number (1-based) -> pad button
	std::map<int, Axis> axes;             // HID generic-desktop usage (0x30 X ... 0x35 Rz) -> axis
	bool dpadIsHat = true;                // D-pad reported as a hat switch
	bool triggersAreAxes = false;         // L2/R2 come as analogue axes as well as/instead of buttons
};

// Picks a profile from the USB vendor and product ids; unknown pads get a common layout.
GamepadProfile ProfileFor(uint16_t vendor, uint16_t product, const std::string &productName);

// Accumulates one controller's state as HID values arrive.
class GamepadState {
public:
	explicit GamepadState(GamepadProfile p) : profile_(std::move(p)) {}
	const GamepadProfile &Profile() const { return profile_; }

	void SetButton(int hidButton, bool down);
	// `value` scaled from the element's logical range to -1..1 (sticks) or 0..1 (triggers) by the caller.
	void SetAxis(int hidUsage, double value);
	// Hat: 0..7 clockwise from up, anything else = centred.
	void SetHat(int value);
	// D-pad sent as separate directions (0 up, 1 down, 2 left, 3 right).
	void SetDpad(int direction, bool down);

	PadState State() const;
	bool GuidePressed() const { return guide_; } // PS / Xbox button: opens the pause menu

private:
	GamepadProfile profile_;
	PadState state_;
	bool hat_[4] = {}; // up, down, left, right from the hat switch
	bool dpad_[4] = {}; // the same from separate d-pad elements
	bool guide_ = false;
	double l2_ = 0, r2_ = 0;
};

// Stick dead zone: values inside are 0, outside rescaled so the edge of the zone starts at 0.
int16_t AxisToLibretro(double v, double deadZone = 0.15);

} // namespace maxps2
