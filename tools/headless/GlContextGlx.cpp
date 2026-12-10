// SPDX-License-Identifier: GPL-3.0-or-later
// Headless OpenGL core-profile context for Linux test runs (Xvfb + Mesa). Not part of the Mac app.
#include "HeadlessGl.h"

#include <GL/glx.h>
#include <X11/Xlib.h>

#include <cstdio>

namespace {

typedef GLXContext (*CreateCtxAttribs)(Display *, GLXFBConfig, GLXContext, Bool, const int *);

class GlxContext final : public HeadlessGl {
public:
	bool Init(int w, int h) {
		dpy_ = XOpenDisplay(nullptr);
		if (!dpy_) {
			std::fprintf(stderr, "No X display (run under xvfb-run)\n");
			return false;
		}
		static const int fbAttr[] = {GLX_DRAWABLE_TYPE, GLX_PBUFFER_BIT, GLX_RENDER_TYPE, GLX_RGBA_BIT, GLX_RED_SIZE, 8,
									 GLX_GREEN_SIZE, 8, GLX_BLUE_SIZE, 8, GLX_ALPHA_SIZE, 8, GLX_DEPTH_SIZE, 24,
									 GLX_STENCIL_SIZE, 8, GLX_DOUBLEBUFFER, False, None};
		int n = 0;
		GLXFBConfig *cfg = glXChooseFBConfig(dpy_, DefaultScreen(dpy_), fbAttr, &n);
		if (!cfg || n == 0) {
			return false;
		}
		auto create = reinterpret_cast<CreateCtxAttribs>(glXGetProcAddressARB(
			reinterpret_cast<const GLubyte *>("glXCreateContextAttribsARB")));
		// 4.1 core: the same version macOS offers.
		static const int ctxAttr[] = {GLX_CONTEXT_MAJOR_VERSION_ARB, 4, GLX_CONTEXT_MINOR_VERSION_ARB, 1,
									  GLX_CONTEXT_PROFILE_MASK_ARB, GLX_CONTEXT_CORE_PROFILE_BIT_ARB, None};
		ctx_ = create(dpy_, cfg[0], nullptr, True, ctxAttr);
		const int pbAttr[] = {GLX_PBUFFER_WIDTH, w, GLX_PBUFFER_HEIGHT, h, None};
		pb_ = glXCreatePbuffer(dpy_, cfg[0], pbAttr);
		XFree(cfg);
		w_ = w;
		h_ = h;
		return ctx_ && MakeCurrent();
	}
	bool MakeCurrent() override { return glXMakeContextCurrent(dpy_, pb_, pb_, ctx_); }
	void *GetProcAddress(const char *name) override {
		return reinterpret_cast<void *>(glXGetProcAddressARB(reinterpret_cast<const GLubyte *>(name)));
	}
	void DisplaySize(int *w, int *h) override {
		*w = w_;
		*h = h_;
	}
	void SwapBuffers() override { glFlush(); }
	std::string Renderer() override { return reinterpret_cast<const char *>(glGetString(GL_RENDERER)); }

private:
	Display *dpy_ = nullptr;
	GLXContext ctx_ = nullptr;
	GLXPbuffer pb_ = 0;
	int w_ = 0, h_ = 0;
};

} // namespace

std::unique_ptr<HeadlessGl> CreateHeadlessGl(int w, int h) {
	auto c = std::make_unique<GlxContext>();
	if (!c->Init(w, h)) {
		return nullptr;
	}
	return c;
}
