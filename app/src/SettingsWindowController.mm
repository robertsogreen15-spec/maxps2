// SPDX-License-Identifier: GPL-3.0-or-later
#import "SettingsWindowController.h"
#import "AppLog.h"
#import "AppModel.h"
#import "GamepadManager.h"
#import "Sounds.h"
#import "Pictures.h"
#import "IntroWindow.h"
#import "UiKit.h"

#include "maxps2/Storage.h"
#include "maxps2/DataFolder.h"
#include "maxps2/Presets.h"
#include "maxps2/Util.h"

#include <algorithm>

static const maxps2::PadButton kMappable[] = {
	maxps2::PadButton::Up,     maxps2::PadButton::Down, maxps2::PadButton::Left, maxps2::PadButton::Right,
	maxps2::PadButton::B,      maxps2::PadButton::A,    maxps2::PadButton::Y,    maxps2::PadButton::X,
	maxps2::PadButton::L1,     maxps2::PadButton::R1,   maxps2::PadButton::L2,   maxps2::PadButton::R2,
	maxps2::PadButton::L3,     maxps2::PadButton::R3,   maxps2::PadButton::Start, maxps2::PadButton::Select};
static const int kMappableCount = sizeof(kMappable) / sizeof(kMappable[0]);

static int RunTask(NSString *tool, NSArray<NSString *> *args, NSString *cwd) {
	NSTask *t = [[NSTask alloc] init];
	t.launchPath = tool;
	t.arguments = args;
	if (cwd) {
		t.currentDirectoryPath = cwd;
	}
	@try {
		[t launch];
		[t waitUntilExit];
		return t.terminationStatus;
	} @catch (NSException *e) {
		AppLog(@"%@ failed to start: %@", tool, e.reason);
		return -1;
	}
}

@implementation SettingsWindowController {
	NSTabView *_tabs;
	NSTableView *_folders, *_keys;
	NSTextField *_controllers, *_savedInfo, *_storageInfo;
	id _padObserver;
}

+ (instancetype)shared {
	static SettingsWindowController *c;
	if (!c) {
		c = [[SettingsWindowController alloc] init];
	}
	return c;
}

- (instancetype)init {
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 720, 560)
											  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
												backing:NSBackingStoreBuffered
												  defer:NO];
	w.title = @"Maxps2 Settings";
	[w center];
	if ((self = [super initWithWindow:w])) {
		w.delegate = self;
		[self build];
		__weak SettingsWindowController *weakSelf = self;
		_padObserver = [[NSNotificationCenter defaultCenter] addObserverForName:Maxps2ControllersChangedNotification
																		 object:nil
																		  queue:nil
																	 usingBlock:^(NSNotification *n) {
																		 [weakSelf updateControllers];
																	 }];
	}
	return self;
}

- (maxps2::Settings &)s {
	return [AppModel shared].settings;
}

- (void)save {
	[[AppModel shared] saveSettings];
}

- (NSView *)page:(NSString *)title {
	NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:title];
	item.label = title;
	FlippedView *v = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 680, 480)];
	item.view = v;
	[_tabs addTabViewItem:item];
	return v;
}

- (void)place:(NSView *)view in:(NSView *)page x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h {
	view.frame = NSMakeRect(x, y, w, h);
	[page addSubview:view];
}

- (NSTextField *)label:(NSString *)t in:(NSView *)page y:(CGFloat)y {
	NSTextField *l = MakeLabel(t, 13, NSFontWeightRegular, [NSColor labelColor]);
	l.alignment = NSTextAlignmentRight;
	[self place:l in:page x:10 y:y + 3 w:190 h:18];
	return l;
}

- (NSTextField *)note:(NSString *)t in:(NSView *)page y:(CGFloat)y h:(CGFloat)h {
	NSTextField *l = MakeLabel(t, 11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	l.maximumNumberOfLines = 6;
	l.lineBreakMode = NSLineBreakByWordWrapping;
	[self place:l in:page x:210 y:y w:450 h:h];
	return l;
}

- (void)build {
	_tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(12, 12, 696, 536)];
	self.window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 720, 560)];
	[self.window.contentView addSubview:_tabs];
	[self buildGeneral];
	[self buildSound];
	[self buildPictures];
	[self buildGames];
	[self buildPlayer];
	[self buildControls];
	[self buildSavedData];
	[self buildAbout];
}

