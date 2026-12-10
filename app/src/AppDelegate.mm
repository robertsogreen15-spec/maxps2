// SPDX-License-Identifier: GPL-3.0-or-later
#import "AppDelegate.h"
#import "AppLog.h"
#import "AppModel.h"
#import "DashboardWindowController.h"
#import "GamepadManager.h"
#import "PlayerWindowController.h"
#import "SettingsWindowController.h"
#import "SetupWindowController.h"
#import "Sounds.h"
#import "IntroWindow.h"
#import "Pictures.h"
#import "UiKit.h"

#include "maxps2/Util.h"

static void SaveWindowShot(NSWindow *w, NSString *path);

@implementation AppDelegate {
	DashboardWindowController *_dashboard;
	SetupWindowController *_setup;
	NSArray<NSString *> *_pendingOpen;
}

static NSMenuItem *Item(NSMenu *menu, NSString *title, SEL action, NSString *key, NSEventModifierFlags mods = NSEventModifierFlagCommand) {
	NSMenuItem *i = [menu addItemWithTitle:title action:action keyEquivalent:key ?: @""];
	i.keyEquivalentModifierMask = mods;
	return i;
}

- (void)buildMenus {
	NSMenu *bar = [[NSMenu alloc] init];
	// App
	NSMenu *app = [[NSMenu alloc] initWithTitle:@"Maxps2"];
	Item(app, @"About Maxps2", @selector(orderFrontStandardAboutPanel:), nil);
	[app addItem:[NSMenuItem separatorItem]];
	Item(app, @"Settings…", @selector(showSettings:), @",");
	[app addItem:[NSMenuItem separatorItem]];
	Item(app, @"Hide Maxps2", @selector(hide:), @"h");
	Item(app, @"Hide Others", @selector(hideOtherApplications:), @"h", NSEventModifierFlagCommand | NSEventModifierFlagOption);
	Item(app, @"Show All", @selector(unhideAllApplications:), nil);
	[app addItem:[NSMenuItem separatorItem]];
	Item(app, @"Quit Maxps2", @selector(terminate:), @"q");
	[bar addItemWithTitle:@"Maxps2" action:nil keyEquivalent:@""].submenu = app;
	// File
	NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
	Item(file, @"Add Games Folder…", @selector(addGamesFolder:), @"o");
	Item(file, @"Add Game Files…", @selector(addGameFiles:), @"o", NSEventModifierFlagCommand | NSEventModifierFlagShift);
	Item(file, @"Look for New Games", @selector(rescanLibrary:), @"r", NSEventModifierFlagCommand | NSEventModifierFlagShift);
	[file addItem:[NSMenuItem separatorItem]];
	Item(file, @"Close Window", @selector(performClose:), @"w");
	[bar addItemWithTitle:@"File" action:nil keyEquivalent:@""].submenu = file;
	// Edit (text fields need it for copy/paste)
	NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
	Item(edit, @"Undo", @selector(undo:), @"z");
	Item(edit, @"Redo", @selector(redo:), @"z", NSEventModifierFlagCommand | NSEventModifierFlagShift);
	[edit addItem:[NSMenuItem separatorItem]];
	Item(edit, @"Cut", @selector(cut:), @"x");
	Item(edit, @"Copy", @selector(copy:), @"c");
	Item(edit, @"Paste", @selector(paste:), @"v");
	Item(edit, @"Select All", @selector(selectAll:), @"a");
	[bar addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = edit;
	// Game
	NSMenu *game = [[NSMenu alloc] initWithTitle:@"Game"];
	Item(game, @"Pause", @selector(togglePause:), @".");
	NSMenu *save = [[NSMenu alloc] initWithTitle:@"Save State"];
	NSMenu *load = [[NSMenu alloc] initWithTitle:@"Load State"];
	for (int i = 0; i < 5; i++) {
		NSString *key = [NSString stringWithFormat:@"%d", i + 1];
		Item(save, [NSString stringWithFormat:@"Slot %d", i + 1], @selector(saveStateMenu:), key,
			 NSEventModifierFlagCommand | NSEventModifierFlagShift)
			.tag = i;
		Item(load, [NSString stringWithFormat:@"Slot %d", i + 1], @selector(loadStateMenu:), key).tag = i;
	}
	[game addItemWithTitle:@"Save State" action:nil keyEquivalent:@""].submenu = save;
	[game addItemWithTitle:@"Load State" action:nil keyEquivalent:@""].submenu = load;
	[game addItem:[NSMenuItem separatorItem]];
	Item(game, @"Fast Forward", @selector(toggleFastForward:), @"f");
	Item(game, @"Performance Overlay", @selector(togglePerformanceOverlay:), @"p", NSEventModifierFlagCommand | NSEventModifierFlagShift);
	Item(game, @"Take Screenshot", @selector(takeScreenshot:), @"s", NSEventModifierFlagCommand | NSEventModifierFlagShift);
	Item(game, @"Restart Game", @selector(resetGame:), @"r");
	[game addItem:[NSMenuItem separatorItem]];
	Item(game, @"Quit Game", @selector(quitGame:), @"w", NSEventModifierFlagCommand | NSEventModifierFlagOption);
	[bar addItemWithTitle:@"Game" action:nil keyEquivalent:@""].submenu = game;
	// Window
	NSMenu *win = [[NSMenu alloc] initWithTitle:@"Window"];
	Item(win, @"Minimize", @selector(performMiniaturize:), @"m");
	Item(win, @"Zoom", @selector(performZoom:), nil);
	Item(win, @"Enter Full Screen", @selector(toggleFullScreen:), @"f", NSEventModifierFlagCommand | NSEventModifierFlagControl);
	[win addItem:[NSMenuItem separatorItem]];
	Item(win, @"Home", @selector(showDashboard:), @"1", NSEventModifierFlagCommand | NSEventModifierFlagOption);
	[bar addItemWithTitle:@"Window" action:nil keyEquivalent:@""].submenu = win;
	NSApp.windowsMenu = win;
	// Help
	NSMenu *help = [[NSMenu alloc] initWithTitle:@"Help"];
	Item(help, @"Show Log", @selector(showLog:), nil);
	Item(help, @"Show Screenshots", @selector(showScreenshots:), nil);
	Item(help, @"Make a Problem Report…", @selector(makeReport:), nil);
	[bar addItemWithTitle:@"Help" action:nil keyEquivalent:@""].submenu = help;
	NSApp.mainMenu = bar;
}

// Automated smoke test (CI): MAXPS2_SMOKE_GAME=<file> MAXPS2_SMOKE_OUT=<dir> opens the game straight away,
// lets it run, saves a screenshot of the game and of the window, writes a JSON summary and quits.
- (BOOL)runSmokeTest {
	const char *game = getenv("MAXPS2_SMOKE_GAME");
	const char *out = getenv("MAXPS2_SMOKE_OUT");
	if (!game || !out) {
		return NO;
	}
	const char *secs = getenv("MAXPS2_SMOKE_SECONDS");
	const double wait = secs ? atof(secs) : 10;
	NSString *outDir = @(out);
	[[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];
	AppModel *m = [AppModel shared];
	m.settings.setupDone = true;
	m.settings.startupSound = false;
	[m addFiles:@[ @(game) ] done:nil];
	[self showDashboard:nil];
	NSString *gid = nil;
	for (const auto &e : m.library.Entries()) {
		if (e.info.path == game) {
			gid = NS(e.id);
		}
	}
	NSString *(^write)(NSString *) = ^NSString *(NSString *json) {
		[json writeToFile:[outDir stringByAppendingPathComponent:@"result.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
		return json;
	};
	if (!gid) {
		write(@"{\"loaded\":false,\"stage\":\"library\"}");
		[NSApp terminate:nil];
		return YES;
	}
	// The dashboard, for a look at the home screen.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		NSWindow *w = NSApp.windows.firstObject;
		for (NSWindow *x in NSApp.windows) {
			if ([x.title isEqualToString:@"Maxps2"]) {
				w = x;
			}
		}
		SaveWindowShot(w, [outDir stringByAppendingPathComponent:@"dashboard.png"]);
		NSString *err = nil;
		if (![PlayerWindowController playGame:gid error:&err]) {
			write([NSString stringWithFormat:@"{\"loaded\":false,\"stage\":\"start\",\"error\":\"%@\"}", err]);
			[NSApp terminate:nil];
			return;
		}
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			PlayerWindowController *p = [PlayerWindowController current];
			if (!p) {
				write(@"{\"loaded\":false,\"stage\":\"running\"}");
				[NSApp terminate:nil];
				return;
			}
			// What is actually on screen in the game window (needs screen-recording permission; may be blank).
			CGImageRef shot = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow,
													  (CGWindowID)p.window.windowNumber, kCGWindowImageBoundsIgnoreFraming);
			if (shot) {
				NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:shot];
				[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
					writeToFile:[outDir stringByAppendingPathComponent:@"window.png"]
					 atomically:YES];
				CGImageRelease(shot);
			}
			[p saveScreenshotTo:[outDir stringByAppendingPathComponent:@"game.png"]
						   done:^(BOOL ok) {
							   write([p smokeReport]);
							   [NSApp terminate:nil];
						   }];
		});
	});
	return YES;
}

