// SPDX-License-Identifier: GPL-3.0-or-later
#import "AvatarView.h"
#import "AppLog.h"
#import "AppModel.h"

#import <SceneKit/SceneKit.h>

#include "maxps2/AvatarPose.h"
#include "maxps2/Gltf.h"

#include <chrono>
#include <map>
#include <set>
#include <vector>

NSString *AvatarFilePath(void) {
	NSString *custom = NS([AppModel shared].settings.avatarFile);
	if (custom.length && [[NSFileManager defaultManager] fileExistsAtPath:custom]) {
		return custom;
	}
	return [[NSBundle mainBundle] pathForResource:@"Avatar" ofType:@"glb"];
}

namespace {
SCNMatrix4 MatrixFrom(const float *a) {
	SCNMatrix4 m;
	m.m11 = a[0]; m.m12 = a[1]; m.m13 = a[2]; m.m14 = a[3];
	m.m21 = a[4]; m.m22 = a[5]; m.m23 = a[6]; m.m24 = a[7];
	m.m31 = a[8]; m.m32 = a[9]; m.m33 = a[10]; m.m34 = a[11];
	m.m41 = a[12]; m.m42 = a[13]; m.m43 = a[14]; m.m44 = a[15];
	return m;
}
struct PosedBone {
	SCNNode *node;
	maxps2::Quat rest;
	SCNVector3 restPosition;
};
} // namespace

@interface AvatarView () <SCNSceneRendererDelegate>
@end

@implementation AvatarView {
	SCNView *_scn;
	SCNNode *_turntable;
	std::map<std::string, PosedBone> _bones;
	double _animStart;
	BOOL _dragging;
	NSPoint _dragFrom;
	CGFloat _yaw;
	NSString *_animation;
}

- (instancetype)initWithFrame:(NSRect)frame {
	if ((self = [super initWithFrame:frame])) {
		_scn = [[SCNView alloc] initWithFrame:self.bounds options:nil];
		_scn.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		_scn.backgroundColor = [NSColor clearColor];
		_scn.antialiasingMode = SCNAntialiasingModeMultisampling4X;
		_scn.delegate = self;
		[self addSubview:_scn];
		_animation = @"Idle";
	}
	return self;
}