// --- General -----------------------------------------------------------------------------------------------------
- (void)buildGeneral {
	NSView *p = [self page:@"General"];
	CGFloat y = 20;
	[self label:@"Your name:" in:p y:y];
	NSTextField *name = [[NSTextField alloc] init];
	name.stringValue = NS(self.s.profileName);
	name.target = self;
	name.action = @selector(nameChanged:);
	[self place:name in:p x:210 y:y w:260 h:24];
	y += 36;
	[self label:@"Profile picture:" in:p y:y];
	[self place:MakeButton(@"Choose Picture…", self, @selector(choosePicture:)) in:p x:206 y:y - 2 w:160 h:30];
	y += 44;
	[self label:@"Theme:" in:p y:y];
	NSMutableArray *names = [NSMutableArray array];
	NSInteger sel = 0, i = 0;
	for (const auto &t : maxps2::BuiltInThemes()) {
		[names addObject:NS(t.name)];
		if (t.id == self.s.theme) {
			sel = i;
		}
		i++;
	}
	NSPopUpButton *theme = MakePopup(names, self, @selector(themeChanged:));
	[theme selectItemAtIndex:sel];
	[self place:theme in:p x:208 y:y - 2 w:200 h:28];
	y += 36;
	[self label:@"Home screen:" in:p y:y];
	NSPopUpButton *dash = MakePopup(@[ @"Tiles (Home page first)", @"Classic (game list first)" ], self,
									@selector(dashboardChanged:));
	[dash selectItemAtIndex:self.s.dashboard == "classic" ? 1 : 0];
	[self place:dash in:p x:208 y:y - 2 w:260 h:28];
	y += 44;
}

// --- Sound and video ---------------------------------------------------------------------------------------------
- (void)buildSound {
	NSView *p = [self page:@"Sound & Video"];
	CGFloat y = 20;
	[self place:MakeCheckbox(@"Play the start-up video", self.s.introVideo, self, @selector(introChanged:)) in:p x:208 y:y w:400 h:22];
	y += 26;
	[self place:MakeCheckbox(@"…with its sound", self.s.introSound, self, @selector(introSoundChanged:)) in:p x:228 y:y w:300 h:22];
	y += 26;
	[self place:MakeButton(@"Play It Now", self, @selector(playIntro:)) in:p x:226 y:y w:140 h:30];
	y += 44;
	[self place:MakeCheckbox(@"Play a start-up sound", self.s.startupSound, self, @selector(chimeChanged:)) in:p x:208 y:y w:400 h:22];
	y += 28;
	[self place:MakeButton(@"Use My Own Sound…", self, @selector(chooseStartupSound:)) in:p x:226 y:y w:180 h:30];
	[self place:MakeButton(@"Use the Built-in Sound", self, @selector(defaultStartupSound:)) in:p x:410 y:y w:190 h:30];
	y += 36;
	NSString *own = NS(self.s.startupSoundFile);
	NSTextField *sn = [self note:own.length ? [@"Start-up sound: " stringByAppendingString:own.lastPathComponent]
											: @"Off unless you turn it on. Any sound file works (MP3, M4A, WAV, AIFF)."
							  in:p
							   y:y
							   h:16];
	sn.identifier = @"startupNote";
	y += 30;
	[self place:MakeCheckbox(@"Play menu sounds (clicks when you choose things)", self.s.menuSounds, self,
							 @selector(menuSoundsChanged:))
			 in:p x:208 y:y w:420 h:22];
	y += 34;
	[self label:@"Start-up and menu volume:" in:p y:y];
	NSSlider *sv = [NSSlider sliderWithValue:self.s.soundVolume minValue:0 maxValue:1 target:self action:@selector(soundVolumeChanged:)];
	[self place:sv in:p x:210 y:y + 2 w:240 h:22];
	y += 44;
	NSButton *music = MakeCheckbox(@"Play music on the home screen", self.s.homeMusic, self, @selector(musicChanged:));
	[self place:music in:p x:208 y:y w:300 h:22];
	y += 28;
	[self place:MakeButton(@"Choose Music File…", self, @selector(chooseMusic:)) in:p x:226 y:y w:180 h:30];
	NSSlider *vol = [NSSlider sliderWithValue:self.s.homeMusicVolume minValue:0 maxValue:1 target:self
									   action:@selector(musicVolumeChanged:)];
	[self place:vol in:p x:420 y:y + 4 w:200 h:22];
	y += 36;
	NSString *file = NS(self.s.homeMusicFile);
	NSTextField *n = [self note:file.length ? [@"Music: " stringByAppendingString:file.lastPathComponent]
											: @"Use any song file you have (MP3, AAC/M4A, WAV, AIFF)."
							 in:p
							  y:y
							  h:16];
	n.identifier = @"musicNote";
}
- (void)introChanged:(NSButton *)b {
	self.s.introVideo = b.state == NSOnState;
	[self save];
}
- (void)introSoundChanged:(NSButton *)b {
	self.s.introSound = b.state == NSOnState;
	[self save];
}
- (void)playIntro:(id)sender {
	const bool was = self.s.introVideo;
	self.s.introVideo = true;
	PlayIntroVideo(^{
	});
	self.s.introVideo = was;
}
- (void)menuSoundsChanged:(NSButton *)b {
	self.s.menuSounds = b.state == NSOnState;
	[self save];
	PlayUiSound(@"select");
}
- (void)soundVolumeChanged:(NSSlider *)s {
	self.s.soundVolume = s.doubleValue;
	[self save];
}
- (void)setNote:(NSString *)ident text:(NSString *)text {
	for (NSTabViewItem *item in _tabs.tabViewItems) {
		for (NSView *v in item.view.subviews) {
			if ([v.identifier isEqualToString:ident]) {
				((NSTextField *)v).stringValue = text;
			}
		}
	}
}
- (void)chooseStartupSound:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", @"caf" ];
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) return;
				  AppModel *m = [AppModel shared];
				  NSString *dst = [NS(m.data.PicturesDir())
					  stringByAppendingPathComponent:[@"startup-sound." stringByAppendingString:p.URL.pathExtension.lowercaseString]];
				  [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
				  [[NSFileManager defaultManager] copyItemAtPath:p.URL.path toPath:dst error:nil];
				  self.s.startupSoundFile = Std(dst);
				  self.s.startupSound = true;
				  [self save];
				  [self setNote:@"startupNote" text:[@"Start-up sound: " stringByAppendingString:p.URL.lastPathComponent]];
				  PlayStartupChime();
			  }];
}
- (void)defaultStartupSound:(id)sender {
	self.s.startupSoundFile.clear();
	[self save];
	[self setNote:@"startupNote" text:@"Using the built-in start-up sound."];
	if (self.s.startupSound) PlayStartupChime();
}