// Snapshot of what's on screen in a window (works for SceneKit and OpenGL views too).
static void SaveWindowShot(NSWindow *w, NSString *path) {
	CGImageRef shot = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow, (CGWindowID)w.windowNumber,
											  kCGWindowImageBoundsIgnoreFraming);
	if (shot) {
		NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:shot];
		[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
		CGImageRelease(shot);
	}
}

// Automated UI check (CI): MAXPS2_SMOKE_UI=<dir> plays the start-up video, then shows Home (with the avatar),
// Entertainment and Mod Center, saving a picture of each, and quits.
- (BOOL)runUiCheck {
	const char *out = getenv("MAXPS2_SMOKE_UI");
	if (!out) {
		return NO;
	}
	NSString *dir = @(out);
	[[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
	AppModel *m = [AppModel shared];
	m.settings.setupDone = true;
	m.settings.introVideo = true;
	m.settings.showAvatar = true;
	ApplyAppIcon();
	// A game-folder scan with progress reports on the main queue, like start-up's automatic rescan (0.1.0
	// crashed there). MAXPS2_SMOKE_SCAN=<folder>; writes scan.json when it finishes.
	if (const char *scan = getenv("MAXPS2_SMOKE_SCAN")) {
		__block int reports = 0;
		[m scanFolders:@[ @(scan) ]
			  progress:^(NSString *name) {
				  reports++;
			  }
				  done:^(maxps2::ScanReport r) {
					  NSString *j = [NSString stringWithFormat:@"{\"scan\":true,\"files_looked\":%d,\"added\":%d,\"progress_reports\":%d}",
															  r.filesLooked, r.added, reports];
					  [j writeToFile:[dir stringByAppendingPathComponent:@"scan.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
				  }];
	}
	__block NSWindow *intro = nil;
	PlayIntroVideo(^{
		[self showDashboard:nil];
		NSArray *steps = @[ @"home", @"entertainment", @"mods" ];
		for (NSUInteger i = 0; i < steps.count; i++) {
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1.0 + 3.0 * i) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				[self->_dashboard showPageNamed:steps[i]];
			});
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((3.5 + 3.0 * i) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				SaveWindowShot(self->_dashboard.window, [dir stringByAppendingPathComponent:[steps[i] stringByAppendingString:@".png"]]);
				if (i + 1 == steps.count) {
					[@"{\"ui\":true}" writeToFile:[dir stringByAppendingPathComponent:@"result.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
					[NSApp terminate:nil];
				}
			});
		}
	});
	// Mid-video picture.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		for (NSWindow *w in NSApp.windows) {
			if (w.level == NSStatusWindowLevel && w.isVisible) intro = w;
		}
		if (intro) SaveWindowShot(intro, [dir stringByAppendingPathComponent:@"intro.png"]);
	});
	return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
	[self buildMenus];
	if ([self runSmokeTest] || [self runUiCheck]) {
		return;
	}
	AppModel *m = [AppModel shared];
	m.safeMode = AppLogLastStartupFailed() || ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
	if (m.safeMode) {
		AppLog(@"Starting in safe mode (%@)", AppLogLastStartupFailed() ? @"the last start-up didn't finish" : @"Option held");
		[[GamepadManager shared] start];
		[m prepareCoreSystemFolder];
		[self continueStartup];
		[NSApp activateIgnoringOtherApps:YES];
		return;
	}
	[[GamepadManager shared] start];
	[m prepareCoreSystemFolder];
	ApplyAppIcon();
	__weak AppDelegate *weakStart = self;
	PlayIntroVideo(^{
		PlayStartupChime();
		[weakStart continueStartup];
	});
	[NSApp activateIgnoringOtherApps:YES];
}

