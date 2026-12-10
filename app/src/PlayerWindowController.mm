// SPDX-License-Identifier: GPL-3.0-or-later
#import "PlayerWindowController.h"
#import "AppLog.h"
#import "AppModel.h"
#import "GamepadManager.h"
#import "MacAudio.h"
#import "Sounds.h"
#import "UiKit.h"

#include "maxps2/Storage.h"
#include "maxps2/LibretroHost.h"
#include "maxps2/Presets.h"
#include "maxps2/Util.h"

#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <pthread.h>
#include <chrono>
#include <dlfcn.h>
#include <functional>
#include <mutex>
#include <set>
#include <thread>
#include <vector>

using Clock = std::chrono::steady_clock;

namespace {

// Two contexts that share textures. The emulator renders into "context", which is never attached to a window,
// exactly like the test player (that path is proven on CI). The finished picture goes into a texture that
// "viewContext", attached to the game view, copies to the screen. AppKit only ever touches viewContext.
class MacGlContext final : public maxps2::GlContext {
public:
	NSOpenGLContext *context = nil;     // Emulation: offscreen, current on the emulation thread
	NSOpenGLContext *viewContext = nil; // Window: shares textures with "context"
	std::atomic<int> pixelW{960}, pixelH{720};
	bool MakeCurrent() override {
		[context makeCurrentContext];
		return true;
	}
	// Look only in OpenGL.framework: RTLD_DEFAULT can find a same-named symbol in another loaded image.
	void *GetProcAddress(const char *name) override {
		static void *gl = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY);
		return gl ? dlsym(gl, name) : nullptr;
	}
	void DisplaySize(int *w, int *h) override {
		*w = std::max(1, pixelW.load());
		*h = std::max(1, pixelH.load());
	}
	// Called by the host on the emulation thread with "context" current.
	unsigned DisplayFramebuffer() override {
		int w = 0, h = 0;
		DisplaySize(&w, &h);
		if (!fb_ || w != texW_ || h != texH_) {
			if (!tex_) {
				glGenTextures(1, &tex_);
			}
			glBindTexture(GL_TEXTURE_2D, tex_);
			glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
			glBindTexture(GL_TEXTURE_2D, 0);
			if (!fb_) {
				glGenFramebuffers(1, &fb_);
			}
			GLint prev = 0;
			glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &prev);
			glBindFramebuffer(GL_DRAW_FRAMEBUFFER, fb_);
			glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex_, 0);
			glBindFramebuffer(GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(prev));
			texW_ = w;
			texH_ = h;
			texGeneration_++;
		}
		return fb_;
	}
	// The picture is in the shared texture: copy it to the window with the view's context.
	void SwapBuffers() override {
		if (!tex_ || !viewContext) {
			return;
		}
		glFlush(); // Finish the texture before another context reads it.
		CGLContextObj vc = viewContext.CGLContextObj;
		CGLLockContext(vc);
		[viewContext makeCurrentContext];
		if (!viewFb_) {
			glGenFramebuffers(1, &viewFb_);
		}
		glBindFramebuffer(GL_READ_FRAMEBUFFER, viewFb_);
		if (viewGeneration_ != texGeneration_) {
			glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex_, 0);
			viewGeneration_ = texGeneration_;
		}
		glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
		glDisable(GL_SCISSOR_TEST);
		glViewport(0, 0, texW_, texH_);
		glBlitFramebuffer(0, 0, texW_, texH_, 0, 0, texW_, texH_, GL_COLOR_BUFFER_BIT, GL_NEAREST);
		glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
		CGLFlushDrawable(vc);
		CGLUnlockContext(vc);
		[context makeCurrentContext];
	}
	void SetVsync(bool on) {
		GLint v = on ? 1 : 0;
		CGLContextObj vc = viewContext.CGLContextObj;
		CGLLockContext(vc);
		CGLSetParameter(vc, kCGLCPSwapInterval, &v);
		CGLUnlockContext(vc);
	}
	// Emulation thread, "context" current, at the end of a session.
	void Release() {
		if (viewFb_ && viewContext) {
			CGLContextObj vc = viewContext.CGLContextObj;
			CGLLockContext(vc);
			[viewContext makeCurrentContext];
			glDeleteFramebuffers(1, &viewFb_);
			CGLUnlockContext(vc);
			[context makeCurrentContext];
		}
		if (fb_) {
			glDeleteFramebuffers(1, &fb_);
		}
		if (tex_) {
			glDeleteTextures(1, &tex_);
		}
		fb_ = tex_ = viewFb_ = 0;
		texW_ = texH_ = 0;
		[NSOpenGLContext clearCurrentContext];
	}