// --- Pictures ------------------------------------------------------------------------------------------------------
- (void)buildPictures {
	NSView *p = [self page:@"Pictures"];
	CGFloat y = 20;
	[self label:@"Background:" in:p y:y];
	[self place:MakeButton(@"Choose Picture or GIF…", self, @selector(chooseBackground:)) in:p x:206 y:y - 2 w:200 h:30];
	[self place:MakeButton(@"No Background", self, @selector(clearBackground:)) in:p x:410 y:y - 2 w:150 h:30];
	y += 36;
	[self label:@"Darken it:" in:p y:y];
	NSSlider *dim = [NSSlider sliderWithValue:self.s.backgroundDim minValue:0 maxValue:0.9 target:self action:@selector(dimChanged:)];
	[self place:dim in:p x:210 y:y + 2 w:240 h:22];
	y += 30;
	[self note:@"JPEG, PNG or GIF. GIFs move. Darkening keeps the tiles easy to read." in:p y:y h:16];
	y += 34;
	[self label:@"Top-bar picture:" in:p y:y];
	[self place:MakeButton(@"Choose Picture or GIF…", self, @selector(chooseProfileGif:)) in:p x:206 y:y - 2 w:200 h:30];
	y += 48;
	[self label:@"Dock icon:" in:p y:y];
	[self place:MakeButton(@"Choose Picture…", self, @selector(chooseAppIcon:)) in:p x:206 y:y - 2 w:200 h:30];
	[self place:MakeButton(@"Use Maxps2's Icon", self, @selector(defaultAppIcon:)) in:p x:410 y:y - 2 w:170 h:30];
	y += 34;
	[self note:@"Changes the icon in the Dock while Maxps2 is open." in:p y:y h:16];
	y += 34;
	[self label:@"Avatar:" in:p y:y];
	[self place:MakeCheckbox(@"Show my avatar on Home", self.s.showAvatar, self, @selector(showAvatarChanged:)) in:p x:208 y:y w:300 h:22];
	y += 34;
	[self note:@"Right-click the avatar on Home to choose another .glb file (for example from 360sona). Drag it to turn it."
			in:p y:y h:32];
	y += 46;
	NSTextField *all = [self note:@"Every tile, sidebar item and game cover can have its own picture or GIF too: "
								  @"right-click it and choose Change Picture or GIF."
							   in:p y:y h:32];
	all.textColor = [NSColor labelColor];
}
- (void)chooseBackground:(id)sender {
	ChoosePicture(self.window, @"Choose a background picture or GIF.", ^(NSString *path) {
		if (!path) return;
		NSString *err = nil;
		if (!SetPictureForSlot(@"background", path, &err)) ShowError(self.window, @"Can't use that picture", err);
	});
}
- (void)clearBackground:(id)sender {
	ResetPictureForSlot(@"background");
}
- (void)dimChanged:(NSSlider *)s {
	self.s.backgroundDim = s.doubleValue;
	[self save];
}
- (void)chooseProfileGif:(id)sender {
	ChoosePicture(self.window, @"Choose a picture or GIF for the top bar.", ^(NSString *path) {
		if (!path) return;
		NSString *err = nil;
		if (!SetPictureForSlot(@"profile", path, &err)) ShowError(self.window, @"Can't use that picture", err);
	});
}
- (void)chooseAppIcon:(id)sender {
	ChoosePicture(self.window, @"Choose a picture for Maxps2's Dock icon.", ^(NSString *path) {
		if (!path) return;
		NSString *err = nil;
		NSString *stored = SetPictureForSlot(@"appicon", path, &err);
		if (!stored) {
			ShowError(self.window, @"Can't use that picture", err);
			return;
		}
		self.s.appIconPicture = Std(stored);
		[self save];
		ApplyAppIcon();
	});
}
- (void)defaultAppIcon:(id)sender {
	ResetPictureForSlot(@"appicon");
	self.s.appIconPicture.clear();
	[self save];
	ApplyAppIcon();
}
- (void)showAvatarChanged:(NSButton *)b {
	self.s.showAvatar = b.state == NSOnState;
	[self save];
}

