// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: reads binary glTF 2.0 (.glb) avatars, such as 360sona exports, into plain arrays the Mac app turns
// into a SceneKit scene. SceneKit on macOS 10.12 can't open glTF itself.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace maxps2 {

struct GltfNode {
	std::string name;
	int parent = -1;
	std::vector<int> children;
	float translation[3] = {0, 0, 0};
	float rotation[4] = {0, 0, 0, 1}; // x, y, z, w
	float scale[3] = {1, 1, 1};
	bool hasMatrix = false;
	float matrix[16] = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}; // column-major
	int mesh = -1, skin = -1;
};

struct GltfPrimitive {
	std::vector<float> positions, normals, uvs; // 3, 3, 2 per vertex
	std::vector<uint16_t> joints;               // 4 per vertex (indices into the skin's joint list)
	std::vector<float> weights;                 // 4 per vertex
	std::vector<uint32_t> indices;              // triangles
	int material = -1;
	size_t VertexCount() const { return positions.size() / 3; }
};

struct GltfMesh {
	std::string name;
	std::vector<GltfPrimitive> primitives;
};

struct GltfMaterial {
	std::string name;
	float baseColor[4] = {1, 1, 1, 1};
	int image = -1; // base colour texture, index into images
	bool unlit = false, doubleSided = false;
	std::string alphaMode = "OPAQUE";
	float alphaCutoff = 0.5f;
};

struct GltfImage {
	std::string mimeType;
	std::vector<uint8_t> data; // PNG or JPEG bytes
};

struct GltfSkin {
	std::vector<int> joints;           // node indices
	std::vector<float> inverseBind;    // 16 floats per joint, column-major
	int skeleton = -1;
};

struct GltfModel {
	std::vector<GltfNode> nodes;
	std::vector<GltfMesh> meshes;
	std::vector<GltfMaterial> materials;
	std::vector<GltfImage> images;
	std::vector<GltfSkin> skins;
	std::vector<int> roots; // nodes of the default scene
	std::string generator;
	int FindNode(const std::string &name) const;
};

bool LoadGlb(const std::string &path, GltfModel *model, std::string *error);
bool ParseGlb(const std::vector<uint8_t> &bytes, GltfModel *model, std::string *error);

} // namespace maxps2