- (void)continueStartup {
	AppModel *m = [AppModel shared];
	if (!m.settings.setupDone) {
		__weak AppDelegate *weakSelf = self;
		_setup = [[SetupWindowController alloc] initWithCompletion:^(NSArray<NSString *> *folders) {
			[weakSelf finishStartup:folders];
		}];
		[_setup showWindow:nil];
	} else {
		[self finishStartup:nil];
	}
}

- (void)finishStartup:(NSArray<NSString *> *)newFolders {
	_setup = nil;
	AppModel *m = [AppModel shared];
	[self showDashboard:nil];
	// Start-up counts as finished once the dashboard has been up for a few seconds.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		AppLogStartupFinished();
	});
	if (m.safeMode) {
		NSAlert *a = [[NSAlert alloc] init];
		a.messageText = @"Maxps2 started in safe mode";
		a.informativeText = @"Maxps2 didn't finish starting last time, so this time it skipped the start-up video, the "
							@"avatar, the background picture and the automatic game search. If a game you just added "
							@"causes the problem, right-click it and choose Remove from Library. Next time Maxps2 starts "
							@"normally (hold Option while opening it to get safe mode again).";
		[a addButtonWithTitle:@"OK"];
		[a addButtonWithTitle:@"Make a Problem Report"];
		if ([a runModal] == NSAlertSecondButtonReturn) {
			[self makeReport:nil];
		}
		return;
	}
	if (newFolders.count) {
		[_dashboard rescanLibrary:nil];
	} else if (m.settings.rescanOnStart && !m.settings.gameFolders.empty()) {
		[_dashboard rescanLibraryQuietly];
	}
	// A USB drive with a MAXPS2 folder that was already plugged in.
	for (NSURL *v in [[NSFileManager defaultManager] mountedVolumeURLsIncludingResourceValuesForKeys:nil
																							options:NSVolumeEnumerationSkipHiddenVolumes]) {
		if (![v.path isEqualToString:@"/"]) {
			BOOL known = NO;
			for (const auto &f : m.settings.gameFolders) {
				known |= [NS(f) hasPrefix:v.path];
			}
			if (!known) {
				[_dashboard importFromVolume:v.path];
			}
		}
	}
	if (AppLogLastCrashGame()) {
		NSAlert *a = [[NSAlert alloc] init];
		a.messageText = [NSString stringWithFormat:@"Maxps2 quit while playing %@", AppLogLastCrashGame()];
		a.informativeText = @"Sorry about that. A problem report has the details needed to fix it: Maxps2's log and this "
							@"Mac's model and macOS version, nothing else. It goes to your Desktop as a zip file.";
		[a addButtonWithTitle:@"Make a Problem Report"];
		[a addButtonWithTitle:@"Not Now"];
		if ([a runModal] == NSAlertFirstButtonReturn) {
			[self makeReport:nil];
		}
	} else if (AppLogLastSessionCrashed()) {
		NSAlert *a = [[NSAlert alloc] init];
		a.messageText = @"Maxps2 didn't close normally last time";
		a.informativeText = @"If a game stopped responding or Maxps2 quit unexpectedly, a problem report helps find "
							@"out why. It contains Maxps2's log and this Mac's model and macOS version, nothing else.";
		[a addButtonWithTitle:@"Make a Problem Report"];
		[a addButtonWithTitle:@"Not Now"];
		if ([a runModal] == NSAlertFirstButtonReturn) {
			[self makeReport:nil];
		}
	}
	if (_pendingOpen) {
		[self application:NSApp openFiles:_pendingOpen];
		_pendingOpen = nil;
	}
}