- (void)nameChanged:(NSTextField *)f {
	self.s.profileName = maxps2::Trim(Std(f.stringValue));
	[self save];
}
- (void)choosePicture:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = [NSImage imageTypes];
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r == NSModalResponseOK) {
					  [[AppModel shared] setProfilePictureFrom:p.URL.path];
				  }
			  }];
}
- (void)themeChanged:(NSPopUpButton *)p {
	self.s.theme = maxps2::BuiltInThemes()[(size_t)p.indexOfSelectedItem].id;
	[self save];
}
- (void)dashboardChanged:(NSPopUpButton *)p {
	self.s.dashboard = p.indexOfSelectedItem == 1 ? "classic" : "tiles";
	[self save];
}
- (void)chimeChanged:(NSButton *)b {
	self.s.startupSound = b.state == NSOnState;
	[self save];
	if (self.s.startupSound) PlayStartupChime();
}
- (void)musicChanged:(NSButton *)b {
	self.s.homeMusic = b.state == NSOnState;
	[self save];
	UpdateHomeMusic(YES);
}
- (void)musicVolumeChanged:(NSSlider *)s {
	self.s.homeMusicVolume = s.doubleValue;
	[self save];
	UpdateHomeMusic(self.s.homeMusic);
}
- (void)chooseMusic:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", @"caf" ];
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  self.s.homeMusicFile = Std(p.URL.path);
				  self.s.homeMusic = true;
				  [self save];
				  UpdateHomeMusic(YES);
				  [self setNote:@"musicNote" text:[@"Music: " stringByAppendingString:p.URL.lastPathComponent]];
			  }];
}

// --- Games -------------------------------------------------------------------------------------------------------
- (void)buildGames {
	NSView *p = [self page:@"Games"];
	NSTextField *h = MakeLabel(@"Folders and drives Maxps2 looks in for games:", 13, NSFontWeightMedium, [NSColor labelColor]);
	[self place:h in:p x:20 y:16 w:500 h:18];
	NSScrollView *sv = [[NSScrollView alloc] init];
	_folders = [[NSTableView alloc] init];
	NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"folder"];
	col.title = @"Folder";
	col.width = 600;
	[_folders addTableColumn:col];
	_folders.headerView = nil;
	_folders.dataSource = self;
	_folders.delegate = self;
	sv.documentView = _folders;
	sv.hasVerticalScroller = YES;
	sv.borderType = NSBezelBorder;
	[self place:sv in:p x:20 y:40 w:640 h:150];
	[self place:MakeButton(@"Add Folder…", self, @selector(addFolder:)) in:p x:16 y:196 w:130 h:30];
	[self place:MakeButton(@"Remove", self, @selector(removeFolder:)) in:p x:148 y:196 w:100 h:30];
	[self place:MakeButton(@"Look for New Games Now", self, @selector(rescan:)) in:p x:440 y:196 w:224 h:30];
	NSButton *rescan = MakeCheckbox(@"Look for new games each time Maxps2 starts", self.s.rescanOnStart, self,
									@selector(rescanChanged:));
	[self place:rescan in:p x:20 y:236 w:420 h:22];
	NSTextField *usb = MakeLabel(@"Tip: put your games in a folder called MAXPS2 on a USB drive. When you plug it "
								 @"in, Maxps2 offers to add them.",
								 11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	usb.maximumNumberOfLines = 2;
	usb.lineBreakMode = NSLineBreakByWordWrapping;
	[self place:usb in:p x:20 y:262 w:640 h:30];

	CGFloat y = 310;
	const auto &hw = [AppModel shared].hardware;
	NSMutableArray *names = [NSMutableArray arrayWithObject:@"Automatic"];
	for (const auto &pr : maxps2::AllPresets()) {
		[names addObject:NS(pr.name)];
	}
	auto presetIndex = [](const std::string &id) -> NSInteger {
		const auto &all = maxps2::AllPresets();
		for (size_t i = 0; i < all.size(); i++) {
			if (all[i].id == id) {
				return (NSInteger)i + 1;
			}
		}
		return 0;
	};
	[self label:@"PS2 games use:" in:p y:y];
	NSPopUpButton *ps2 = MakePopup(names, self, @selector(ps2PresetChanged:));
	[ps2 selectItemAtIndex:presetIndex(self.s.defaultPresetPs2)];
	[self place:ps2 in:p x:208 y:y - 2 w:240 h:28];
	y += 34;
	[self label:@"PSP games use:" in:p y:y];
	NSPopUpButton *psp = MakePopup(names, self, @selector(pspPresetChanged:));
	[psp selectItemAtIndex:presetIndex(self.s.defaultPresetPsp)];
	[self place:psp in:p x:208 y:y - 2 w:240 h:28];
	y += 38;
	const maxps2::Preset *rp2 = maxps2::FindPreset(maxps2::RecommendedPreset(hw, maxps2::GameSystem::PS2));
	const maxps2::Preset *rpp = maxps2::FindPreset(maxps2::RecommendedPreset(hw, maxps2::GameSystem::PSP));
	[self note:[NSString stringWithFormat:@"Automatic picks for this Mac (%s): PS2 → %@, PSP → %@. Each game can "
										  @"have its own setting on its Game Info page.",
										  maxps2::TierName(maxps2::ClassifyHardware(hw)), rp2 ? NS(rp2->name) : @"-",
										  rpp ? NS(rpp->name) : @"-"]
			in:p
			 y:y
			 h:44];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
	if (tv == _folders) {
		return (NSInteger)self.s.gameFolders.size();
	}
	return kMappableCount;
}

- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
	NSTextField *f = MakeLabel(@"", 13, NSFontWeightRegular, [NSColor labelColor]);
	if (tv == _folders) {
		const std::string &path = self.s.gameFolders[(size_t)row];
		f.stringValue = [NS(path) stringByAppendingString:maxps2::FileExists(path) ? @"" : @"  (not connected)"];
		return f;
	}
	const maxps2::PadButton b = kMappable[row];
	if ([col.identifier isEqualToString:@"button"]) {
		f.stringValue = [NSString stringWithFormat:@"%s", maxps2::ButtonName(b, false)];
	} else {
		NSMutableArray *keys = [NSMutableArray array];
		for (const auto &kv : self.s.keyboard.keys) {
			if (kv.second == b) {
				[keys addObject:NS(maxps2::KeyName(kv.first))];
			}
		}
		f.stringValue = keys.count ? [keys componentsJoinedByString:@", "] : @"(none)";
	}
	return f;
}

- (void)addFolder:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseDirectories = YES;
	p.canChooseFiles = NO;
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  auto &f = self.s.gameFolders;
				  if (std::find(f.begin(), f.end(), Std(p.URL.path)) == f.end()) {
					  f.push_back(Std(p.URL.path));
				  }
				  [self save];
				  [self->_folders reloadData];
				  [self rescan:nil];
			  }];
}
- (void)removeFolder:(id)sender {
	const NSInteger row = _folders.selectedRow;
	if (row >= 0 && (size_t)row < self.s.gameFolders.size()) {
		self.s.gameFolders.erase(self.s.gameFolders.begin() + row);
		[self save];
		[_folders reloadData];
	}
}
- (void)rescan:(id)sender {
	[NSApp sendAction:NSSelectorFromString(@"rescanLibrary:") to:nil from:self];
}
- (void)rescanChanged:(NSButton *)b {
	self.s.rescanOnStart = b.state == NSOnState;
	[self save];
}
- (std::string)presetIdAt:(NSInteger)i {
	return i <= 0 ? "auto" : maxps2::AllPresets()[(size_t)i - 1].id;
}
- (void)ps2PresetChanged:(NSPopUpButton *)p {
	self.s.defaultPresetPs2 = [self presetIdAt:p.indexOfSelectedItem];
	[self save];
}
- (void)pspPresetChanged:(NSPopUpButton *)p {
	self.s.defaultPresetPsp = [self presetIdAt:p.indexOfSelectedItem];
	[self save];
}

