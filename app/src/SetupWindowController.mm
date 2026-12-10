// SPDX-License-Identifier: GPL-3.0-or-later
#import "SetupWindowController.h"
#import "AppModel.h"
#import "Sounds.h"
#import "UiKit.h"

#include "maxps2/Presets.h"
#include "maxps2/Util.h"

@implementation SetupWindowController {
	void (^_done)(NSArray<NSString *> *);
	int _step;
	FlippedView *_page;
	NSTextField *_name;
	NSPopUpButton *_theme;
	NSMutableArray<NSString *> *_folders;
	NSTextField *_folderList;
}

- (instancetype)initWithCompletion:(void (^)(NSArray<NSString *> *))done {
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 440)
											  styleMask:NSWindowStyleMaskTitled
												backing:NSBackingStoreBuffered
												  defer:NO];
	w.title = @"Welcome to Maxps2";
	[w center];
	if ((self = [super initWithWindow:w])) {
		_done = [done copy];
		_folders = [NSMutableArray array];
		[self showStep:0];
	}
	return self;
}

- (void)showStep:(int)step {
	_step = step;
	const auto &th = CurrentTheme();
	_page = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 640, 440)];
	_page.backgroundColor = ThemeColor(th.background);
	self.window.contentView = _page;
	self.window.appearance = [NSAppearance appearanceNamed:th.id == "daylight" ? NSAppearanceNameAqua
																			   : NSAppearanceNameVibrantDark];
	auto title = [&](NSString *t, NSString *sub) {
		NSTextField *l = MakeLabel(t, 28, NSFontWeightBold, nil);
		l.frame = NSMakeRect(40, 40, 560, 36);
		[_page addSubview:l];
		NSTextField *s = MakeLabel(sub, 14, NSFontWeightRegular, ThemeColor(th.subtleText));
		s.frame = NSMakeRect(40, 84, 560, 60);
		s.maximumNumberOfLines = 3;
		s.lineBreakMode = NSLineBreakByWordWrapping;
		[_page addSubview:s];
	};
	NSButton *next = MakeButton(step == 2 ? @"Start Playing" : @"Continue", self, @selector(next:));
	next.keyEquivalent = @"\r";
	next.frame = NSMakeRect(480, 380, 130, 34);
	[_page addSubview:next];
	if (step > 0) {
		NSButton *back = MakeButton(@"Back", self, @selector(back:));
		back.frame = NSMakeRect(360, 380, 110, 34);
		[_page addSubview:back];
	}
	AppModel *m = [AppModel shared];
	if (step == 0) {
		title(@"Welcome to Maxps2", @"Play your PS2 and PSP games on this Mac. First, what should Maxps2 call you?");
		_name = [[NSTextField alloc] initWithFrame:NSMakeRect(40, 160, 320, 28)];
		_name.placeholderString = @"Your name";
		_name.stringValue = NS(m.settings.profileName);
		[_page addSubview:_name];
		NSButton *pic = MakeButton(@"Choose a Profile Picture…", self, @selector(choosePicture:));
		pic.frame = NSMakeRect(36, 200, 240, 32);
		[_page addSubview:pic];
		const auto &hw = m.hardware;
		NSTextField *mac = MakeLabel([NSString stringWithFormat:@"This Mac: %@ · %@ · macOS %@ · rated %s",
																NS(hw.model), NS(hw.gpu), NS(hw.osVersion),
																maxps2::TierName(maxps2::ClassifyHardware(hw))],
									 11, NSFontWeightRegular, ThemeColor(th.subtleText));
		mac.frame = NSMakeRect(40, 340, 560, 16);
		[_page addSubview:mac];
	} else if (step == 1) {
		title(@"Pick a look", @"You can change this any time in Settings.");
		NSMutableArray *names = [NSMutableArray array];
		NSInteger sel = 0, i = 0;
		for (const auto &t : maxps2::BuiltInThemes()) {
			[names addObject:NS(t.name)];
			if (t.id == m.settings.theme) {
				sel = i;
			}
			i++;
		}
		_theme = MakePopup(names, self, @selector(themeChanged:));
		[_theme selectItemAtIndex:sel];
		_theme.frame = NSMakeRect(40, 160, 240, 28);
		[_page addSubview:_theme];
		CGFloat x = 40;
		for (const auto &t : maxps2::BuiltInThemes()) {
			NSView *sw = MakePanel(NSMakeRect(x, 210, 100, 64), ThemeColor(t.background), 8);
			NSView *acc = MakePanel(NSMakeRect(10, 10, 80, 14), ThemeColor(t.accent), 4);
			[sw addSubview:acc];
			[_page addSubview:sw];
			x += 112;
		}
	} else {
		title(@"Where are your games?",
			  @"Choose the folders or USB drives with your PS2 and PSP game files (.iso, .cso, .bin, .pbp). Maxps2 "
			  @"leaves the files where they are. You need to own the games you play.");
		NSButton *add = MakeButton(@"Add a Folder or Drive…", self, @selector(addFolder:));
		add.frame = NSMakeRect(36, 160, 240, 32);
		[_page addSubview:add];
		_folderList = MakeLabel(@"", 12, NSFontWeightRegular, ThemeColor(th.subtleText));
		_folderList.frame = NSMakeRect(40, 204, 560, 120);
		_folderList.maximumNumberOfLines = 7;
		[_page addSubview:_folderList];
		[self updateFolders];
	}
}

- (void)updateFolders {
	_folderList.stringValue = _folders.count ? [_folders componentsJoinedByString:@"\n"]
											 : @"No folders yet. You can also add them later from the home screen.";
}

- (void)choosePicture:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = [NSImage imageTypes];
	if ([p runModal] == NSModalResponseOK) {
		[[AppModel shared] setProfilePictureFrom:p.URL.path];
	}
}

- (void)themeChanged:(NSPopUpButton *)p {
	[AppModel shared].settings.theme = maxps2::BuiltInThemes()[(size_t)p.indexOfSelectedItem].id;
	PlayUiSound(@"select");
	[self showStep:1];
}

- (void)addFolder:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseDirectories = YES;
	p.canChooseFiles = NO;
	p.allowsMultipleSelection = YES;
	if ([p runModal] == NSModalResponseOK) {
		for (NSURL *u in p.URLs) {
			if (![_folders containsObject:u.path]) {
				[_folders addObject:u.path];
			}
		}
		[self updateFolders];
	}
}

- (void)back:(id)sender {
	PlayUiSound(@"back");
	[self showStep:_step - 1];
}

- (void)next:(id)sender {
	AppModel *m = [AppModel shared];
	PlayUiSound(@"select");
	if (_step == 0) {
		m.settings.profileName = maxps2::Trim(Std(_name.stringValue));
	}
	if (_step < 2) {
		[self showStep:_step + 1];
		return;
	}
	for (NSString *f in _folders) {
		m.settings.gameFolders.push_back(Std(f));
	}
	m.settings.setupDone = true;
	[m saveSettings];
	[self.window orderOut:nil];
	if (_done) {
		_done(_folders);
	}
}

@end
