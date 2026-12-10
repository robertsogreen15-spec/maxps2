// SPDX-License-Identifier: GPL-3.0-or-later
#import "GameWindowController.h"
#import "AppModel.h"
#import "CoverArt.h"
#import "PlayerWindowController.h"
#import "UiKit.h"

#include "maxps2/Storage.h"
#include "maxps2/Presets.h"
#include "maxps2/Util.h"

static NSMutableDictionary<NSString *, GameWindowController *> *Open() {
	static NSMutableDictionary *d;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		d = [NSMutableDictionary dictionary];
	});
	return d;
}

static NSArray<NSString *> *CompatibilityChoices() {
	return @[ @"Not tested", @"Plays", @"Playable with issues", @"Doesn't start" ];
}

@implementation GameWindowController {
	NSString *_gid;
	NSImageView *_cover;
	NSTextField *_titleField, *_collections, *_slotsText;
	NSPopUpButton *_preset, *_compat;
	NSButton *_favorite;
	id _observer;
}

+ (void)showGame:(NSString *)gameId {
	GameWindowController *c = Open()[gameId];
	if (!c) {
		if (![AppModel shared].library.Find(Std(gameId))) {
			return;
		}
		c = [[GameWindowController alloc] initWithGame:gameId];
		Open()[gameId] = c;
	}
	[c showWindow:nil];
}

- (maxps2::LibraryEntry *)entry {
	return [AppModel shared].library.Find(Std(_gid));
}

- (instancetype)initWithGame:(NSString *)gid {
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 760, 560)
											  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
														NSWindowStyleMaskMiniaturizable
												backing:NSBackingStoreBuffered
												  defer:NO];
	[w center];
	if ((self = [super initWithWindow:w])) {
		_gid = gid;
		w.delegate = self;
		[self build];
		__weak GameWindowController *weakSelf = self;
		_observer = [[NSNotificationCenter defaultCenter] addObserverForName:Maxps2LibraryChangedNotification
																	  object:nil
																	   queue:nil
																  usingBlock:^(NSNotification *n) {
																	  [weakSelf refresh];
																  }];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:_observer];
}

- (void)windowWillClose:(NSNotification *)notification {
	[self commitEdits];
	[Open() removeObjectForKey:_gid];
}