private:
	GLuint fb_ = 0, tex_ = 0, viewFb_ = 0;
	int texW_ = 0, texH_ = 0;
	unsigned texGeneration_ = 0, viewGeneration_ = ~0u;
};

// Everything the emulation thread touches. Lives as long as the window.
struct Session {
	maxps2::LibretroHost host;
	std::unique_ptr<MacAudio> audio;
	MacGlContext gl;
	std::thread thread;
	std::atomic<bool> running{false}, loaded{false}, paused{false}, fastForward{false};
	std::mutex cmdMutex;
	std::vector<std::function<void()>> commands;
	std::mutex keyMutex;
	std::set<int> keysDown;
	maxps2::KeyboardMap keyboard;
	std::atomic<double> fps{0}, frameMs{0};
	std::atomic<uint64_t> activeMs{0};
	float fastForwardSpeed = 2.0f;

	void Post(std::function<void()> fn) {
		std::lock_guard<std::mutex> l(cmdMutex);
		commands.push_back(std::move(fn));
	}
	void RunCommands() {
		std::vector<std::function<void()>> todo;
		{
			std::lock_guard<std::mutex> l(cmdMutex);
			todo.swap(commands);
		}
		for (auto &f : todo) {
			f();
		}
	}
	maxps2::PadState Pad() {
		maxps2::PadState p = [[GamepadManager shared] padState];
		std::lock_guard<std::mutex> l(keyMutex);
		for (int k : keysDown) {
			auto it = keyboard.keys.find(k);
			if (it != keyboard.keys.end()) {
				p.buttons[static_cast<int>(it->second)] = true;
			}
		}
		auto key = [&](int code) { return keysDown.count(code) > 0; };
		if (key(keyboard.stickLeft)) p.leftX = -32767;
		if (key(keyboard.stickRight)) p.leftX = 32767;
		if (key(keyboard.stickUp)) p.leftY = -32767;
		if (key(keyboard.stickDown)) p.leftY = 32767;
		return p;
	}
};

PlayerWindowController *g_current;

} // namespace

// ---------------------------------------------------------------------------------------------------------------
// A plain view with an OpenGL context attached by hand. Unlike NSOpenGLView, AppKit never makes this context
// current on the main thread, so the emulation thread is the only one issuing OpenGL commands.
@interface GameView : NSView
@property(nonatomic, assign) Session *session;
@property(nonatomic, weak) PlayerWindowController *owner;
@property(nonatomic, strong) NSOpenGLContext *glContext;
@end

@implementation GameView
- (BOOL)acceptsFirstResponder {
	return YES;
}
- (BOOL)isOpaque {
	return YES;
}
- (void)updatePixelSize {
	if (!self.session) {
		return;
	}
	const NSRect px = [self convertRectToBacking:self.bounds];
	self.session->gl.pixelW = static_cast<int>(px.size.width);
	self.session->gl.pixelH = static_cast<int>(px.size.height);
}
// Attaches the context to this view and tells it about size changes. Main thread only, under the context lock.
- (void)syncContext {
	if (!self.glContext || !self.window) {
		return;
	}
	CGLContextObj cgl = self.glContext.CGLContextObj;
	CGLLockContext(cgl);
	if (self.glContext.view != self) {
		self.glContext.view = self;
	}
	[self.glContext update];
	[self updatePixelSize];
	CGLUnlockContext(cgl);
	if (self.session && self.session->paused) {
		Session *s = self.session;
		s->Post([s]() { s->host.Redraw(); });
	}
}
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	[self syncContext];
}
- (void)setFrameSize:(NSSize)newSize {
	[super setFrameSize:newSize];
	[self syncContext];
}
- (void)viewDidChangeBackingProperties {
	[super viewDidChangeBackingProperties];
	[self syncContext];
}
- (void)drawRect:(NSRect)dirtyRect {
	// The emulation thread draws; AppKit only needs a black background before the first frame.
	[[NSColor blackColor] setFill];
	NSRectFill(dirtyRect);
}
- (void)setKey:(NSEvent *)e down:(BOOL)down {
	if (!self.session) {
		return;
	}
	std::lock_guard<std::mutex> l(self.session->keyMutex);
	if (down) {
		self.session->keysDown.insert(e.keyCode);
	} else {
		self.session->keysDown.erase(e.keyCode);
	}
}
- (void)keyDown:(NSEvent *)e {
	if (e.modifierFlags & NSEventModifierFlagCommand) {
		[super keyDown:e];
		return;
	}
	if (e.keyCode == 53) { // Escape: pause menu
		if (!e.isARepeat) {
			[self.owner togglePause:nil];
		}
		return;
	}
	if (!e.isARepeat) {
		[self setKey:e down:YES];
	}
}
- (void)keyUp:(NSEvent *)e {
	[self setKey:e down:NO];
}
- (void)flagsChanged:(NSEvent *)e {
	// Shift keys can be mapped too.
	const BOOL down = (e.keyCode == 56 && (e.modifierFlags & NSEventModifierFlagShift)) ||
					  (e.keyCode == 60 && (e.modifierFlags & NSEventModifierFlagShift));
	[self setKey:e down:down];
}
@end