- (double)now {
	return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

- (void)setAnimation:(NSString *)animation {
	@synchronized(self) {
		_animation = [animation copy] ?: @"Idle";
		_animStart = [self now];
	}
}
- (NSString *)animation {
	@synchronized(self) {
		return _animation;
	}
}

- (void)pause:(BOOL)paused {
	_scn.playing = !paused;
}

- (BOOL)loadAvatar:(NSString **)error {
	NSString *path = AvatarFilePath();
	maxps2::GltfModel m;
	std::string err;
	if (!path || !maxps2::LoadGlb(Std(path), &m, &err)) {
		if (error) {
			*error = path ? NS(err) : @"The avatar file is missing from the app.";
		}
		return NO;
	}
	SCNScene *scene = [SCNScene scene];
	_turntable = [SCNNode node];
	[scene.rootNode addChildNode:_turntable];
	// Nodes, with their resting transforms.
	std::vector<SCNNode *> nodes(m.nodes.size());
	for (size_t i = 0; i < m.nodes.size(); i++) {
		const auto &n = m.nodes[i];
		SCNNode *s = [SCNNode node];
		s.name = NS(n.name);
		if (n.hasMatrix) {
			s.transform = MatrixFrom(n.matrix);
		} else {
			s.position = SCNVector3Make(n.translation[0], n.translation[1], n.translation[2]);
			s.orientation = SCNVector4Make(n.rotation[0], n.rotation[1], n.rotation[2], n.rotation[3]);
			s.scale = SCNVector3Make(n.scale[0], n.scale[1], n.scale[2]);
		}
		nodes[i] = s;
	}
	for (size_t i = 0; i < m.nodes.size(); i++) {
		for (int c : m.nodes[i].children) {
			[nodes[i] addChildNode:nodes[c]];
		}
	}
	for (int r : m.roots) {
		[_turntable addChildNode:nodes[r]];
	}
	// Textures (decoded once, shared by materials).
	std::vector<NSImage *> images;
	for (const auto &im : m.images) {
		NSData *d = [NSData dataWithBytes:im.data.data() length:im.data.size()];
		images.push_back(im.data.empty() ? nil : [[NSImage alloc] initWithData:d]);
	}
	auto material = [&](int index) {
		SCNMaterial *mat = [SCNMaterial material];
		if (index < 0 || index >= static_cast<int>(m.materials.size())) {
			mat.diffuse.contents = [NSColor grayColor];
			return mat;
		}
		const auto &g = m.materials[index];
		mat.name = NS(g.name);
		NSImage *tex = g.image >= 0 && g.image < static_cast<int>(images.size()) ? images[g.image] : nil;
		mat.diffuse.contents = tex ?: [NSColor colorWithRed:g.baseColor[0] green:g.baseColor[1] blue:g.baseColor[2] alpha:g.baseColor[3]];
		mat.diffuse.wrapS = SCNWrapModeRepeat;
		mat.diffuse.wrapT = SCNWrapModeRepeat;
		mat.diffuse.mipFilter = SCNFilterModeLinear;
		// 360sona avatars are "unlit": their textures already have the lighting painted in.
		mat.lightingModelName = g.unlit ? SCNLightingModelConstant : SCNLightingModelLambert;
		mat.doubleSided = g.doubleSided;
		if (g.alphaMode != "OPAQUE") {
			mat.transparencyMode = SCNTransparencyModeAOne;
			mat.blendMode = SCNBlendModeAlpha;
		}
		return mat;
	};
	// Meshes: one SceneKit geometry per mesh, one element per primitive.
	for (size_t i = 0; i < m.nodes.size(); i++) {
		const auto &n = m.nodes[i];
		if (n.mesh < 0 || n.mesh >= static_cast<int>(m.meshes.size())) {
			continue;
		}
		const auto &mesh = m.meshes[n.mesh];
		// Merge the primitives' vertices so the mesh has one set of sources.
		std::vector<float> pos, nrm, uv, wts;
		std::vector<uint16_t> jts;
		NSMutableArray<SCNGeometryElement *> *elements = [NSMutableArray array];
		NSMutableArray<SCNMaterial *> *materials = [NSMutableArray array];
		bool skinned = n.skin >= 0;
		for (const auto &p : mesh.primitives) {
			const uint32_t base = static_cast<uint32_t>(pos.size() / 3);
			const size_t nv = p.VertexCount();
			pos.insert(pos.end(), p.positions.begin(), p.positions.end());
			if (p.normals.size() == nv * 3) nrm.insert(nrm.end(), p.normals.begin(), p.normals.end());
			else nrm.insert(nrm.end(), nv * 3, 0.0f);
			if (p.uvs.size() == nv * 2) uv.insert(uv.end(), p.uvs.begin(), p.uvs.end());
			else uv.insert(uv.end(), nv * 2, 0.0f);
			if (skinned && p.joints.size() == nv * 4 && p.weights.size() == nv * 4) {
				jts.insert(jts.end(), p.joints.begin(), p.joints.end());
				wts.insert(wts.end(), p.weights.begin(), p.weights.end());
			} else {
				skinned = false;
			}
			std::vector<uint32_t> idx(p.indices.size());
			for (size_t k = 0; k < idx.size(); k++) {
				idx[k] = p.indices[k] + base;
			}
			NSData *d = [NSData dataWithBytes:idx.data() length:idx.size() * 4];
			[elements addObject:[SCNGeometryElement geometryElementWithData:d
															  primitiveType:SCNGeometryPrimitiveTypeTriangles
															 primitiveCount:static_cast<NSInteger>(idx.size() / 3)
															  bytesPerIndex:4]];
			[materials addObject:material(p.material)];
		}
		const NSInteger vc = static_cast<NSInteger>(pos.size() / 3);
		if (vc == 0) {
			continue;
		}
		auto floatSource = [&](const std::vector<float> &v, NSString *semantic, int comps) {
			return [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:v.data() length:v.size() * 4]
													semantic:semantic
												 vectorCount:vc
											 floatComponents:YES
										 componentsPerVector:comps
										   bytesPerComponent:4
												  dataOffset:0
												  dataStride:comps * 4];
		};
		SCNGeometry *geo = [SCNGeometry geometryWithSources:@[
			floatSource(pos, SCNGeometrySourceSemanticVertex, 3), floatSource(nrm, SCNGeometrySourceSemanticNormal, 3),
			floatSource(uv, SCNGeometrySourceSemanticTexcoord, 2)
		]
												   elements:elements];
		geo.materials = materials;
		SCNNode *holder = nodes[i];
		holder.geometry = geo;
		if (skinned && n.skin < static_cast<int>(m.skins.size())) {
			const auto &skin = m.skins[n.skin];
			NSMutableArray<SCNNode *> *bones = [NSMutableArray array];
			NSMutableArray<NSValue *> *binds = [NSMutableArray array];
			bool ok = true;
			for (size_t k = 0; k < skin.joints.size(); k++) {
				const int jn = skin.joints[k];
				if (jn < 0 || jn >= static_cast<int>(nodes.size())) {
					ok = false;
					break;
				}
				[bones addObject:nodes[jn]];
				[binds addObject:[NSValue valueWithSCNMatrix4:MatrixFrom(&skin.inverseBind[k * 16])]];
			}
			if (ok) {
				SCNGeometrySource *w = floatSource(wts, SCNGeometrySourceSemanticBoneWeights, 4);
				SCNGeometrySource *j =
					[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:jts.data() length:jts.size() * 2]
													 semantic:SCNGeometrySourceSemanticBoneIndices
												  vectorCount:vc
											  floatComponents:NO
										  componentsPerVector:4
											bytesPerComponent:2
												   dataOffset:0
												   dataStride:8];
				SCNSkinner *sk = [SCNSkinner skinnerWithBaseGeometry:geo bones:bones boneInverseBindTransforms:binds boneWeights:w boneIndices:j];
				const int root = skin.skeleton >= 0 ? skin.skeleton : (m.nodes[skin.joints[0]].parent >= 0 ? m.nodes[skin.joints[0]].parent : skin.joints[0]);
				sk.skeleton = nodes[root];
				holder.skinner = sk;
			}
		}
	}
	// Bones any animation moves (each frame they are set from their rest pose, so switching animations
	// never leaves a bone where the last one put it).
	std::set<std::string> moved;
	for (const auto &a : maxps2::AvatarAnimations()) {
		for (const auto &kv : maxps2::AvatarPoseAt(a, 1.0)) {
			moved.insert(kv.first);
		}
	}
	_bones.clear();
	for (size_t i = 0; i < m.nodes.size(); i++) {
		if (!moved.count(m.nodes[i].name) || _bones.count(m.nodes[i].name)) {
			continue;
		}
		SCNNode *s = nodes[i];
		const SCNVector4 q = s.orientation;
		_bones[m.nodes[i].name] = PosedBone{s, maxps2::Quat{q.x, q.y, q.z, q.w}, s.position};
	}
	// Camera framing the whole body, a little from above, like a dashboard avatar.
	SCNVector3 mn, mx;
	[_turntable getBoundingBoxMin:&mn max:&mx];
	CGFloat height = mx.y - mn.y;
	if (height <= 0.1 || height > 10) {
		height = 1.8;
		mn.y = 0;
	}
	SCNNode *cam = [SCNNode node];
	cam.camera = [SCNCamera camera];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	cam.camera.yFov = 28; // fieldOfView needs 10.13
