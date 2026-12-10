// SPDX-License-Identifier: GPL-3.0-or-later
#import "ModCenterPage.h"
#import "AppLog.h"
#import "AppModel.h"
#import "CoverArt.h"
#import "UiKit.h"

#include "maxps2/Mods.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

@implementation ModCenterPage {
	__weak NSWindow *_window;
	void (^_rebuild)(void);
}

- (instancetype)initWithWindow:(NSWindow *)window rebuild:(void (^)(void))rebuild {
	if ((self = [super init])) {
		_window = window;
		_rebuild = [rebuild copy];
	}
	return self;
}

- (std::string)pspSaveDir {
	return [AppModel shared].data.SavedDataDir() + "/PSP";
}
- (const maxps2::LibraryEntry *)game {
	return [AppModel shared].library.Find(Std(self.selectedGameId ?: @""));
}
- (std::string)gameId {
	const maxps2::LibraryEntry *e = [self game];
	return e ? maxps2::PspGameId(e->info.serial) : "";
}
- (std::string)cheatPath {
	return maxps2::PspCheatFile([self pspSaveDir], [self gameId]);
}
- (maxps2::CheatFile)loadCheats {
	std::string text;
	maxps2::ReadTextFile([self cheatPath], &text);
	return maxps2::ParseCheatFile(text);
}
- (BOOL)saveCheats:(maxps2::CheatFile)f {
	const maxps2::LibraryEntry *e = [self game];
	if (f.header.empty() && e) {
		f.header = {"_S " + e->info.serial, "_G " + e->DisplayTitle()};
	}
	maxps2::MakeDirs(maxps2::ParentDirOf([self cheatPath]));
	std::string err;
	if (!maxps2::WriteTextFileAtomic([self cheatPath], maxps2::FormatCheatFile(f), &err)) {
		ShowError(_window, @"Couldn't save the cheats", NS(err));
		return NO;
	}
	return YES;
}
// The per-game emulator options the player uses (see Presets: user overrides win).
- (BOOL)optionOn:(const char *)key {
	const auto &o = [AppModel shared].settings.gameOptionOverrides;
	auto it = o.find(Std(self.selectedGameId));
	if (it == o.end()) return NO;
	auto v = it->second.find(key);
	return v != it->second.end() && v->second == "enabled";
}
- (void)setOption:(const char *)key on:(BOOL)on {
	AppModel *m = [AppModel shared];
	auto &o = m.settings.gameOptionOverrides[Std(self.selectedGameId)];
	if (on) {
		o[key] = "enabled";
	} else {
		o.erase(key);
	}
	[m saveSettings];
}