// ---------------------------------------------------------------------------------------------------------------
@implementation PlayerWindowController {
	std::unique_ptr<Session> _s;
	std::string _gameId;
	maxps2::GameSystem _system;
	NSString *_title;
	GameView *_view;
	NSWindow *_pauseWindow;
	NSWindow *_overlayWindow;
	NSTextField *_overlayText;
	NSTimer *_overlayTimer;
	NSPopUpButton *_slotPopup;
	NSTextField *_pauseStatus;
	int64_t _startedAt;
	BOOL _autoPaused;
	BOOL _closing;
	id _activeObserver, _inactiveObserver;
}

+ (PlayerWindowController *)current {
	return g_current;
}

+ (instancetype)playGame:(NSString *)gameId error:(NSString **)error {
	if (g_current) {
		if (error) {
			*error = @"A game is already running. Quit it first (Game menu > Quit Game).";
		}
		[g_current.window makeKeyAndOrderFront:nil];
		return nil;
	}
	AppModel *m = [AppModel shared];
	maxps2::LibraryEntry *e = m.library.Find(Std(gameId));
	if (!e) {
		if (error) {
			*error = @"That game is no longer in the library.";
		}
		return nil;
	}
	if (!maxps2::FileExists(e->info.path)) {
		if (error) {
			*error = [NSString stringWithFormat:@"Maxps2 can't find the game file at %@. If it's on a USB drive, "
												@"plug the drive in and try again.",
												NS(e->info.path)];
		}
		return nil;
	}
	NSString *core = [m corePathFor:e->info.system];
	if (!core) {
		if (error) {
			*error = [NSString stringWithFormat:@"The %@ emulator is missing from Maxps2.app. Download Maxps2 again.",
												[m coreNameFor:e->info.system]];
		}
		return nil;
	}
	PlayerWindowController *c = [[PlayerWindowController alloc] initWithEntry:*e core:core];
	g_current = c;
	AppLogGameStarted(NS(e->info.title));
	[c showWindow:nil];
	[c startEmulation:core];
	return c;
}

