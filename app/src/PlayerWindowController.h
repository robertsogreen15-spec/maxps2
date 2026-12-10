// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the window a game plays in. Runs the emulator on its own thread with an OpenGL 4.1 view,
// Core Audio sound, keyboard and controller input, save states, a pause menu and a performance overlay.
#pragma once
#import <Cocoa/Cocoa.h>

@interface PlayerWindowController : NSWindowController <NSWindowDelegate>
// Opens the game with this library id. Returns nil and sets `error` when it can't start.
+ (instancetype)playGame:(NSString *)gameId error:(NSString **)error;
+ (PlayerWindowController *)current;

- (IBAction)togglePause:(id)sender;
- (IBAction)saveStateMenu:(id)sender;   // tag = slot 0..4
- (IBAction)loadStateMenu:(id)sender;   // tag = slot 0..4
- (IBAction)resetGame:(id)sender;
- (IBAction)takeScreenshot:(id)sender;
- (IBAction)toggleFastForward:(id)sender;
- (IBAction)togglePerformanceOverlay:(id)sender;
- (IBAction)quitGame:(id)sender;

// For the automated smoke test: a one-line JSON summary and a screenshot of the running game.
- (NSString *)smokeReport;
- (void)saveScreenshotTo:(NSString *)path done:(void (^)(BOOL ok))done;
@end
