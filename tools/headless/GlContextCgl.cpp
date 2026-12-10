// SPDX-License-Identifier: GPL-3.0-or-later
// Headless OpenGL core-profile context for macOS test runs (CGL, no window).
#include "HeadlessGl.h"

#define GL_SILENCE_DEPRECATION 1
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <dlfcn.h>

namespace {

class CglContext final : public HeadlessGl {
public:
	bool Init(int w, int h) {
		const CGLPixelFormatAttribute attrs[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core,
												 kCGLPFAColorSize, (CGLPixelFormatAttribute)24, kCGLPFAAlphaSize,
												 (CGLPixelFormatAttribute)8, kCGLPFADepthSize, (CGLPixelFormatAttribute)24,
												 kCGLPFAStencilSize, (CGLPixelFormatAttribute)8, kCGLPFAAllowOfflineRenderers,
												 kCGLPFAAccelerated, (CGLPixelFormatAttribute)0};
		CGLPixelFormatObj pf = nullptr;
		GLint n = 0;
		if (CGLChoosePixelFormat(attrs, &pf, &n) != kCGLNoError || !pf) {
			// No GPU (virtual machines, CI): Apple's software renderer also offers 4.1 core.
			const CGLPixelFormatAttribute sw[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core,
												  kCGLPFAColorSize, (CGLPixelFormatAttribute)24, kCGLPFAAlphaSize,
												  (CGLPixelFormatAttribute)8, kCGLPFADepthSize, (CGLPixelFormatAttribute)24,
												  kCGLPFAStencilSize, (CGLPixelFormatAttribute)8, (CGLPixelFormatAttribute)0};
			if (CGLChoosePixelFormat(sw, &pf, &n) != kCGLNoError || !pf) {
				return false;
			}
		}
		CGLCreateContext(pf, nullptr, &ctx_);
		CGLDestroyPixelFormat(pf);
		if (!ctx_ || !MakeCurrent()) {
			return false;
		}
		// No window: draw into our own framebuffer the size of a display.
		glGenRenderbuffers(1, &rb_);
		glBindRenderbuffer(GL_RENDERBUFFER, rb_);
		glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, w, h);
		glGenFramebuffers(1, &fb_);
		glBindFramebuffer(GL_FRAMEBUFFER, fb_);
		glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, rb_);
		glBindFramebuffer(GL_FRAMEBUFFER, 0);
		w_ = w;
		h_ = h;
		return true;
	}
	bool MakeCurrent() override { return CGLSetCurrentContext(ctx_) == kCGLNoError; }
	void *GetProcAddress(const char *name) override {
		static void *gl = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY);
		return gl ? dlsym(gl, name) : nullptr;
	}
	unsigned DisplayFramebuffer() override { return fb_; }
	void DisplaySize(int *w, int *h) override {
		*w = w_;
		*h = h_;
	}
	void SwapBuffers() override { glFlush(); }
	std::string Renderer() override { return reinterpret_cast<const char *>(glGetString(GL_RENDERER)); }

private:
	CGLContextObj ctx_ = nullptr;
	GLuint fb_ = 0, rb_ = 0;
	int w_ = 0, h_ = 0;
};

} // namespace

std::unique_ptr<HeadlessGl> CreateHeadlessGl(int w, int h) {
	auto c = std::make_unique<CglContext>();
	if (!c->Init(w, h)) {
		return nullptr;
	}
	return c;
}