- (instancetype)initWithEntry:(const maxps2::LibraryEntry &)e core:(NSString *)core {
	_gameId = e.id;
	_system = e.info.system;
	_title = NS(e.DisplayTitle());
	const bool psp = _system == maxps2::GameSystem::PSP;
	const NSSize content = psp ? NSMakeSize(960, 544) : NSMakeSize(960, 720);
	NSWindow *w = [[NSWindow alloc]
		initWithContentRect:NSMakeRect(0, 0, content.width, content.height)
				  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
							NSWindowStyleMaskResizable
					backing:NSBackingStoreBuffered
					  defer:NO];
	w.title = _title;
	w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
	w.contentMinSize = NSMakeSize(480, 272);
	w.backgroundColor = [NSColor blackColor];
	[w center];
	if ((self = [super initWithWindow:w])) {
		w.delegate = self;
		_s = std::make_unique<Session>();
		AppModel *m = [AppModel shared];
		_s->keyboard = m.settings.keyboard;
		const std::string preset = [m effectivePresetFor:e];
		const maxps2::PlayerSettings ps = maxps2::PlayerSettingsFor(preset);
		_s->audio = std::make_unique<MacAudio>(ps.audioLatencyMs);
		_s->audio->SetVolume(static_cast<float>(m.settings.volume));
		_s->fastForwardSpeed = ps.fastForwardSpeed;
		_s->host.SetKeepAspect(m.settings.keepAspect && ps.keepAspect);
		std::map<std::string, std::string> overrides;
		auto ov = m.settings.gameOptionOverrides.find(e.id);
		if (ov != m.settings.gameOptionOverrides.end()) {
			overrides = ov->second;
		}
		_s->host.SetOptionValues(maxps2::CoreOptionsFor(_system, preset, overrides));
		AppLog(@"Starting %@ (%s, %s) with preset %s", _title, maxps2::SystemName(_system), e.info.serial.c_str(),
			   preset.c_str());

		// 4.1 core, the same profile the test player uses. Both contexts come from one pixel format so they can
		// share textures.
		NSOpenGLPixelFormatAttribute attrs[] = {NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion4_1Core,
												NSOpenGLPFADoubleBuffer, NSOpenGLPFAColorSize, 24, NSOpenGLPFAAlphaSize, 8,
												NSOpenGLPFADepthSize, 24, NSOpenGLPFAStencilSize, 8,
												NSOpenGLPFAAccelerated, 0};
		NSOpenGLPixelFormat *pf = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
		if (!pf) {
			attrs[11] = 0; // Drop "accelerated": a software renderer is better than nothing
			pf = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
		}
		NSOpenGLContext *emuContext = [[NSOpenGLContext alloc] initWithFormat:pf shareContext:nil];
		_view = [[GameView alloc] initWithFrame:NSMakeRect(0, 0, content.width, content.height)];
		_view.wantsBestResolutionOpenGLSurface = YES;
		_view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		_view.session = _s.get();
		_view.owner = self;
		_view.glContext = [[NSOpenGLContext alloc] initWithFormat:pf shareContext:emuContext];
		_s->gl.context = emuContext;
		_s->gl.viewContext = _view.glContext;
		w.contentView = _view;
		[_view syncContext];
		[w makeFirstResponder:_view];
		[self buildOverlay];
		if (m.settings.performanceOverlay) {
			[self togglePerformanceOverlay:nil];
		}
		__weak PlayerWindowController *weakSelf = self;
		[GamepadManager shared].guideHandler = ^{
			[weakSelf togglePause:nil];
		};
		_inactiveObserver = [[NSNotificationCenter defaultCenter]
			addObserverForName:NSApplicationDidResignActiveNotification
						object:nil
						 queue:nil
					usingBlock:^(NSNotification *n) {
						[weakSelf appBecameInactive];
					}];
		_activeObserver = [[NSNotificationCenter defaultCenter]
			addObserverForName:NSApplicationDidBecomeActiveNotification
						object:nil
						 queue:nil
					usingBlock:^(NSNotification *n) {
						[weakSelf appBecameActive];
					}];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:_activeObserver];
	[[NSNotificationCenter defaultCenter] removeObserver:_inactiveObserver];
}

- (void)startEmulation:(NSString *)core {
	[_view syncContext]; // The window is on screen now, so the context can get its drawable.
	AppModel *m = [AppModel shared];
	[m prepareCoreSystemFolder];
	const maxps2::LibraryEntry *e = m.library.Find(_gameId);
	const std::string gamePath = e->info.path;
	const std::string corePath = Std(core);
	const std::string systemDir = m.data.CoreSystemDir();
	const std::string saveDir = m.data.SavedDataDir() + (_system == maxps2::GameSystem::PS2 ? "/PS2" : "/PSP");
	maxps2::MakeDirs(saveDir);
	Session *s = _s.get();
	s->running = true;
	_startedAt = static_cast<int64_t>(time(nullptr));
	if ([AppModel shared].settings.fullscreenOnStart) {
		[self.window toggleFullScreen:nil];
	}
	__weak PlayerWindowController *weakSelf = self;
	s->thread = std::thread([s, corePath, gamePath, systemDir, saveDir, weakSelf]() {
		pthread_setname_np("Maxps2 emulation");
		static const bool traceAll = getenv("MAXPS2_GL_TRACE") != nullptr;
		s->host.SetLogger([](int level, const std::string &msg) {
			if (level >= 1 || traceAll) {
				AppLog(@"[core] %@", NS(msg));
			}
		});
		std::string err;
		CGLContextObj cgl = s->gl.context.CGLContextObj;
		CGLLockContext(cgl);
		[s->gl.context makeCurrentContext];
		bool ok = s->host.LoadCore(corePath, systemDir, saveDir, &err) &&
				  s->host.LoadGame(gamePath, &s->gl, s->audio.get(), &err);
		CGLUnlockContext(cgl);
		if (!ok) {
			AppLog(@"Couldn't start the game: %@", NS(err));
			NSString *msg = NS(err);
			dispatch_async(dispatch_get_main_queue(), ^{
				[weakSelf failedToStart:msg];
			});
			s->running = false;
			return;
		}
		for (const auto &r : s->host.RejectedOptions()) {
			AppLog(@"Option skipped: %@", NS(r));
		}
		s->loaded = true;
		AppLog(@"Running %@ %@, %.2f fps, sound %.0f Hz, %s", NS(s->host.CoreName()), NS(s->host.CoreVersion()),
			   s->host.Stats().coreFps, s->host.SampleRate(), s->host.UsesHardwareRendering() ? "OpenGL" : "software");

		const double fps = s->host.Stats().coreFps > 1 ? s->host.Stats().coreFps : 60.0;
		const bool vsync = fabs(fps - 60.0) < 1.5;
		bool vsyncOn = false;
		auto setVsync = [&](bool on) {
			if (on != vsyncOn) {
				s->gl.SetVsync(on);
				vsyncOn = on;
			}
		};
		auto next = Clock::now();
		auto fpsStart = Clock::now();
		uint64_t fpsFrames = 0;
		while (s->running) {
			CGLLockContext(cgl);
			s->RunCommands();
			CGLUnlockContext(cgl);
			if (s->paused) {
				std::this_thread::sleep_for(std::chrono::milliseconds(16));
				next = Clock::now();
				continue;
			}
			const bool ff = s->fastForward;
			s->host.SetFastForward(ff);
			s->audio->SetMuted(ff);
			setVsync(vsync && !ff);
			s->host.SetPad(0, s->Pad());
			const auto t0 = Clock::now();
			CGLLockContext(cgl);
			s->host.RunFrame();
			CGLUnlockContext(cgl);
			const auto t1 = Clock::now();
			s->frameMs = std::chrono::duration<double, std::milli>(t1 - t0).count();
			fpsFrames++;
			const double since = std::chrono::duration<double>(t1 - fpsStart).count();
			if (since >= 0.5) {
				s->fps = fpsFrames / since;
				s->activeMs += static_cast<uint64_t>(since * 1000);
				fpsFrames = 0;
				fpsStart = t1;
			}
			// Pace to the game's own speed. With vsync on, the swap already waits for the display; the timer
			// is still kept as a limit for when macOS doesn't wait (hidden or minimised window).
			const double period = 1.0 / (fps * (ff ? s->fastForwardSpeed : 1.0));
			next += std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(period));
			const auto now = Clock::now();
			if (next > now) {
				std::this_thread::sleep_until(next);
			} else if (now - next > std::chrono::milliseconds(100)) {
				next = now; // Fell far behind (slow Mac or a hitch): don't try to catch up
			}
		}
		CGLLockContext(cgl);
		s->RunCommands();
		s->host.UnloadGame();
		s->host.UnloadCore();
		s->gl.Release();
		CGLUnlockContext(cgl);
		s->loaded = false;
	});
}

