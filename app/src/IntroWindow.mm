// SPDX-License-Identifier: GPL-3.0-or-later
#import "IntroWindow.h"
#import "AppLog.h"
#import "AppModel.h"
#import "GamepadManager.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

@interface IntroWindow : NSWindow
@property(nonatomic, copy) void (^onSkip)(void);
@end
@implementation IntroWindow
- (BOOL)canBecomeKeyWindow {
	return YES;
}
- (void)keyDown:(NSEvent *)e {
	if (self.onSkip) self.onSkip();
}
- (void)mouseDown:(NSEvent *)e {
	if (self.onSkip) self.onSkip();
}
@end

static IntroWindow *g_window;
static AVPlayer *g_player;
static id g_endObserver;
static NSTimer *g_padTimer;

void PlayIntroVideo(void (^done)(void)) {
	const auto &st = [AppModel shared].settings;
	NSString *path = [[NSBundle mainBundle] pathForResource:@"Intro" ofType:@"mp4"];
	if (!st.introVideo || !path || g_window) {
		done();
		return;
	}
	NSScreen *screen = [NSScreen mainScreen];
	g_window = [[IntroWindow alloc] initWithContentRect:screen.frame
											  styleMask:NSWindowStyleMaskBorderless
												backing:NSBackingStoreBuffered
												  defer:NO];
	g_window.backgroundColor = [NSColor colorWithRed:0x10 / 255.0 green:0x14 / 255.0 blue:0x1F / 255.0 alpha:1];
	g_window.level = NSStatusWindowLevel;
	g_window.releasedWhenClosed = NO;
	NSView *v = g_window.contentView;
	v.wantsLayer = YES;
	g_player = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]];
	g_player.volume = st.introSound ? static_cast<float>(MAX(0.15, st.soundVolume)) : 0;
	AVPlayerLayer *pl = [AVPlayerLayer playerLayerWithPlayer:g_player];
	pl.frame = v.bounds;
	pl.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
	pl.videoGravity = AVLayerVideoGravityResizeAspect;
	[v.layer addSublayer:pl];
	__block BOOL finished = NO;
	void (^finish)(void) = ^{
		if (finished) {
			return;
		}
		finished = YES;
		[g_padTimer invalidate];
		g_padTimer = nil;
		[[NSNotificationCenter defaultCenter] removeObserver:g_endObserver];
		g_endObserver = nil;
		[g_player pause];
		[NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
			ctx.duration = 0.35;
			g_window.animator.alphaValue = 0;
		}
			completionHandler:^{
				[g_window orderOut:nil];
				g_window = nil;
				g_player = nil;
				done();
			}];
	};
	g_window.onSkip = finish;
	g_endObserver = [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
																	  object:g_player.currentItem
																	   queue:[NSOperationQueue mainQueue]
																  usingBlock:^(NSNotification *n) {
																	  finish();
																  }];
	// Any controller button skips it too.
	g_padTimer = [NSTimer scheduledTimerWithTimeInterval:0.1
												 repeats:YES
												   block:^(NSTimer *t) {
													   const maxps2::PadState p = [[GamepadManager shared] padState];
													   for (bool b : p.buttons) {
														   if (b) {
															   finish();
															   return;
														   }
													   }
												   }];
	// Never hang start-up if the video can't play.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		finish();
	});
	[g_window makeKeyAndOrderFront:nil];
	[g_player play];
	AppLog(@"Playing the start-up video");
}
