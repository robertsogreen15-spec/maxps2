// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/Gltf.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <cstring>
#include <fstream>
#include <iterator>

namespace maxps2 {

using json = nlohmann::json;

int GltfModel::FindNode(const std::string &name) const {
	for (size_t i = 0; i < nodes.size(); i++) {
		if (nodes[i].name == name) {
			return static_cast<int>(i);
		}
	}
	return -1;
}

namespace {

struct Ctx {
	const json &j;
	const uint8_t *bin;
	size_t binSize;
	std::string *error;
};

int ComponentCount(const std::string &type) {
	if (type == "SCALAR") return 1;
	if (type == "VEC2") return 2;
	if (type == "VEC3") return 3;
	if (type == "VEC4") return 4;
	if (type == "MAT4") return 16;
	return 0;
}
int ComponentSize(int ct) {
	switch (ct) {
	case 5120: case 5121: return 1;
	case 5122: case 5123: return 2;
	case 5125: case 5126: return 4;
	default: return 0;
	}
}

// Reads an accessor as doubles (normalised integers become 0..1 when asked), checking every bound.
bool ReadAccessor(const Ctx &c, int index, std::vector<double> *out, int *comps, bool normalise) {
	const json &accs = c.j["accessors"];
	if (index < 0 || index >= static_cast<int>(accs.size())) {
		*c.error = "accessor out of range";
		return false;
	}
	const json &a = accs[index];
	const int count = a.value("count", 0);
	const int ct = a.value("componentType", 0);
	const int nc = ComponentCount(a.value("type", ""));
	const int cs = ComponentSize(ct);
	if (count <= 0 || nc == 0 || cs == 0) {
		*c.error = "unsupported accessor";
		return false;
	}
	*comps = nc;
	out->assign(static_cast<size_t>(count) * nc, 0.0);
	if (!a.contains("bufferView")) {
		return true; // All zeros, as the spec says.
	}
	const json &bv = c.j["bufferViews"][a["bufferView"].get<int>()];
	if (bv.value("buffer", 0) != 0) {
		*c.error = "only the .glb's own buffer is supported";
		return false;
	}
	const size_t offset = static_cast<size_t>(bv.value("byteOffset", 0)) + static_cast<size_t>(a.value("byteOffset", 0));
	const size_t elem = static_cast<size_t>(nc) * cs;
	const size_t stride = bv.contains("byteStride") ? bv["byteStride"].get<size_t>() : elem;
	const size_t viewEnd = static_cast<size_t>(bv.value("byteOffset", 0)) + bv.value("byteLength", 0);
	if (viewEnd > c.binSize || offset + stride * (count - 1) + elem > viewEnd) {
		*c.error = "accessor runs past the end of the file";
		return false;
	}
	const bool norm = normalise && a.value("normalized", false);
	for (int i = 0; i < count; i++) {
		const uint8_t *p = c.bin + offset + stride * i;
		for (int k = 0; k < nc; k++) {
			const uint8_t *q = p + k * cs;
			double v = 0;
			switch (ct) {
			case 5120: { int8_t x; std::memcpy(&x, q, 1); v = norm ? std::max(-1.0, x / 127.0) : x; break; }
			case 5121: { uint8_t x = *q; v = norm ? x / 255.0 : x; break; }
			case 5122: { int16_t x; std::memcpy(&x, q, 2); v = norm ? std::max(-1.0, x / 32767.0) : x; break; }
			case 5123: { uint16_t x; std::memcpy(&x, q, 2); v = norm ? x / 65535.0 : x; break; }
			case 5125: { uint32_t x; std::memcpy(&x, q, 4); v = x; break; }
			case 5126: { float x; std::memcpy(&x, q, 4); v = x; break; }
			}
			(*out)[static_cast<size_t>(i) * nc + k] = v;
		}
	}
	return true;
}

template <typename T> bool ReadInto(const Ctx &c, int index, int wantComps, std::vector<T> *out, bool normalise) {
	std::vector<double> tmp;
	int comps = 0;
	if (!ReadAccessor(c, index, &tmp, &comps, normalise)) {
		return false;
	}
	if (comps != wantComps) {
		*c.error = "accessor has the wrong shape";
		return false;
	}
	out->resize(tmp.size());
	for (size_t i = 0; i < tmp.size(); i++) {
		(*out)[i] = static_cast<T>(tmp[i]);
	}
	return true;
}

} // namespace

bool ParseGlb(const std::vector<uint8_t> &b, GltfModel *m, std::string *error) {
	*m = GltfModel();
	auto u32 = [&](size_t o) {
		uint32_t v;
		std::memcpy(&v, &b[o], 4);
		return v;
	};
	if (b.size() < 20 || std::memcmp(b.data(), "glTF", 4) != 0 || u32(4) != 2) {
		*error = "Not a glTF 2.0 binary (.glb) file.";
		return false;
	}
	const size_t total = std::min<size_t>(u32(8), b.size());
	const size_t jsonLen = u32(12);
	if (u32(16) != 0x4E4F534A || 20 + jsonLen > total) {
		*error = "The .glb file is damaged (no JSON chunk).";
		return false;
	}
	json j = json::parse(b.begin() + 20, b.begin() + 20 + static_cast<long>(jsonLen), nullptr, false);
	if (j.is_discarded()) {
		*error = "The .glb file is damaged (bad JSON).";
		return false;
	}
	const uint8_t *bin = nullptr;
	size_t binSize = 0;
	size_t o = 20 + ((jsonLen + 3) & ~size_t(3));
	if (o + 8 <= total && u32(o + 4) == 0x004E4942) {
		binSize = std::min<size_t>(u32(o), total - o - 8);
		bin = b.data() + o + 8;
	}
	std::string err;
	Ctx c{j, bin, binSize, &err};
	try {
		m->generator = j.value("asset", json::object()).value("generator", "");
		// Nodes
		for (const auto &n : j.value("nodes", json::array())) {
			GltfNode node;
			node.name = n.value("name", "");
			if (n.contains("translation")) for (int k = 0; k < 3; k++) node.translation[k] = n["translation"][k].get<float>();
			if (n.contains("rotation")) for (int k = 0; k < 4; k++) node.rotation[k] = n["rotation"][k].get<float>();
			if (n.contains("scale")) for (int k = 0; k < 3; k++) node.scale[k] = n["scale"][k].get<float>();
			if (n.contains("matrix")) {
				node.hasMatrix = true;
				for (int k = 0; k < 16; k++) node.matrix[k] = n["matrix"][k].get<float>();
			}
			node.mesh = n.value("mesh", -1);
			node.skin = n.value("skin", -1);
			for (const auto &ch : n.value("children", json::array())) node.children.push_back(ch.get<int>());
			m->nodes.push_back(node);
		}
		for (size_t i = 0; i < m->nodes.size(); i++) {
			for (int ch : m->nodes[i].children) {
				if (ch < 0 || ch >= static_cast<int>(m->nodes.size()) || m->nodes[ch].parent != -1) {
					*error = "The .glb file's node tree is broken.";
					return false;
				}
				m->nodes[ch].parent = static_cast<int>(i);
			}
		}
		const json scenes = j.value("scenes", json::array());
		const int scene = j.value("scene", 0);
		if (scene >= 0 && scene < static_cast<int>(scenes.size())) {
			for (const auto &r : scenes[scene].value("nodes", json::array())) m->roots.push_back(r.get<int>());
		} else {
			for (size_t i = 0; i < m->nodes.size(); i++) if (m->nodes[i].parent < 0) m->roots.push_back(static_cast<int>(i));
		}
		// Images and materials
		for (const auto &im : j.value("images", json::array())) {
			GltfImage img;
			img.mimeType = im.value("mimeType", "");
			if (im.contains("bufferView") && bin) {
				const json &bv = j["bufferViews"][im["bufferView"].get<int>()];
				const size_t off = bv.value("byteOffset", 0), len = bv.value("byteLength", 0);
				if (off + len <= binSize) img.data.assign(bin + off, bin + off + len);
			}
			m->images.push_back(std::move(img));
		}
		const json textures = j.value("textures", json::array());
		for (const auto &mt : j.value("materials", json::array())) {
			GltfMaterial mat;
			mat.name = mt.value("name", "");
			mat.doubleSided = mt.value("doubleSided", false);
			mat.alphaMode = mt.value("alphaMode", "OPAQUE");
			mat.alphaCutoff = mt.value("alphaCutoff", 0.5f);
			mat.unlit = mt.contains("extensions") && mt["extensions"].contains("KHR_materials_unlit");
			if (mt.contains("pbrMetallicRoughness")) {
				const json &p = mt["pbrMetallicRoughness"];
				if (p.contains("baseColorFactor")) for (int k = 0; k < 4; k++) mat.baseColor[k] = p["baseColorFactor"][k].get<float>();
				if (p.contains("baseColorTexture")) {
					const int t = p["baseColorTexture"].value("index", -1);
					if (t >= 0 && t < static_cast<int>(textures.size())) mat.image = textures[t].value("source", -1);
				}
			}
			m->materials.push_back(mat);
		}
		// Meshes
		for (const auto &me : j.value("meshes", json::array())) {
			GltfMesh mesh;
			mesh.name = me.value("name", "");
			for (const auto &pr : me.value("primitives", json::array())) {
				if (pr.value("mode", 4) != 4) continue; // Triangles only
				GltfPrimitive p;
				const json &at = pr["attributes"];
				if (!at.contains("POSITION") || !ReadInto(c, at["POSITION"].get<int>(), 3, &p.positions, false)) {
					*error = "A mesh has no usable positions (" + err + ").";
					return false;
				}
				const size_t n = p.VertexCount();
				if (at.contains("NORMAL") && !ReadInto(c, at["NORMAL"].get<int>(), 3, &p.normals, false)) return *error = err, false;
				if (at.contains("TEXCOORD_0") && !ReadInto(c, at["TEXCOORD_0"].get<int>(), 2, &p.uvs, true)) return *error = err, false;
				if (at.contains("JOINTS_0") && !ReadInto(c, at["JOINTS_0"].get<int>(), 4, &p.joints, false)) return *error = err, false;
				if (at.contains("WEIGHTS_0") && !ReadInto(c, at["WEIGHTS_0"].get<int>(), 4, &p.weights, true)) return *error = err, false;
				if ((!p.normals.empty() && p.normals.size() != n * 3) || (!p.uvs.empty() && p.uvs.size() != n * 2) ||
					(!p.joints.empty() && p.joints.size() != n * 4) || (!p.weights.empty() && p.weights.size() != n * 4)) {
					*error = "A mesh's attributes don't match in length.";
					return false;
				}
				if (pr.contains("indices")) {
					if (!ReadInto(c, pr["indices"].get<int>(), 1, &p.indices, false)) return *error = err, false;
				} else {
					for (uint32_t i = 0; i < n; i++) p.indices.push_back(i);
				}
				for (uint32_t ix : p.indices) {
					if (ix >= n) {
						*error = "A mesh points at vertices it doesn't have.";
						return false;
					}
				}
				p.material = pr.value("material", -1);
				mesh.primitives.push_back(std::move(p));
			}
			m->meshes.push_back(std::move(mesh));
		}
		// Skins
		for (const auto &sk : j.value("skins", json::array())) {
			GltfSkin skin;
			for (const auto &jn : sk.value("joints", json::array())) skin.joints.push_back(jn.get<int>());
			skin.skeleton = sk.value("skeleton", -1);
			if (sk.contains("inverseBindMatrices")) {
				if (!ReadInto(c, sk["inverseBindMatrices"].get<int>(), 16, &skin.inverseBind, false)) return *error = err, false;
			} else {
				for (size_t i = 0; i < skin.joints.size(); i++) {
					const float id[16] = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
					skin.inverseBind.insert(skin.inverseBind.end(), id, id + 16);
				}
			}
			if (skin.inverseBind.size() != skin.joints.size() * 16) {
				*error = "A skin's matrices don't match its joints.";
				return false;
			}
			m->skins.push_back(std::move(skin));
		}
	} catch (const json::exception &e) {
		*error = std::string("The .glb file has something unexpected in it: ") + e.what();
		return false;
	}
	return true;
}

bool LoadGlb(const std::string &path, GltfModel *model, std::string *error) {
	std::ifstream f(path, std::ios::binary);
	if (!f) {
		*error = "Couldn't open " + path;
		return false;
	}
	std::vector<uint8_t> bytes((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
	return ParseGlb(bytes, model, error);
}

} // namespace maxps2