- (void)failedToStart:(NSString *)message {
	NSAlert *a = [[NSAlert alloc] init];
	a.alertStyle = NSAlertStyleWarning;
	a.messageText = [NSString stringWithFormat:@"%@ didn't start", _title];
	a.informativeText = [message stringByAppendingString:@"\n\nDetails are in Maxps2's log (Help > Show Log)."];
	[a runModal];
	[self.window close];
}

// --- Pause menu ------------------------------------------------------------------------------------------------

- (NSWindow *)buildPauseWindow {
	const NSRect frame = NSMakeRect(0, 0, 340, 420);
	NSPanel *p = [[NSPanel alloc] initWithContentRect:frame
											styleMask:NSWindowStyleMaskBorderless
											  backing:NSBackingStoreBuffered
												defer:NO];
	p.opaque = NO;
	p.backgroundColor = [NSColor clearColor];
	p.hasShadow = YES;
	NSVisualEffectView *fx = [[NSVisualEffectView alloc] initWithFrame:frame];
	fx.material = NSVisualEffectMaterialDark;
	fx.blendingMode = NSVisualEffectBlendingModeBehindWindow;
	fx.state = NSVisualEffectStateActive;
	fx.wantsLayer = YES;
	fx.layer.cornerRadius = 14;
	fx.layer.masksToBounds = YES;
	p.contentView = fx;

	FlippedView *v = [[FlippedView alloc] initWithFrame:frame];
	[fx addSubview:v];
	NSTextField *t = MakeLabel(@"Paused", 24, NSFontWeightBold, [NSColor whiteColor]);
	t.frame = NSMakeRect(24, 20, 292, 30);
	[v addSubview:t];
	NSTextField *name = MakeLabel(_title, 13, NSFontWeightRegular, [NSColor colorWithWhite:1 alpha:0.7]);
	name.frame = NSMakeRect(24, 52, 292, 18);
	[v addSubview:name];

	CGFloat y = 86;
	auto add = [&](NSString *title, SEL action) {
		NSButton *b = MakeButton(title, self, action);
		b.frame = NSMakeRect(24, y, 292, 32);
		[v addSubview:b];
		y += 38;
		return b;
	};
	NSButton *resume = add(@"Resume", @selector(togglePause:));
	resume.keyEquivalent = @"\r";
	_slotPopup = MakePopup(@[ @"Slot 1", @"Slot 2", @"Slot 3", @"Slot 4", @"Slot 5" ], nil, nil);
	_slotPopup.frame = NSMakeRect(24, y, 292, 28);
	[v addSubview:_slotPopup];
	y += 36;
	add(@"Save State", @selector(pauseSaveState:));
	add(@"Load State", @selector(pauseLoadState:));
	add(@"Take Screenshot", @selector(takeScreenshot:));
	add(@"Restart Game", @selector(resetGame:));
	add(@"Full Screen", @selector(pauseFullScreen:));
	add(@"Quit Game", @selector(quitGame:));
	_pauseStatus = MakeLabel(@"", 12, NSFontWeightRegular, [NSColor colorWithWhite:1 alpha:0.75]);
	_pauseStatus.frame = NSMakeRect(24, y + 2, 292, 18);
	[v addSubview:_pauseStatus];
	return p;
}