- (IBAction)showDashboard:(id)sender {
	if (!_dashboard) {
		_dashboard = [[DashboardWindowController alloc] init];
	}
	[_dashboard showWindow:nil];
}

- (IBAction)showSettings:(id)sender {
	[[SettingsWindowController shared] showWindow:nil];
}

// File menu commands go to the dashboard even when another window is in front.
- (IBAction)addGamesFolder:(id)sender {
	[self showDashboard:nil];
	[_dashboard addGamesFolder:sender];
}
- (IBAction)addGameFiles:(id)sender {
	[self showDashboard:nil];
	[_dashboard addGameFiles:sender];
}
- (IBAction)rescanLibrary:(id)sender {
	[self showDashboard:nil];
	[_dashboard rescanLibrary:sender];
}

- (IBAction)showLog:(id)sender {
	[[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:AppLogPath()] ]];
}

- (IBAction)showScreenshots:(id)sender {
	[[NSWorkspace sharedWorkspace] openFile:NS([AppModel shared].data.ScreenshotsDir())];
}

// Zips the logs and a short system summary onto the Desktop for the person to send.
- (IBAction)makeReport:(id)sender {
	AppModel *m = [AppModel shared];
	const auto &hw = m.hardware;
	NSString *logs = NS(m.data.LogsDir());
	NSString *info = [NSString stringWithFormat:@"Maxps2 %@\nMac %@\nCPU %@ (%d cores)\nMemory %@\nGPU %@\nOpenGL %@\nmacOS %@\nGames in library: %zu\n",
												@MAXPS2_VERSION, NS(hw.model), NS(hw.cpu), hw.physicalCores,
												NS(maxps2::FormatBytes(hw.memoryBytes)), NS(hw.gpu), NS(hw.glVersion),
												NS(hw.osVersion), m.library.Entries().size()];
	[info writeToFile:[logs stringByAppendingPathComponent:@"system.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.dateFormat = @"yyyy-MM-dd HH.mm";
	NSString *desktop = NSSearchPathForDirectoriesInDomains(NSDesktopDirectory, NSUserDomainMask, YES).firstObject;
	NSString *zip = [desktop stringByAppendingPathComponent:[NSString stringWithFormat:@"Maxps2 report %@.zip", [df stringFromDate:[NSDate date]]]];
	NSTask *t = [[NSTask alloc] init];
	t.launchPath = @"/usr/bin/zip";
	t.arguments = @[ @"-r", @"-q", zip, @"." ];
	t.currentDirectoryPath = logs;
	[t launch];
	[t waitUntilExit];
	if (t.terminationStatus == 0) {
		[[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:zip] ]];
	} else {
		ShowError(nil, @"Couldn't make the report", @"zip didn't finish. The log is in Help > Show Log.");
	}
}

// Opening game files from Finder ("Open With > Maxps2" or dropping them on the Dock icon): add them and play the first.
- (void)application:(NSApplication *)sender openFiles:(NSArray<NSString *> *)files {
	if (!_dashboard) {
		_pendingOpen = files;
		return;
	}
	AppModel *m = [AppModel shared];
	__weak DashboardWindowController *dash = _dashboard;
	[m addFiles:files
		   done:^(int added, NSArray<NSString *> *problems) {
			   if (problems.count) {
				   ShowError(nil, @"Some files couldn't be added", [problems componentsJoinedByString:@"\n"]);
			   }
			   for (NSString *f in files) {
				   for (const auto &e : m.library.Entries()) {
					   if (e.info.path == Std(f)) {
						   [dash playGameWithId:NS(e.id)];
						   return;
					   }
				   }
			   }
		   }];
	[sender replyToOpenOrPrint:NSApplicationDelegateReplySuccess];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
	if (!flag) {
		[self showDashboard:nil];
	}
	return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
	if (PlayerWindowController *p = [PlayerWindowController current]) {
		[p.window close]; // Stops the game and records the play time
	}
	return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
	[[AppModel shared] saveLibrary];
	AppLog(@"Maxps2 quit normally");
	AppLogCleanExit();
}

@end