// --- Player ------------------------------------------------------------------------------------------------------
- (void)buildPlayer {
	NSView *p = [self page:@"Playing"];
	CGFloat y = 20;
	struct Box {
		NSString *title;
		bool on;
		SEL action;
	};
	const Box boxes[] = {
		{@"Start games in full screen", self.s.fullscreenOnStart, @selector(fullscreenChanged:)},
		{@"Keep the picture's shape (black bars instead of stretching)", self.s.keepAspect, @selector(aspectChanged:)},
		{@"Show the performance overlay (frame rate, timing, sound buffer)", self.s.performanceOverlay,
		 @selector(overlayChanged:)},
		{@"Pause the game when Maxps2 isn't the front app", self.s.pauseWhenInBackground, @selector(bgPauseChanged:)},
	};
	for (const Box &b : boxes) {
		[self place:MakeCheckbox(b.title, b.on, self, b.action) in:p x:20 y:y w:600 h:22];
		y += 32;
	}
	y += 10;
	[self label:@"Game volume:" in:p y:y];
	NSSlider *vol = [NSSlider sliderWithValue:self.s.volume minValue:0 maxValue:1 target:self action:@selector(volumeChanged:)];
	[self place:vol in:p x:210 y:y w:240 h:22];
	y += 44;
	[self note:@"While playing: Esc (or the PS / Xbox button) opens the pause menu with save states, screenshots, "
			   @"restart and quit. The Game menu has the same commands with keyboard shortcuts."
			in:p
			 y:y
			 h:48];
}
- (void)fullscreenChanged:(NSButton *)b {
	self.s.fullscreenOnStart = b.state == NSOnState;
	[self save];
}
- (void)aspectChanged:(NSButton *)b {
	self.s.keepAspect = b.state == NSOnState;
	[self save];
}
- (void)overlayChanged:(NSButton *)b {
	self.s.performanceOverlay = b.state == NSOnState;
	[self save];
}
- (void)bgPauseChanged:(NSButton *)b {
	self.s.pauseWhenInBackground = b.state == NSOnState;
	[self save];
}
- (void)volumeChanged:(NSSlider *)s {
	self.s.volume = s.doubleValue;
	[self save];
}