- (void)showPauseMenu:(BOOL)show {
	if (show) {
		if (!_pauseWindow) {
			_pauseWindow = [self buildPauseWindow];
		}
		_pauseStatus.stringValue = @"";
		const NSRect wf = self.window.frame;
		const NSRect pf = _pauseWindow.frame;
		[_pauseWindow setFrameOrigin:NSMakePoint(NSMidX(wf) - pf.size.width / 2, NSMidY(wf) - pf.size.height / 2)];
		[self.window addChildWindow:_pauseWindow ordered:NSWindowAbove];
		[_pauseWindow makeKeyAndOrderFront:nil];
	} else if (_pauseWindow) {
		[self.window removeChildWindow:_pauseWindow];
		[_pauseWindow orderOut:nil];
		[self.window makeKeyAndOrderFront:nil];
		[self.window makeFirstResponder:_view];
	}
}

- (IBAction)togglePause:(id)sender {
	if (!_s || !_s->loaded) {
		return;
	}
	const bool p = !_s->paused;
	_s->paused = p;
	_autoPaused = NO;
	{
		std::lock_guard<std::mutex> l(_s->keyMutex);
		_s->keysDown.clear();
	}
	PlayUiSound(p ? @"back" : @"select");
	[self showPauseMenu:p];
}

- (void)appBecameInactive {
	if (_s && _s->loaded && !_s->paused && [AppModel shared].settings.pauseWhenInBackground) {
		_s->paused = true;
		_autoPaused = YES;
	}
}

- (void)appBecameActive {
	if (_s && _autoPaused) {
		_s->paused = false;
		_autoPaused = NO;
	}
}

- (void)setStatus:(NSString *)text {
	_pauseStatus.stringValue = text;
	AppLog(@"%@", text);
}

- (void)pauseSaveState:(id)sender {
	[self saveStateSlot:(int)_slotPopup.indexOfSelectedItem];
}
- (void)pauseLoadState:(id)sender {
	[self loadStateSlot:(int)_slotPopup.indexOfSelectedItem];
}
- (IBAction)saveStateMenu:(id)sender {
	[self saveStateSlot:(int)[sender tag]];
}
- (IBAction)loadStateMenu:(id)sender {
	[self loadStateSlot:(int)[sender tag]];
}

static void WritePng(const std::vector<uint8_t> &rgba, int w, int h, NSString *path) {
	NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
																	pixelsWide:w
																	pixelsHigh:h
																 bitsPerSample:8
															   samplesPerPixel:4
																	  hasAlpha:YES
																	  isPlanar:NO
																colorSpaceName:NSDeviceRGBColorSpace
																   bytesPerRow:w * 4
																  bitsPerPixel:32];
	memcpy(rep.bitmapData, rgba.data(), rgba.size());
	NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
	[[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent
							  withIntermediateDirectories:YES
											   attributes:nil
													error:nil];
	[png writeToFile:path atomically:YES];
}

// Gets the game's picture: straight away when paused, otherwise as the next frame is drawn.
static void CapturePicture(Session *s, std::function<void(bool, const std::vector<uint8_t> &, int, int)> done) {
	if (s->paused) {
		std::vector<uint8_t> rgba;
		int w = 0, h = 0;
		const bool ok = s->host.Screenshot(&rgba, &w, &h);
		done(ok, rgba, w, h);
		return;
	}
	s->host.CaptureNextFrame([done](const std::vector<uint8_t> &rgba, int w, int h) { done(true, rgba, w, h); });
}

