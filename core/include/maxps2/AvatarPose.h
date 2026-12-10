// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the avatar's animations, made from small turns of named humanoid bones on top of the avatar's own
// resting pose. Works with 360sona and other VRM-style rigs (Hips, Spine, Chest, Neck, Head, Left/RightUpperArm...).
#pragma once

#include <map>
#include <string>
#include <vector>

namespace maxps2 {

struct Quat {
	double x = 0, y = 0, z = 0, w = 1;
};
Quat QuatFromAxisAngle(double ax, double ay, double az, double degrees);
Quat QuatMul(const Quat &a, const Quat &b); // a then... (a * b): applies b first, then a
Quat QuatNormalize(const Quat &q);
// The new local rotation of a bone: "delta" is a turn in the parent's frame (so a turn about the world-like
// X/Y/Z axes for a body standing straight), applied on top of the rest rotation.
Quat ApplyParentSpaceTurn(const Quat &rest, const Quat &delta);

struct BonePose {
	Quat turn;              // parent-space turn on top of the rest rotation
	double lift = 0;        // metres added to the bone's rest position on Y (only used for Hips)
};
const std::vector<std::string> &AvatarAnimations(); // "Idle", "Wave", "Chill", "Gaming", "Dance"
// Pose at time t (seconds since the animation started). Bones that aren't listed stay at rest.
std::map<std::string, BonePose> AvatarPoseAt(const std::string &animation, double t);

} // namespace maxps2