- (void)build {
	maxps2::LibraryEntry *e = [self entry];
	if (!e) {
		return;
	}
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	self.window.title = NS(e->DisplayTitle());
	self.window.appearance = [NSAppearance appearanceNamed:th.id == "daylight" ? NSAppearanceNameAqua
																			   : NSAppearanceNameVibrantDark];
	FlippedView *v = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 760, 560)];
	v.backgroundColor = ThemeColor(th.background);
	self.window.contentView = v;

	const NSSize cs = CoverSizeFor(e->info.system);
	const CGFloat coverW = 230, coverH = coverW * cs.height / cs.width;
	_cover = [[NSImageView alloc] initWithFrame:NSMakeRect(24, 24, coverW, MIN(coverH, 400))];
	_cover.imageScaling = NSImageScaleProportionallyUpOrDown;
	_cover.wantsLayer = YES;
	_cover.layer.cornerRadius = 10;
	_cover.layer.masksToBounds = YES;
	[v addSubview:_cover];
	NSButton *pick = MakeButton(@"Change Cover (Picture or GIF)…", self, @selector(changeCover:));
	pick.frame = NSMakeRect(20, 440, 238, 30);
	[v addSubview:pick];
	NSButton *reset = MakeButton(@"Use Generated Cover", self, @selector(resetCover:));
	reset.frame = NSMakeRect(20, 474, 238, 30);
	[v addSubview:reset];

	const CGFloat x = 280, w = 456;
	_titleField = [[NSTextField alloc] initWithFrame:NSMakeRect(x, 24, w, 32)];
	_titleField.font = [NSFont systemFontOfSize:22 weight:NSFontWeightBold];
	_titleField.placeholderString = NS(e->info.title);
	_titleField.target = self;
	_titleField.action = @selector(commitEdits);
	[v addSubview:_titleField];

	NSString *details = [NSString
		stringWithFormat:@"%s · %@ · %@\nSerial %@ · version %@\n%@ · %@\n%@\n\nPlayed %@ in %u session%@ · last %@\nAdded %@",
						 maxps2::SystemLongName(e->info.system), NS(e->info.region.empty() ? "Region unknown" : e->info.region),
						 NS(e->info.format), NS(e->info.serial.empty() ? "unknown" : e->info.serial),
						 NS(e->info.discVersion.empty() ? "-" : e->info.discVersion), NS(maxps2::FormatBytes(e->info.sizeBytes)),
						 maxps2::FileExists(e->info.path) ? @"file found" : @"FILE NOT FOUND (drive unplugged or moved?)",
						 NS(e->info.path), FormatPlayTime(e->playSeconds), e->sessions, e->sessions == 1 ? @"" : @"s",
						 FormatDate(e->lastPlayedAt), FormatDate(e->addedAt)];
	NSTextField *d = MakeLabel(details, 12, NSFontWeightRegular, ThemeColor(th.subtleText));
	d.frame = NSMakeRect(x, 62, w, 120);
	d.maximumNumberOfLines = 9;
	d.lineBreakMode = NSLineBreakByCharWrapping;
	d.selectable = YES;
	[v addSubview:d];

	CGFloat y = 192;
	auto row = [&](NSString *label) {
		NSTextField *l = MakeLabel(label, 13, NSFontWeightMedium, nil);
		l.frame = NSMakeRect(x, y + 4, 130, 18);
		[v addSubview:l];
	};
	row(@"Performance");
	NSMutableArray *presetNames = [NSMutableArray arrayWithObject:@"Automatic for this Mac"];
	for (const auto &p : maxps2::AllPresets()) {
		[presetNames addObject:NS(p.name)];
	}
	_preset = MakePopup(presetNames, self, @selector(commitEdits));
	_preset.frame = NSMakeRect(x + 130, y, w - 130, 28);
	[v addSubview:_preset];
	y += 26;
	NSTextField *presetHint = MakeLabel(@"", 11, NSFontWeightRegular, ThemeColor(th.subtleText));
	presetHint.frame = NSMakeRect(x + 132, y + 4, w - 132, 16);
	presetHint.identifier = @"presetHint";
	[v addSubview:presetHint];
	y += 30;
	row(@"Compatibility");
	_compat = MakePopup(CompatibilityChoices(), self, @selector(commitEdits));
	_compat.frame = NSMakeRect(x + 130, y, w - 130, 28);
	[v addSubview:_compat];
	y += 38;
	row(@"Collections");
	_collections = [[NSTextField alloc] initWithFrame:NSMakeRect(x + 130, y, w - 130, 24)];
	_collections.placeholderString = @"e.g. RPGs, Racing (comma separated)";
	_collections.target = self;
	_collections.action = @selector(commitEdits);
	[v addSubview:_collections];
	y += 38;
	_favorite = MakeCheckbox(@"Favourite", NO, self, @selector(commitEdits));
	_favorite.frame = NSMakeRect(x + 128, y, 200, 22);
	[v addSubview:_favorite];
	y += 34;
	row(@"Save states");
	_slotsText = MakeLabel(@"", 12, NSFontWeightRegular, ThemeColor(th.subtleText));
	_slotsText.frame = NSMakeRect(x + 130, y + 4, w - 130, 60);
	_slotsText.maximumNumberOfLines = 5;
	[v addSubview:_slotsText];

	NSButton *play = MakeButton(@"Play", self, @selector(play:));
	play.keyEquivalent = @"\r";
	play.frame = NSMakeRect(x + w - 120, 506, 124, 34);
	[v addSubview:play];
	NSButton *show = MakeButton(@"Show in Finder", self, @selector(showInFinder:));
	show.frame = NSMakeRect(x - 4, 506, 140, 34);
	[v addSubview:show];
	(void)m;
	[self refresh];
}