// --- Actions ---------------------------------------------------------------------------------------------------
- (void)pickGame:(NSPopUpButton *)p {
	self.selectedGameId = p.selectedItem.representedObject;
	_rebuild();
}
- (void)cheatsSwitch:(NSButton *)b {
	[self setOption:"ppsspp_cheats" on:b.state == NSOnState];
}
- (void)texturesSwitch:(NSButton *)b {
	[self setOption:"ppsspp_texture_replacement" on:b.state == NSOnState];
}
- (void)toggleCheat:(NSButton *)b {
	maxps2::CheatFile f = [self loadCheats];
	if (b.tag >= 0 && b.tag < (NSInteger)f.cheats.size()) {
		f.cheats[b.tag].enabled = b.state == NSOnState;
		[self saveCheats:f];
	}
}
- (void)removeCheat:(NSButton *)b {
	maxps2::CheatFile f = [self loadCheats];
	if (b.tag >= 0 && b.tag < (NSInteger)f.cheats.size()) {
		f.cheats.erase(f.cheats.begin() + b.tag);
		[self saveCheats:f];
		_rebuild();
	}
}
- (void)importCheats:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"ini", @"txt", @"db" ];
	p.message = @"Choose a CWCheat file (.ini) with cheats for this game. New cheats are added switched off.";
	[p beginSheetModalForWindow:_window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) return;
				  std::string text;
				  if (!maxps2::ReadTextFile(Std(p.URL.path), &text)) {
					  ShowError(self->_window, @"Couldn't read that file", p.URL.path);
					  return;
				  }
				  maxps2::CheatFile f = [self loadCheats];
				  const int added = maxps2::MergeCheats(&f, maxps2::ParseCheatFile(text));
				  if ([self saveCheats:f]) {
					  AppLog(@"Imported %d cheats for %@", added, NS([self gameId]));
				  }
				  self->_rebuild();
			  }];
}
- (void)addCheat:(id)sender {
	NSAlert *a = [[NSAlert alloc] init];
	a.messageText = @"Add a cheat";
	a.informativeText = @"Give it a name and paste its codes, one per line (like 0x20012345 0x00000063).";
	NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 150)];
	NSTextField *name = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 124, 360, 24)];
	name.placeholderString = @"Name, e.g. Infinite Health";
	[box addSubview:name];
	NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 116)];
	sv.hasVerticalScroller = YES;
	sv.borderType = NSBezelBorder;
	NSTextView *codes = [[NSTextView alloc] initWithFrame:sv.bounds];
	codes.font = [NSFont userFixedPitchFontOfSize:12];
	codes.automaticQuoteSubstitutionEnabled = NO;
	sv.documentView = codes;
	[box addSubview:sv];
	a.accessoryView = box;
	[a addButtonWithTitle:@"Add"];
	[a addButtonWithTitle:@"Cancel"];
	[a beginSheetModalForWindow:_window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSAlertFirstButtonReturn) return;
				  maxps2::Cheat c;
				  std::string err;
				  if (!maxps2::CheatFromCodes(Std(name.stringValue), Std(codes.string), &c, &err)) {
					  ShowError(self->_window, @"That cheat wasn't added", NS(err));
					  return;
				  }
				  maxps2::CheatFile f = [self loadCheats];
				  f.cheats.push_back(c);
				  if ([self saveCheats:f]) {
					  [self setOption:"ppsspp_cheats" on:YES];
				  }
				  self->_rebuild();
			  }];
}
- (void)installTextures:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseDirectories = YES;
	p.canChooseFiles = YES;
	p.allowedFileTypes = @[ @"zip" ];
	p.message = @"Choose the texture pack: its folder (with textures.ini inside) or its .zip.";
	p.prompt = @"Install";
	[p beginSheetModalForWindow:_window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) return;
				  [self installTexturesFrom:p.URL.path];
			  }];
}
- (void)installTexturesFrom:(NSString *)src {
	NSString *dst = NS(maxps2::PspTextureDir([self pspSaveDir], [self gameId]));
	NSFileManager *fm = [NSFileManager defaultManager];
	[fm removeItemAtPath:dst error:nil];
	[fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
	BOOL ok;
	if ([src.pathExtension.lowercaseString isEqualToString:@"zip"]) {
		NSTask *t = [[NSTask alloc] init];
		t.launchPath = @"/usr/bin/ditto";
		t.arguments = @[ @"-x", @"-k", src, dst ];
		[t launch];
		[t waitUntilExit];
		ok = t.terminationStatus == 0;
	} else {
		ok = YES;
		for (NSString *name in [fm contentsOfDirectoryAtPath:src error:nil]) {
			ok &= [fm copyItemAtPath:[src stringByAppendingPathComponent:name]
							  toPath:[dst stringByAppendingPathComponent:name]
							   error:nil];
		}
	}
	if (!ok || !maxps2::HasTexturePack(Std(dst))) {
		ShowError(_window, @"That doesn't look like a PPSSPP texture pack",
				  @"A texture pack has a textures.ini file next to its pictures. Nothing was changed for the game.");
		[fm removeItemAtPath:dst error:nil];
	} else {
		[self setOption:"ppsspp_texture_replacement" on:YES];
		AppLog(@"Installed a texture pack for %@ from %@", NS([self gameId]), src.lastPathComponent);
	}
	_rebuild();
}
- (void)removeTextures:(id)sender {
	[[NSFileManager defaultManager] removeItemAtPath:NS(maxps2::PspTextureDir([self pspSaveDir], [self gameId])) error:nil];
	[self setOption:"ppsspp_texture_replacement" on:NO];
	_rebuild();
}
- (void)showTextures:(id)sender {
	NSString *d = NS(maxps2::PspTextureDir([self pspSaveDir], [self gameId]));
	[[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
	[[NSWorkspace sharedWorkspace] openFile:d];
}

// --- Layout ----------------------------------------------------------------------------------------------------
- (CGFloat)buildIn:(NSView *)doc width:(CGFloat)width status:(NSTextField *)status {
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	CGFloat y = 8;
	NSTextField *h = MakeLabel(@"Mod Center", 18, NSFontWeightSemibold, nil);
	h.frame = NSMakeRect(24, y, 400, 24);
	[doc addSubview:h];
	y += 34;
	std::vector<const maxps2::LibraryEntry *> psp;
	size_t ps2 = 0;
	for (const auto &e : m.library.Entries()) {
		if (e.info.system == maxps2::GameSystem::PSP) psp.push_back(&e);
		else ps2++;
	}
	std::sort(psp.begin(), psp.end(), [](auto *a, auto *b) { return a->DisplayTitle() < b->DisplayTitle(); });
	status.stringValue = [NSString stringWithFormat:@"%zu PSP games can use mods", psp.size()];
	NSTextField *intro = MakeLabel(@"Cheats and texture packs for your PSP games. PS2 games can't use them yet: the PS2 "
								   @"emulator (Play!) doesn't support cheats or texture packs.",
								   13, NSFontWeightRegular, ThemeColor(th.subtleText));
	intro.frame = NSMakeRect(24, y, MIN(720, width - 48), 36);
	intro.maximumNumberOfLines = 2;
	intro.lineBreakMode = NSLineBreakByWordWrapping;
	[doc addSubview:intro];
	y += 48;
	if (psp.empty()) {
		NSTextField *t = MakeLabel(@"Add a PSP game to your library to give it mods.", 14, NSFontWeightRegular, nil);
		t.frame = NSMakeRect(24, y, width - 48, 20);
		[doc addSubview:t];
		return y + 40;
	}
	if (![self game] || [self game]->info.system != maxps2::GameSystem::PSP) {
		self.selectedGameId = NS(psp.front()->id);
	}
	NSPopUpButton *pick = MakePopup(@[], self, @selector(pickGame:));
	for (const auto *e : psp) {
		[pick addItemWithTitle:[NSString stringWithFormat:@"%@  (%@)", NS(e->DisplayTitle()), NS(e->info.serial)]];
		pick.lastItem.representedObject = NS(e->id);
		if ([NS(e->id) isEqualToString:self.selectedGameId]) [pick selectItem:pick.lastItem];
	}
	pick.frame = NSMakeRect(24, y, MIN(460, width - 48), 28);
	[doc addSubview:pick];
	y += 44;

	// Cheats
	NSView *panel = MakePanel(NSMakeRect(20, y, MIN(width - 40, 760), 10), ThemeColor(th.tile), 10);
	[doc addSubview:panel];
	CGFloat py = 14;
	auto add = [&](NSView *v, CGFloat x, CGFloat w, CGFloat hgt) {
		// Panel views aren't flipped: place from the top by flipping here at the end.
		v.frame = NSMakeRect(x, py, w, hgt);
		[panel addSubview:v];
	};
	NSTextField *ch = MakeLabel(@"Cheats", 16, NSFontWeightSemibold, nil);
	add(ch, 16, 200, 22);
	NSButton *on = MakeCheckbox(@"Use cheats in this game", [self optionOn:"ppsspp_cheats"], self, @selector(cheatsSwitch:));
	add(on, 230, 260, 22);
	py += 32;
	maxps2::CheatFile f = [self loadCheats];
	if (f.cheats.empty()) {
		NSTextField *t = MakeLabel(@"No cheats yet. Add one by pasting its codes, or import a CWCheat .ini file for this game.",
								   12, NSFontWeightRegular, ThemeColor(th.subtleText));
		add(t, 16, panel.frame.size.width - 32, 18);
		py += 26;
	}
	for (size_t i = 0; i < f.cheats.size(); i++) {
		NSButton *c = MakeCheckbox(NS(f.cheats[i].name), f.cheats[i].enabled, self, @selector(toggleCheat:));
		c.tag = (NSInteger)i;
		add(c, 16, panel.frame.size.width - 140, 22);
		NSButton *rm = MakeButton(@"Remove", self, @selector(removeCheat:));
		rm.tag = (NSInteger)i;
		rm.controlSize = NSControlSizeSmall;
		add(rm, panel.frame.size.width - 110, 90, 22);
		py += 26;
	}
	py += 6;
	add(MakeButton(@"Add Cheat…", self, @selector(addCheat:)), 12, 130, 30);
	add(MakeButton(@"Import Cheat File…", self, @selector(importCheats:)), 150, 170, 30);
	py += 44;
	NSTextField *note = MakeLabel([NSString stringWithFormat:@"Cheats are kept in %@. Changes apply the next time the game starts.",
															  NS(maxps2::FileNameOf([self cheatPath]))],
								  11, NSFontWeightRegular, ThemeColor(th.subtleText));
	add(note, 16, panel.frame.size.width - 32, 16);
	py += 26;

	// Texture pack
	NSTextField *tx = MakeLabel(@"Texture pack", 16, NSFontWeightSemibold, nil);
	add(tx, 16, 200, 22);
	const BOOL have = maxps2::HasTexturePack(maxps2::PspTextureDir([self pspSaveDir], [self gameId]));
	NSButton *ton = MakeCheckbox(@"Use the texture pack", [self optionOn:"ppsspp_texture_replacement"], self,
								 @selector(texturesSwitch:));
	ton.enabled = have;
	add(ton, 230, 260, 22);
	py += 32;
	NSTextField *ts = MakeLabel(have ? @"A texture pack is installed for this game."
									 : @"No texture pack. Install one made for this game (its folder or .zip).",
								12, NSFontWeightRegular, ThemeColor(th.subtleText));
	add(ts, 16, panel.frame.size.width - 32, 18);
	py += 28;
	add(MakeButton(have ? @"Replace Texture Pack…" : @"Install Texture Pack…", self, @selector(installTextures:)), 12, 200, 30);
	if (have) {
		add(MakeButton(@"Remove", self, @selector(removeTextures:)), 218, 100, 30);
		add(MakeButton(@"Show in Finder", self, @selector(showTextures:)), 324, 140, 30);
	}
	py += 44;
	// Turn the top-down layout into the panel's bottom-up coordinates.
	NSRect pf = panel.frame;
	pf.size.height = py;
	panel.frame = pf;
	for (NSView *v in panel.subviews) {
		NSRect r = v.frame;
		r.origin.y = py - r.origin.y - r.size.height;
		v.frame = r;
	}
	(void)ps2;
	return y + py + 30;
}
@end