// --- Controls ----------------------------------------------------------------------------------------------------
- (void)buildControls {
	NSView *p = [self page:@"Controls"];
	NSTextField *h = MakeLabel(@"Controllers connected:", 13, NSFontWeightMedium, [NSColor labelColor]);
	[self place:h in:p x:20 y:16 w:300 h:18];
	_controllers = MakeLabel(@"", 12, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	_controllers.maximumNumberOfLines = 4;
	[self place:_controllers in:p x:20 y:38 w:640 h:56];
	[self updateControllers];
	NSTextField *k = MakeLabel(@"Keyboard (double-click a row, then press the key you want):", 13, NSFontWeightMedium,
							   [NSColor labelColor]);
	[self place:k in:p x:20 y:100 w:600 h:18];
	NSScrollView *sv = [[NSScrollView alloc] init];
	_keys = [[NSTableView alloc] init];
	NSTableColumn *c1 = [[NSTableColumn alloc] initWithIdentifier:@"button"];
	c1.title = @"Button";
	c1.width = 200;
	NSTableColumn *c2 = [[NSTableColumn alloc] initWithIdentifier:@"key"];
	c2.title = @"Key";
	c2.width = 380;
	[_keys addTableColumn:c1];
	[_keys addTableColumn:c2];
	_keys.dataSource = self;
	_keys.delegate = self;
	_keys.target = self;
	_keys.doubleAction = @selector(remapKey:);
	sv.documentView = _keys;
	sv.hasVerticalScroller = YES;
	sv.borderType = NSBezelBorder;
	[self place:sv in:p x:20 y:124 w:640 h:250];
	[self place:MakeButton(@"Use Default Keys", self, @selector(defaultKeys:)) in:p x:16 y:380 w:170 h:30];
	NSTextField *n = MakeLabel(@"Left stick on the keyboard: W A S D. Xbox 360 pads on macOS 10.12 need the free "
							   @"360Controller driver; DualShock 4 and DualSense work over USB or Bluetooth.",
							   11, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	n.maximumNumberOfLines = 3;
	n.lineBreakMode = NSLineBreakByWordWrapping;
	[self place:n in:p x:20 y:418 w:640 h:44];
}

- (void)updateControllers {
	NSArray *names = [[GamepadManager shared] connectedNames];
	_controllers.stringValue = names.count ? [names componentsJoinedByString:@"\n"]
										   : @"None. Connect a controller with a USB cable or Bluetooth.";
}

- (void)remapKey:(id)sender {
	const NSInteger row = _keys.clickedRow;
	if (row < 0 || row >= kMappableCount) {
		return;
	}
	const maxps2::PadButton b = kMappable[row];
	NSAlert *a = [[NSAlert alloc] init];
	a.messageText = [NSString stringWithFormat:@"Press a key for %s", maxps2::ButtonName(b, false)];
	a.informativeText = @"Or click Cancel.";
	[a addButtonWithTitle:@"Cancel"];
	__block int pressed = -1;
	id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
													  handler:^NSEvent *(NSEvent *e) {
														  pressed = e.keyCode;
														  [NSApp stopModalWithCode:NSModalResponseOK];
														  return nil;
													  }];
	[a runModal];
	[NSEvent removeMonitor:monitor];
	if (pressed < 0) {
		return;
	}
	auto &keys = self.s.keyboard.keys;
	for (auto it = keys.begin(); it != keys.end();) {
		it = it->second == b ? keys.erase(it) : std::next(it);
	}
	keys[pressed] = b;
	[self save];
	[_keys reloadData];
}

- (void)defaultKeys:(id)sender {
	self.s.keyboard = maxps2::DefaultKeyboardMap();
	[self save];
	[_keys reloadData];
}

// --- Saved data and storage --------------------------------------------------------------------------------------
- (void)buildSavedData {
	NSView *p = [self page:@"Saved Data"];
	NSTextField *t = MakeLabel(@"Your PS2 memory cards, PSP saves and save states are kept in Maxps2's own folder. "
							   @"Back them up to a file you can keep anywhere, and restore them later or on another "
							   @"Mac.",
							   13, NSFontWeightRegular, [NSColor labelColor]);
	t.maximumNumberOfLines = 3;
	t.lineBreakMode = NSLineBreakByWordWrapping;
	[self place:t in:p x:20 y:16 w:640 h:52];
	[self place:MakeButton(@"Back Up…", self, @selector(backup:)) in:p x:16 y:76 w:130 h:30];
	[self place:MakeButton(@"Restore…", self, @selector(restore:)) in:p x:148 y:76 w:130 h:30];
	[self place:MakeButton(@"Show in Finder", self, @selector(showData:)) in:p x:280 y:76 w:150 h:30];
	_savedInfo = MakeLabel(@"", 12, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	_savedInfo.maximumNumberOfLines = 10;
	[self place:_savedInfo in:p x:20 y:124 w:640 h:170];
	[self place:MakeButton(@"Delete Screenshots…", self, @selector(clearScreenshots:)) in:p x:16 y:300 w:190 h:30];
	[self place:MakeButton(@"Show Log", NSApp.delegate, NSSelectorFromString(@"showLog:")) in:p x:208 y:300 w:120 h:30];
	[self updateStorage];
}

- (void)updateStorage {
	const auto &d = [AppModel shared].data;
	auto size = [](const std::string &dir) { return NS(maxps2::FormatBytes(maxps2::DataFolder::FolderSize(dir))); };
	_savedInfo.stringValue = [NSString
		stringWithFormat:@"Memory cards and PSP saves: %@\nSave states: %@\nScreenshots: %@\nCovers: %@\nBackups made "
						 @"before a restore: %@\nLogs: %@\n\nMaxps2's folder: %@",
						 size(d.SavedDataDir()), size(d.StatesDir()), size(d.ScreenshotsDir()), size(d.CoversDir()),
						 size(d.BackupsDir()), size(d.LogsDir()), NS(d.Root())];
}

- (NSString *)zipData:(NSString *)dest {
	const auto &d = [AppModel shared].data;
	const int rc = RunTask(@"/usr/bin/zip", @[ @"-r", @"-q", dest, @"saved-data", @"states" ], NS(d.Root()));
	return rc == 0 ? nil : [NSString stringWithFormat:@"zip stopped with code %d.", rc];
}

- (void)backup:(id)sender {
	NSSavePanel *p = [NSSavePanel savePanel];
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.dateFormat = @"yyyy-MM-dd";
	p.nameFieldStringValue = [NSString stringWithFormat:@"Maxps2 saves %@.zip", [df stringFromDate:[NSDate date]]];
	p.allowedFileTypes = @[ @"zip" ];
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  [[NSFileManager defaultManager] removeItemAtURL:p.URL error:nil];
				  NSString *err = [self zipData:p.URL.path];
				  AppLog(@"Backup to %@: %@", p.URL.path, err ?: @"done");
				  if (err) {
					  ShowError(self.window, @"Backup didn't finish", err);
				  } else {
					  [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ p.URL ]];
				  }
			  }];
}

- (void)restore:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"zip" ];
	p.prompt = @"Restore";
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  NSAlert *a = [[NSAlert alloc] init];
				  a.messageText = @"Restore saved data from this backup?";
				  a.informativeText = @"Saves in the backup replace the ones with the same name here. Maxps2 first "
									  @"backs up your current saves into its Backups folder, so nothing is lost.";
				  [a addButtonWithTitle:@"Restore"];
				  [a addButtonWithTitle:@"Cancel"];
				  if ([a runModal] != NSAlertFirstButtonReturn) {
					  return;
				  }
				  const auto &d = [AppModel shared].data;
				  NSDateFormatter *df = [[NSDateFormatter alloc] init];
				  df.dateFormat = @"yyyy-MM-dd HH.mm.ss";
				  NSString *safety = [NS(d.BackupsDir())
					  stringByAppendingPathComponent:[NSString stringWithFormat:@"before restore %@.zip",
																			   [df stringFromDate:[NSDate date]]]];
				  NSString *err = [self zipData:safety];
				  if (err) {
					  ShowError(self.window, @"Restore stopped", [@"Couldn't back up the current saves first: "
																	 stringByAppendingString:err]);
					  return;
				  }
				  const int rc = RunTask(@"/usr/bin/unzip", @[ @"-o", @"-q", p.URL.path, @"saved-data/*", @"states/*" ],
										 NS(d.Root()));
				  AppLog(@"Restore from %@: unzip code %d", p.URL.path, rc);
				  if (rc != 0) {
					  ShowError(self.window, @"Restore didn't finish",
								[NSString stringWithFormat:@"unzip stopped with code %d. Is this a Maxps2 backup?", rc]);
				  }
				  [self updateStorage];
			  }];
}

