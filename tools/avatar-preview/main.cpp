// SPDX-License-Identifier: GPL-3.0-or-later
// Draws the avatar in each animation (software skinning, flat shading) into one PNG, so poses can be checked
// on any machine:  maxps2-avatar-preview Avatar.glb out.png
#include "maxps2/AvatarPose.h"
#include "maxps2/Gltf.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#include <stb/stb_image_write.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <functional>
#include <vector>

using namespace maxps2;
using Mat = std::array<double, 16>; // column-major

static Mat Mul(const Mat &a, const Mat &b) {
	Mat r{};
	for (int c = 0; c < 4; c++)
		for (int rr = 0; rr < 4; rr++) {
			double s = 0;
			for (int k = 0; k < 4; k++) s += a[k * 4 + rr] * b[c * 4 + k];
			r[c * 4 + rr] = s;
		}
	return r;
}
static Mat Trs(const double t[3], const Quat &q, const double s[3]) {
	const double x = q.x, y = q.y, z = q.z, w = q.w;
	Mat m{1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0,
		  2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0,
		  2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0,
		  t[0], t[1], t[2], 1};
	for (int c = 0; c < 3; c++)
		for (int r = 0; r < 3; r++) m[c * 4 + r] *= s[c];
	return m;
}

int main(int argc, char **argv) {
	if (argc < 3) return 2;
	GltfModel m;
	std::string err;
	if (!LoadGlb(argv[1], &m, &err)) {
		std::fprintf(stderr, "%s\n", err.c_str());
		return 1;
	}
	const std::vector<double> times = {0.0, 1.0, 2.2, 3.4};
	const int cell = 300, W = cell * static_cast<int>(times.size()), H = cell * static_cast<int>(AvatarAnimations().size());
	std::vector<uint8_t> img(static_cast<size_t>(W) * H * 3, 30);
	std::vector<float> zbuf(static_cast<size_t>(W) * H, -1e9f);
	const uint8_t palette[9][3] = {{200, 150, 120}, {210, 160, 130}, {60, 40, 30}, {220, 60, 60}, {240, 240, 240},
								   {80, 110, 190}, {230, 200, 60}, {200, 220, 255}, {20, 20, 20}};
	for (size_t ai = 0; ai < AvatarAnimations().size(); ai++) {
		for (size_t ti = 0; ti < times.size(); ti++) {
			auto pose = AvatarPoseAt(AvatarAnimations()[ai], times[ti]);
			std::vector<Mat> global(m.nodes.size());
			std::vector<bool> done(m.nodes.size(), false);
			std::function<void(int)> calc = [&](int i) {
				if (done[i]) return;
				const GltfNode &n = m.nodes[i];
				double t[3] = {n.translation[0], n.translation[1], n.translation[2]};
				double s[3] = {n.scale[0], n.scale[1], n.scale[2]};
				Quat q{n.rotation[0], n.rotation[1], n.rotation[2], n.rotation[3]};
				auto it = pose.find(n.name);
				if (it != pose.end()) {
					q = ApplyParentSpaceTurn(q, it->second.turn);
					t[1] += it->second.lift;
				}
				Mat local = Trs(t, q, s);
				if (n.parent >= 0) {
					calc(n.parent);
					global[i] = Mul(global[n.parent], local);
				} else {
					global[i] = local;
				}
				done[i] = true;
			};
			for (size_t i = 0; i < m.nodes.size(); i++) calc(static_cast<int>(i));
			const GltfSkin &skin = m.skins[0];
			std::vector<Mat> joint(skin.joints.size());
			for (size_t k = 0; k < skin.joints.size(); k++) {
				Mat ib;
				for (int e = 0; e < 16; e++) ib[e] = skin.inverseBind[k * 16 + e];
				joint[k] = Mul(global[skin.joints[k]], ib);
			}
			const int ox = static_cast<int>(ti) * cell, oy = static_cast<int>(ai) * cell;
			for (size_t ni = 0; ni < m.nodes.size(); ni++) {
				const GltfNode &n = m.nodes[ni];
				if (n.mesh < 0) continue;
				for (const auto &p : m.meshes[n.mesh].primitives) {
					const size_t nv = p.VertexCount();
					std::vector<double> sp(nv * 3), sn(nv * 3);
					for (size_t v = 0; v < nv; v++) {
						double acc[3] = {0, 0, 0}, nacc[3] = {0, 0, 0};
						for (int k = 0; k < 4; k++) {
							const double w = p.weights[v * 4 + k];
							if (w <= 0) continue;
							const Mat &J = joint[p.joints[v * 4 + k]];
							for (int r = 0; r < 3; r++) {
								acc[r] += w * (J[r] * p.positions[v * 3] + J[4 + r] * p.positions[v * 3 + 1] + J[8 + r] * p.positions[v * 3 + 2] + J[12 + r]);
								nacc[r] += w * (J[r] * p.normals[v * 3] + J[4 + r] * p.normals[v * 3 + 1] + J[8 + r] * p.normals[v * 3 + 2]);
							}
						}
						for (int r = 0; r < 3; r++) { sp[v * 3 + r] = acc[r]; sn[v * 3 + r] = nacc[r]; }
					}
					const uint8_t *col = palette[n.mesh % 9];
					for (size_t f = 0; f + 2 < p.indices.size(); f += 3) {
						double X[3], Y[3], Z[3];
						double nz = 0;
						for (int k = 0; k < 3; k++) {
							const uint32_t v = p.indices[f + k];
							X[k] = ox + cell / 2 + sp[v * 3] * 150;
							Y[k] = oy + cell - 20 - sp[v * 3 + 1] * 150;
							Z[k] = sp[v * 3 + 2];
							const double l = std::sqrt(sn[v * 3] * sn[v * 3] + sn[v * 3 + 1] * sn[v * 3 + 1] + sn[v * 3 + 2] * sn[v * 3 + 2]) + 1e-9;
							nz += (0.6 * sn[v * 3 + 2] + 0.5 * sn[v * 3 + 1] + 0.3 * sn[v * 3]) / l / 3;
						}
						const double shade = 0.35 + 0.65 * std::max(0.0, nz);
						const int x0 = std::max(ox, (int)std::floor(std::min({X[0], X[1], X[2]})));
						const int x1 = std::min(ox + cell - 1, (int)std::ceil(std::max({X[0], X[1], X[2]})));
						const int y0 = std::max(oy, (int)std::floor(std::min({Y[0], Y[1], Y[2]})));
						const int y1 = std::min(oy + cell - 1, (int)std::ceil(std::max({Y[0], Y[1], Y[2]})));
						const double area = (X[1] - X[0]) * (Y[2] - Y[0]) - (X[2] - X[0]) * (Y[1] - Y[0]);
						if (std::fabs(area) < 1e-9) continue;
						for (int y = y0; y <= y1; y++)
							for (int x = x0; x <= x1; x++) {
								const double w0 = ((X[1] - x) * (Y[2] - y) - (X[2] - x) * (Y[1] - y)) / area;
								const double w1 = ((X[2] - x) * (Y[0] - y) - (X[0] - x) * (Y[2] - y)) / area;
								const double w2 = 1 - w0 - w1;
								if (w0 < 0 || w1 < 0 || w2 < 0) continue;
								const float z = static_cast<float>(w0 * Z[0] + w1 * Z[1] + w2 * Z[2]);
								float &zb = zbuf[static_cast<size_t>(y) * W + x];
								if (z <= zb) continue;
								zb = z;
								uint8_t *px = &img[(static_cast<size_t>(y) * W + x) * 3];
								for (int c = 0; c < 3; c++) px[c] = static_cast<uint8_t>(std::min(255.0, col[c] * shade));
							}
					}
				}
			}
		}
	}
	return stbi_write_png(argv[2], W, H, 3, img.data(), W * 3) ? 0 : 1;
}