- (void)saveStateSlot:(int)slot {
	if (!_s || !_s->loaded) {
		return;
	}
	const auto &data = [AppModel shared].data;
	const std::string file = data.StateFile(_gameId, slot);
	NSString *picture = NS(data.StatePicture(_gameId, slot));
	maxps2::MakeDirs(maxps2::ParentDirOf(file));
	Session *s = _s.get();
	__weak PlayerWindowController *weakSelf = self;
	s->Post([s, file, picture, slot, weakSelf]() {
		std::string err;
		const bool ok = s->host.SaveStateFile(file, &err);
		if (ok) {
			CapturePicture(s, [picture](bool got, const std::vector<uint8_t> &rgba, int w, int h) {
				if (got) {
					WritePng(rgba, w, h, picture);
				}
			});
		}
		NSString *msg = ok ? [NSString stringWithFormat:@"Saved to slot %d.", slot + 1]
						   : [NSString stringWithFormat:@"Couldn't save: %@", NS(err)];
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf setStatus:msg];
		});
	});
}

- (void)loadStateSlot:(int)slot {
	if (!_s || !_s->loaded) {
		return;
	}
	const std::string file = [AppModel shared].data.StateFile(_gameId, slot);
	if (!maxps2::FileExists(file)) {
		[self setStatus:[NSString stringWithFormat:@"Slot %d is empty.", slot + 1]];
		return;
	}
	Session *s = _s.get();
	__weak PlayerWindowController *weakSelf = self;
	s->Post([s, file, slot, weakSelf]() {
		std::string err;
		const bool ok = s->host.LoadStateFile(file, &err);
		NSString *msg = ok ? [NSString stringWithFormat:@"Loaded slot %d.", slot + 1]
						   : [NSString stringWithFormat:@"Couldn't load: %@", NS(err)];
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf setStatus:msg];
			if (ok && [weakSelf isPaused]) {
				[weakSelf togglePause:nil];
			}
		});
	});
}

- (BOOL)isPaused {
	return _s && _s->paused;
}

- (IBAction)resetGame:(id)sender {
	if (!_s || !_s->loaded) {
		return;
	}
	Session *s = _s.get();
	s->Post([s]() { s->host.Reset(); });
	if (_s->paused) {
		[self togglePause:nil];
	}
}

- (IBAction)takeScreenshot:(id)sender {
	if (!_s || !_s->loaded) {
		return;
	}
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.dateFormat = @"yyyy-MM-dd 'at' HH.mm.ss";
	NSString *safe = [[_title componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]]
		componentsJoinedByString:@"-"];
	NSString *path = [NS([AppModel shared].data.ScreenshotsDir())
		stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@.png", safe, [df stringFromDate:[NSDate date]]]];
	Session *s = _s.get();
	__weak PlayerWindowController *weakSelf = self;
	s->Post([s, path, weakSelf]() {
		CapturePicture(s, [path, weakSelf](bool ok, const std::vector<uint8_t> &rgba, int w, int h) {
			if (ok) {
				WritePng(rgba, w, h, path);
			}
			dispatch_async(dispatch_get_main_queue(), ^{
				[weakSelf setStatus:ok ? @"Screenshot saved (Help > Show Screenshots)." : @"No picture to save yet."];
			});
		});
	});
}

- (void)saveScreenshotTo:(NSString *)path done:(void (^)(BOOL))done {
	if (!_s || !_s->loaded) {
		done(NO);
		return;
	}
	Session *s = _s.get();
	s->Post([s, path, done]() {
		CapturePicture(s, [path, done](bool ok, const std::vector<uint8_t> &rgba, int w, int h) {
			if (ok) {
				WritePng(rgba, w, h, path);
			}
			dispatch_async(dispatch_get_main_queue(), ^{
				done(ok);
			});
		});
	});
}

- (NSString *)smokeReport {
	if (!_s) {
		return @"{\"loaded\":false}";
	}
	const auto &st = _s->host.Stats();
	return [NSString stringWithFormat:@"{\"loaded\":%s,\"core\":\"%@ %@\",\"fps\":%.1f,\"core_fps\":%.2f,"
									  @"\"frames\":%llu,\"drawn\":%llu,\"picture\":\"%dx%d\",\"window\":\"%dx%d\","
									  @"\"audio_frames\":%llu,\"opengl\":%s}",
									  _s->loaded ? "true" : "false", NS(_s->host.CoreName()), NS(_s->host.CoreVersion()),
									  _s->fps.load(), st.coreFps, st.frames, st.videoFramesDrawn, st.width, st.height,
									  _s->gl.pixelW.load(), _s->gl.pixelH.load(), st.audioFrames,
									  _s->host.UsesHardwareRendering() ? "true" : "false"];
}