- (void)showData:(id)sender {
	[[NSWorkspace sharedWorkspace] openFile:NS([AppModel shared].data.SavedDataDir())];
}

- (void)clearScreenshots:(id)sender {
	NSAlert *a = [[NSAlert alloc] init];
	a.messageText = @"Delete all screenshots?";
	a.informativeText = @"They're moved to the Trash.";
	[a addButtonWithTitle:@"Move to Trash"];
	[a addButtonWithTitle:@"Cancel"];
	if ([a runModal] != NSAlertFirstButtonReturn) {
		return;
	}
	NSString *dir = NS([AppModel shared].data.ScreenshotsDir());
	NSMutableArray *urls = [NSMutableArray array];
	for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
		[urls addObject:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:f]]];
	}
	[[NSWorkspace sharedWorkspace] recycleURLs:urls
							 completionHandler:^(NSDictionary *newURLs, NSError *error) {
								 [self updateStorage];
							 }];
}

// --- About -------------------------------------------------------------------------------------------------------
- (void)buildAbout {
	NSView *p = [self page:@"About"];
	AppModel *m = [AppModel shared];
	const auto &hw = m.hardware;
	NSString *res = [NSBundle mainBundle].resourcePath;
	NSString *(^commit)(NSString *) = ^NSString *(NSString *f) {
		NSString *s = [NSString stringWithContentsOfFile:[res stringByAppendingPathComponent:[@"cores/" stringByAppendingString:f]]
												encoding:NSUTF8StringEncoding
												   error:nil];
		return s.length >= 9 ? [s substringToIndex:9] : @"(not included)";
	};
	NSTextField *t = MakeLabel(@"Maxps2 " @MAXPS2_VERSION, 22, NSFontWeightBold, [NSColor labelColor]);
	[self place:t in:p x:20 y:16 w:600 h:28];
	NSString *body = [NSString
		stringWithFormat:@"Plays your own PS2 and PSP games on macOS 10.12 Sierra and later.\n\nPS2: Play! by Jean-Philip "
						 @"Desjardins and contributors (BSD 2-Clause), commit %@\nPSP: PPSSPP by Henrik Rydgård and "
						 @"contributors (GPL 2.0 or later), commit %@\nMaxps2 is free software under the GNU GPL "
						 @"version 3.\n\nThis Mac: %@\n%@, %d cores, %@ memory\n%@ (OpenGL %@)\nmacOS %@ · rated %s "
						 @"for Maxps2\n\nMaxps2 never downloads or includes games, BIOS or firmware files.",
						 commit(@"play-commit.txt"), commit(@"ppsspp-commit.txt"), NS(hw.model), NS(hw.cpu),
						 hw.physicalCores, NS(maxps2::FormatBytes(hw.memoryBytes)), NS(hw.gpu), NS(hw.glVersion),
						 NS(hw.osVersion), maxps2::TierName(maxps2::ClassifyHardware(hw))];
	NSTextField *b = MakeLabel(body, 12, NSFontWeightRegular, [NSColor secondaryLabelColor]);
	b.maximumNumberOfLines = 20;
	b.selectable = YES;
	b.lineBreakMode = NSLineBreakByWordWrapping;
	[self place:b in:p x:20 y:52 w:640 h:300];
	[self place:MakeButton(@"Licences", self, @selector(showLicenses:)) in:p x:16 y:360 w:120 h:30];
}

- (void)showLicenses:(id)sender {
	NSString *res = [NSBundle mainBundle].resourcePath;
	[[NSWorkspace sharedWorkspace] openFile:[res stringByAppendingPathComponent:@"LICENSE.txt"]];
	for (NSString *f in @[ @"cores/Play-LICENSE.txt", @"cores/PPSSPP-LICENSE.txt" ]) {
		NSString *path = [res stringByAppendingPathComponent:f];
		if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
			[[NSWorkspace sharedWorkspace] openFile:path];
		}
	}
}

- (void)showWindow:(id)sender {
	[self updateStorage];
	[_folders reloadData];
	[super showWindow:sender];
}

@end
