// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Gamepad.h"

#include <algorithm>
#include <cmath>

namespace maxps2 {

namespace {
constexpr int kGuideButton = -1; // Marker in button maps for the PS / Xbox Guide button

// HID generic desktop usages
constexpr int X = 0x30, Y = 0x31, Z = 0x32, Rx = 0x33, Ry = 0x34, Rz = 0x35;

GamepadProfile Sony(const std::string &name) {
	GamepadProfile p;
	p.name = name;
	p.buttons = {{1, PadButton::Y}, {2, PadButton::B},       {3, PadButton::A},      {4, PadButton::X},
				 {5, PadButton::L1}, {6, PadButton::R1},     {7, PadButton::L2},     {8, PadButton::R2},
				 {9, PadButton::Select}, {10, PadButton::Start}, {11, PadButton::L3}, {12, PadButton::R3},
				 {13, static_cast<PadButton>(kGuideButton)}};
	p.axes = {{X, Axis::LeftX}, {Y, Axis::LeftY}, {Z, Axis::RightX}, {Rz, Axis::RightY}, {Rx, Axis::L2}, {Ry, Axis::R2}};
	p.triggersAreAxes = true;
	return p;
}

// Layout the open-source 360Controller driver reports on macOS 10.12.
GamepadProfile Xbox360() {
	GamepadProfile p;
	p.name = "Xbox 360 Controller";
	p.buttons = {{1, PadButton::B},      {2, PadButton::A},      {3, PadButton::Y},     {4, PadButton::X},
				 {5, PadButton::L1},     {6, PadButton::R1},     {7, PadButton::L3},    {8, PadButton::R3},
				 {9, PadButton::Start},  {10, PadButton::Select}, {11, static_cast<PadButton>(kGuideButton)},
				 {12, PadButton::Up},    {13, PadButton::Down},  {14, PadButton::Left}, {15, PadButton::Right}};
	p.axes = {{X, Axis::LeftX}, {Y, Axis::LeftY}, {Rx, Axis::RightX}, {Ry, Axis::RightY}, {Z, Axis::L2}, {Rz, Axis::R2}};
	p.dpadIsHat = false;
	p.triggersAreAxes = true;
	return p;
}

GamepadProfile Generic(const std::string &name) {
	GamepadProfile p;
	p.name = name.empty() ? "Game controller" : name;
	p.buttons = {{1, PadButton::B},      {2, PadButton::A},      {3, PadButton::Y},     {4, PadButton::X},
				 {5, PadButton::L1},     {6, PadButton::R1},     {7, PadButton::L2},    {8, PadButton::R2},
				 {9, PadButton::Select}, {10, PadButton::Start}, {11, PadButton::L3},   {12, PadButton::R3},
				 {13, static_cast<PadButton>(kGuideButton)}};
	p.axes = {{X, Axis::LeftX}, {Y, Axis::LeftY}, {Z, Axis::RightX}, {Rz, Axis::RightY}};
	return p;
}
} // namespace

GamepadProfile ProfileFor(uint16_t vendor, uint16_t product, const std::string &productName) {
	if (vendor == 0x054C) {
		switch (product) {
		case 0x05C4:
		case 0x09CC:
		case 0x0BA0:
			return Sony("DualShock 4");
		case 0x0CE6:
		case 0x0DF2:
			return Sony("DualSense");
		default:
			break;
		}
	}
	if (vendor == 0x045E && (product == 0x028E || product == 0x028F || product == 0x0719)) {
		return Xbox360();
	}
	return Generic(productName);
}

void GamepadState::SetButton(int hidButton, bool down) {
	auto it = profile_.buttons.find(hidButton);
	if (it == profile_.buttons.end()) {
		return;
	}
	if (static_cast<int>(it->second) == kGuideButton) {
		guide_ = down;
		return;
	}
	state_.buttons[static_cast<int>(it->second)] = down;
}

int16_t AxisToLibretro(double v, double deadZone) {
	v = std::max(-1.0, std::min(1.0, v));
	const double a = std::fabs(v);
	if (a < deadZone) {
		return 0;
	}
	const double scaled = (a - deadZone) / (1.0 - deadZone) * (v < 0 ? -1 : 1);
	return static_cast<int16_t>(std::lround(scaled * 32767.0));
}

void GamepadState::SetAxis(int hidUsage, double value) {
	auto it = profile_.axes.find(hidUsage);
	if (it == profile_.axes.end()) {
		return;
	}
	switch (it->second) {
	case Axis::LeftX: state_.leftX = AxisToLibretro(value); break;
	case Axis::LeftY: state_.leftY = AxisToLibretro(value); break;
	case Axis::RightX: state_.rightX = AxisToLibretro(value); break;
	case Axis::RightY: state_.rightY = AxisToLibretro(value); break;
	case Axis::L2: l2_ = value; break;
	case Axis::R2: r2_ = value; break;
	case Axis::None: break;
	}
}

void GamepadState::SetHat(int v) {
	// 0 up, 1 up-right, 2 right, 3 down-right, 4 down, 5 down-left, 6 left, 7 up-left
	const bool valid = v >= 0 && v <= 7;
	hat_[0] = valid && (v == 7 || v == 0 || v == 1);
	hat_[3] = valid && (v >= 1 && v <= 3);
	hat_[1] = valid && (v >= 3 && v <= 5);
	hat_[2] = valid && (v >= 5 && v <= 7);
}

void GamepadState::SetDpad(int direction, bool down) {
	if (direction >= 0 && direction < 4) {
		dpad_[direction] = down;
	}
}

PadState GamepadState::State() const {
	PadState s = state_;
	static const PadButton dirs[4] = {PadButton::Up, PadButton::Down, PadButton::Left, PadButton::Right};
	for (int i = 0; i < 4; i++) {
		s.buttons[static_cast<int>(dirs[i])] |= dpad_[i];
	}
	if (profile_.dpadIsHat) {
		s.buttons[static_cast<int>(PadButton::Up)] |= hat_[0];
		s.buttons[static_cast<int>(PadButton::Down)] |= hat_[1];
		s.buttons[static_cast<int>(PadButton::Left)] |= hat_[2];
		s.buttons[static_cast<int>(PadButton::Right)] |= hat_[3];
	}
	if (profile_.triggersAreAxes) {
		s.buttons[static_cast<int>(PadButton::L2)] |= l2_ > 0.5;
		s.buttons[static_cast<int>(PadButton::R2)] |= r2_ > 0.5;
	}
	return s;
}

} // namespace maxps2