#pragma clang diagnostic pop
	cam.camera.zNear = 0.05;
	cam.camera.zFar = 50;
	const CGFloat midY = mn.y + height * 0.52;
	const CGFloat dist = height * 2.35;
	cam.position = SCNVector3Make(0, midY + height * 0.08, dist);
	cam.eulerAngles = SCNVector3Make(-atan2(height * 0.08, dist), 0, 0);
	[scene.rootNode addChildNode:cam];
	_scn.pointOfView = cam;
	_scn.scene = scene;
	_scn.playing = YES;
	_scn.loops = YES;
	self.animation = NS([AppModel shared].settings.avatarAnimation);
	AppLog(@"Avatar loaded: %@ (%zu meshes, %zu bones)", path.lastPathComponent, m.meshes.size(),
		   m.skins.empty() ? size_t(0) : m.skins[0].joints.size());
	return YES;
}

// Runs before each frame (SceneKit's render thread): poses the bones for the current animation.
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
	NSString *name;
	double start;
	@synchronized(self) {
		name = _animation;
		start = _animStart;
	}
	const auto pose = maxps2::AvatarPoseAt(Std(name), [self now] - start);
	for (auto &kv : _bones) {
		PosedBone &b = kv.second;
		auto it = pose.find(kv.first);
		maxps2::Quat q = b.rest;
		SCNVector3 p = b.restPosition;
		if (it != pose.end()) {
			q = maxps2::ApplyParentSpaceTurn(b.rest, it->second.turn);
			p.y += it->second.lift;
		}
		b.node.orientation = SCNVector4Make(q.x, q.y, q.z, q.w);
		b.node.position = p;
	}
	_turntable.eulerAngles = SCNVector3Make(0, _yaw, 0);
}

- (void)mouseDown:(NSEvent *)e {
	_dragFrom = e.locationInWindow;
}
- (void)mouseDragged:(NSEvent *)e {
	const NSPoint p = e.locationInWindow;
	_yaw += (p.x - _dragFrom.x) * 0.012;
	_dragFrom = p;
}
- (NSView *)hitTest:(NSPoint)point {
	// The SceneKit view would swallow drags; take them here instead.
	return NSPointInRect([self convertPoint:point fromView:self.superview], self.bounds) ? self : nil;
}
@end