- (void)refresh {
	maxps2::LibraryEntry *e = [self entry];
	if (!e) {
		[self.window close];
		return;
	}
	AppModel *m = [AppModel shared];
	// GIF covers are loaded straight from the file so they animate.
	const BOOL gifCover = e->cover == maxps2::CoverSource::UserPicture &&
						  [NS(e->coverPath).pathExtension.lowercaseString isEqualToString:@"gif"];
	_cover.animates = YES;
	_cover.image = gifCover ? [[NSImage alloc] initWithContentsOfFile:NS(e->coverPath)] : CoverFor(*e);
	_titleField.stringValue = NS(e->customTitle);
	NSInteger idx = 0;
	const auto &presets = maxps2::AllPresets();
	for (size_t i = 0; i < presets.size(); i++) {
		if (presets[i].id == e->preset) {
			idx = (NSInteger)i + 1;
		}
	}
	[_preset selectItemAtIndex:idx];
	const std::string eff = [m effectivePresetFor:*e];
	const maxps2::Preset *p = maxps2::FindPreset(eff);
	for (NSView *sub in ((NSView *)self.window.contentView).subviews) {
		if ([sub.identifier isEqualToString:@"presetHint"]) {
			((NSTextField *)sub).stringValue =
				p ? [NSString stringWithFormat:@"Uses %@: %@", NS(p->name), NS(p->description)] : @"";
		}
	}
	NSUInteger ci = [CompatibilityChoices() indexOfObject:NS(e->compatibility)];
	[_compat selectItemAtIndex:ci == NSNotFound ? 0 : (NSInteger)ci];
	NSMutableArray *cols = [NSMutableArray array];
	for (const auto &c : e->collections) {
		[cols addObject:NS(c)];
	}
	_collections.stringValue = [cols componentsJoinedByString:@", "];
	_favorite.state = e->favorite ? NSOnState : NSOffState;
	NSMutableArray *slots = [NSMutableArray array];
	for (const auto &s : m.data.StateSlots(e->id)) {
		if (s.used) {
			[slots addObject:[NSString stringWithFormat:@"Slot %d: %@", s.slot + 1, FormatDate(s.savedAt)]];
		}
	}
	_slotsText.stringValue = slots.count ? [slots componentsJoinedByString:@"\n"]
										 : @"None yet. Save one from the pause menu (Esc) while playing.";
}

- (void)commitEdits {
	maxps2::LibraryEntry *e = [self entry];
	if (!e) {
		return;
	}
	e->customTitle = maxps2::Trim(Std(_titleField.stringValue));
	const NSInteger pi = _preset.indexOfSelectedItem;
	e->preset = pi <= 0 ? "default" : maxps2::AllPresets()[(size_t)pi - 1].id;
	e->compatibility = Std(_compat.titleOfSelectedItem ?: @"Not tested");
	e->favorite = _favorite.state == NSOnState;
	e->collections.clear();
	for (NSString *c in [_collections.stringValue componentsSeparatedByString:@","]) {
		const std::string t = maxps2::Trim(Std(c));
		if (!t.empty()) {
			e->collections.push_back(t);
		}
	}
	self.window.title = NS(e->DisplayTitle());
	[[AppModel shared] saveLibrary];
}

- (void)changeCover:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = [NSImage imageTypes];
	p.prompt = @"Use Picture";
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  maxps2::LibraryEntry *e = [self entry];
				  if (r != NSModalResponseOK || !e) {
					  return;
				  }
				  NSString *err = nil;
				  if (!SetUserCover(*e, p.URL.path, &err)) {
					  ShowError(self.window, @"Couldn't use that picture", err);
					  return;
				  }
				  [[AppModel shared] saveLibrary];
			  }];
}

- (void)resetCover:(id)sender {
	if (maxps2::LibraryEntry *e = [self entry]) {
		ResetCover(*e);
		[[AppModel shared] saveLibrary];
	}
}

- (void)play:(id)sender {
	[self commitEdits];
	NSString *err = nil;
	if (![PlayerWindowController playGame:_gid error:&err]) {
		ShowError(self.window, @"Can't start the game", err);
	} else {
		[self.window close];
	}
}

- (void)showInFinder:(id)sender {
	if (maxps2::LibraryEntry *e = [self entry]) {
		[[NSWorkspace sharedWorkspace] selectFile:NS(e->info.path) inFileViewerRootedAtPath:@""];
	}
}

@end
