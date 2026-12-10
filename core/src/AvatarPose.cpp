// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/AvatarPose.h"

#include <cmath>

namespace maxps2 {

namespace {
constexpr double kPi = 3.14159265358979323846;
}

Quat QuatFromAxisAngle(double ax, double ay, double az, double degrees) {
	const double len = std::sqrt(ax * ax + ay * ay + az * az);
	if (len < 1e-9) {
		return {};
	}
	const double h = degrees * kPi / 360.0, s = std::sin(h) / len;
	return {ax * s, ay * s, az * s, std::cos(h)};
}

Quat QuatMul(const Quat &a, const Quat &b) {
	return {a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
			a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w, a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z};
}

Quat QuatNormalize(const Quat &q) {
	const double n = std::sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
	if (n < 1e-12) {
		return {};
	}
	return {q.x / n, q.y / n, q.z / n, q.w / n};
}

Quat ApplyParentSpaceTurn(const Quat &rest, const Quat &delta) { return QuatNormalize(QuatMul(delta, rest)); }

const std::vector<std::string> &AvatarAnimations() {
	static const std::vector<std::string> names = {"Idle", "Wave", "Chill", "Gaming", "Dance"};
	return names;
}

namespace {
// Axes, for a body standing up and facing the viewer (+Z): X runs to the avatar's left, Y up.
Quat Turn(double x, double y, double z) {
	Quat q = QuatFromAxisAngle(0, 0, 1, z);
	q = QuatMul(QuatFromAxisAngle(0, 1, 0, y), q);
	return QuatMul(QuatFromAxisAngle(1, 0, 0, x), q);
}
void Set(std::map<std::string, BonePose> &p, const char *bone, double x, double y, double z) { p[bone].turn = Turn(x, y, z); }
double Ease(double t) { return t <= 0 ? 0 : t >= 1 ? 1 : t * t * (3 - 2 * t); }
} // namespace

std::map<std::string, BonePose> AvatarPoseAt(const std::string &a, double t) {
	std::map<std::string, BonePose> p;
	// Breathing and a slow look around, under every animation.
	const double breathe = std::sin(t * 2 * kPi / 4.0);
	Set(p, "Chest", 1.5 * breathe, 0, 0);
	Set(p, "Head", 0, 0, 0);
	const double in = Ease(t / 0.6); // Blend in from the rest pose over 0.6 s
	if (a == "Wave") {
		// Right arm up beside the head, forearm waving.
		Set(p, "RightUpperArm", 0, 0, -95 * in);
		Set(p, "RightLowerArm", 0, 0, -(75 + 25 * std::sin(t * 2 * kPi * 1.6)) * in);
		Set(p, "Head", 0, 10 * in, -4 * in);
		Set(p, "Spine", 0, 0, 3 * in);
		Set(p, "LeftUpperArm", 0, 0, 3 * breathe);
	} else if (a == "Chill") {
		// Nodding to a beat, shoulders loose, weight shifting.
		const double beat = std::sin(t * 2 * kPi * 1.5);
		Set(p, "Neck", 7 * (0.5 + 0.5 * beat) * in, 0, 0);
		Set(p, "Head", 5 * (0.5 + 0.5 * beat) * in, 12 * std::sin(t * 0.7) * in, 0);
		Set(p, "Hips", 0, 6 * std::sin(t * 2 * kPi * 0.375) * in, 3 * std::sin(t * 2 * kPi * 0.75) * in);
		Set(p, "LeftShoulder", 0, 0, 4 * beat * in);
		Set(p, "RightShoulder", 0, 0, -4 * beat * in);
		Set(p, "LeftUpperArm", 6 * beat * in, 0, 0);
		Set(p, "RightUpperArm", -6 * beat * in, 0, 0);
		p["Hips"].lift = 0.008 * (0.5 + 0.5 * beat) * in;
	} else if (a == "Gaming") {
		// Hands out in front holding a pad, eyes down, thumbs busy.
		Set(p, "LeftUpperArm", -55 * in, -25 * in, 20 * in);
		Set(p, "RightUpperArm", -55 * in, 25 * in, -20 * in);
		Set(p, "LeftLowerArm", 0, (-55 + 4 * std::sin(t * 9)) * in, 0);
		Set(p, "RightLowerArm", 0, (55 + 4 * std::sin(t * 11)) * in, 0);
		Set(p, "LeftThumbProximal", 0, 0, 15 * std::sin(t * 13) * in);
		Set(p, "RightThumbProximal", 0, 0, 15 * std::sin(t * 17) * in);
		Set(p, "Head", 14 * in, 4 * std::sin(t * 0.9) * in, 0);
		Set(p, "Spine", 5 * in, 0, 0);
	} else if (a == "Dance") {
		// Side step with arms pumping, on 2 beats per second.
		const double b = std::sin(t * 2 * kPi * 1.0);
		const double b2 = std::sin(t * 2 * kPi * 2.0);
		Set(p, "Hips", 0, 15 * b * in, 6 * b * in);
		Set(p, "Spine", 0, -10 * b * in, -4 * b * in);
		Set(p, "Chest", 1.5 * breathe, -6 * b * in, -3 * b * in);
		Set(p, "LeftUpperArm", (-30 + 25 * b2) * in, 0, 35 * in);
		Set(p, "RightUpperArm", (-30 - 25 * b2) * in, 0, -35 * in);
		Set(p, "LeftLowerArm", 0, -70 * in, 0);
		Set(p, "RightLowerArm", 0, 70 * in, 0);
		Set(p, "LeftUpperLeg", -10 * (0.5 + 0.5 * b) * in, 0, 0);
		Set(p, "RightUpperLeg", -10 * (0.5 - 0.5 * b) * in, 0, 0);
		Set(p, "Head", 6 * b2 * in, 0, 0);
		p["Hips"].lift = 0.02 * std::fabs(b2) * in;
	} else {
		// Idle: weight shift, arms swaying a little, looking around now and then.
		Set(p, "Hips", 0, 3 * std::sin(t * 0.4), 1.5 * std::sin(t * 0.5));
		Set(p, "Spine", 0, -2 * std::sin(t * 0.4), 0);
		Set(p, "Head", 2 * std::sin(t * 0.3), 14 * std::sin(t * 0.35) * std::sin(t * 0.11), 0);
		Set(p, "LeftUpperArm", 3 * std::sin(t * 0.8), 0, 2 * breathe);
		Set(p, "RightUpperArm", -3 * std::sin(t * 0.8 + 0.5), 0, -2 * breathe);
	}
	return p;
}

} // namespace maxps2