- (void)pauseFullScreen:(id)sender {
	[self togglePause:nil];
	[self.window toggleFullScreen:nil];
}

- (IBAction)toggleFastForward:(id)sender {
	if (_s) {
		_s->fastForward = !_s->fastForward;
	}
}

// --- Performance overlay -----------------------------------------------------------------------------------------

- (void)buildOverlay {
	_overlayWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 260, 92)
												 styleMask:NSWindowStyleMaskBorderless
												   backing:NSBackingStoreBuffered
													 defer:NO];
	_overlayWindow.opaque = NO;
	_overlayWindow.backgroundColor = [NSColor colorWithWhite:0 alpha:0.55];
	_overlayWindow.ignoresMouseEvents = YES;
	_overlayText = MakeLabel(@"", 11, NSFontWeightMedium, [NSColor colorWithRed:0.6 green:1 blue:0.6 alpha:1]);
	_overlayText.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium];
	_overlayText.frame = NSMakeRect(8, 4, 248, 84);
	_overlayText.maximumNumberOfLines = 5;
	[_overlayWindow.contentView addSubview:_overlayText];
}

- (IBAction)togglePerformanceOverlay:(id)sender {
	if (_overlayTimer) {
		[_overlayTimer invalidate];
		_overlayTimer = nil;
		[self.window removeChildWindow:_overlayWindow];
		[_overlayWindow orderOut:nil];
		return;
	}
	[self.window addChildWindow:_overlayWindow ordered:NSWindowAbove];
	[self positionOverlay];
	__weak PlayerWindowController *weakSelf = self;
	_overlayTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
													repeats:YES
													  block:^(NSTimer *t) {
														  [weakSelf updateOverlay];
													  }];
	[self updateOverlay];
}

- (void)positionOverlay {
	const NSRect cr = [self.window contentRectForFrameRect:self.window.frame];
	[_overlayWindow setFrameOrigin:NSMakePoint(cr.origin.x + 10, NSMaxY(cr) - 102)];
}

- (void)updateOverlay {
	if (!_s) {
		return;
	}
	const auto &st = _s->host.Stats();
	const double target = st.coreFps > 1 ? st.coreFps : 60;
	const double speed = _s->fps / target * 100.0;
	_overlayText.stringValue = [NSString
		stringWithFormat:@"%.1f fps (%.0f%% speed)%@\nFrame %.1f ms (avg %.1f)\nPicture %dx%d, window %dx%d\nSound "
						 @"buffer %.0f ms, gaps %llu\n%@ %@",
						 _s->fps.load(), speed, _s->fastForward ? @" FAST" : @"", _s->frameMs.load(), st.avgFrameMs,
						 st.width, st.height, _s->gl.pixelW.load(), _s->gl.pixelH.load(),
						 _s->audio->BufferedFrames() * 1000.0 / std::max(1.0, _s->audio->SampleRate()),
						 _s->audio->Underruns(), NS(_s->host.CoreName()), NS(_s->host.CoreVersion())];
}

- (void)windowDidResize:(NSNotification *)notification {
	[self positionOverlay];
}
- (void)windowDidMove:(NSNotification *)notification {
	[self positionOverlay];
}

// --- Quitting ----------------------------------------------------------------------------------------------------

- (IBAction)quitGame:(id)sender {
	[self.window performClose:nil];
}

- (void)windowWillClose:(NSNotification *)notification {
	if (_closing) {
		return;
	}
	_closing = YES;
	[_overlayTimer invalidate];
	_overlayTimer = nil;
	[self showPauseMenu:NO];
	if (_s) {
		_s->paused = false;
		_s->running = false;
		if (_s->thread.joinable()) {
			_s->thread.join();
		}
		const uint64_t seconds = _s->activeMs / 1000;
		AppModel *m = [AppModel shared];
		if (seconds > 0) {
			m.library.RecordSession(_gameId, _startedAt, seconds);
			[m saveLibrary];
		}
		AppLog(@"Stopped %@ after %llu s of play", _title, seconds);
	}
	[GamepadManager shared].guideHandler = nil;
	// The core stays loaded in memory (some cores can't be unloaded safely); the next game reloads it.
	AppLogGameStopped();
	g_current = nil;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
	if (item.action == @selector(togglePause:)) {
		item.title = _s && _s->paused ? @"Resume" : @"Pause";
	} else if (item.action == @selector(toggleFastForward:)) {
		item.state = _s && _s->fastForward ? NSOnState : NSOffState;
	} else if (item.action == @selector(togglePerformanceOverlay:)) {
		item.state = _overlayTimer ? NSOnState : NSOffState;
	}
	return _s && _s->loaded;
}

@end
