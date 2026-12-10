// SPDX-License-Identifier: GPL-3.0-or-later
#import "DashboardWindowController.h"
#import "AppLog.h"
#import "AppModel.h"
#import "CoverArt.h"
#import "Tiles.h"
#import "Pictures.h"
#import "AvatarView.h"
#import "EntertainmentPage.h"
#import "ModCenterPage.h"
#import "GameWindowController.h"
#import "PlayerWindowController.h"
#import "Sounds.h"
#import "UiKit.h"

#include "maxps2/Storage.h"
#include "maxps2/Milestones.h"
#include "maxps2/AvatarPose.h"
#include "maxps2/Gltf.h"
#include "maxps2/Util.h"

#include <algorithm>

typedef NS_ENUM(NSInteger, Page) {
	PageHome,
	PageAll,
	PagePS2,
	PagePSP,
	PageFavorites,
	PageRecent,
	PageEntertainment,
	PageMods,
	PageCollection,
	PageMilestones
};

// A sidebar entry. Keeps its plain name (the drawn title has padding and colour), its picture slot and an
// optional picture of the user's.
@interface NavButton : NSButton
@property(nonatomic, copy) NSString *baseTitle, *slot;
@property(nonatomic, strong) PictureView *icon;
@end
@implementation NavButton
@end

// ---------------------------------------------------------------------------------------------------------------
@implementation DashboardWindowController {
	FlippedView *_root, *_sidebar, *_content;
	NSScrollView *_scroll;
	NSSearchField *_search;
	NSPopUpButton *_sort;
	NSImageView *_avatar;
	NSTextField *_hello, *_clock, *_status;
	NSTimer *_clockTimer;
	Page _page;
	NSString *_collection;
	NSMutableArray<NavButton *> *_navButtons;
	id _libObserver, _settingsObserver, _mountObserver;
	PictureView *_background, *_profilePicture;
	AvatarView *_avatar3d;
	NSPopUpButton *_avatarAnim;
	EntertainmentPage *_entertainment;
	ModCenterPage *_mods;
}

- (instancetype)init {
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 760)
											  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
														NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
												backing:NSBackingStoreBuffered
												  defer:NO];
	w.title = @"Maxps2";
	w.contentMinSize = NSMakeSize(900, 600);
	w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
	w.frameAutosaveName = @"Maxps2Dashboard";
	if (![w setFrameUsingName:@"Maxps2Dashboard"]) {
		[w center];
	}
	if ((self = [super initWithWindow:w])) {
		w.delegate = self;
		_navButtons = [NSMutableArray array];
		_page = [AppModel shared].settings.dashboard == "classic" ? PageAll : PageHome;
		__weak DashboardWindowController *weakPages = self;
		_entertainment = [[EntertainmentPage alloc] initWithWindow:w
														   rebuild:^{
															   [weakPages rebuildIfShowing:PageEntertainment];
														   }];
		_mods = [[ModCenterPage alloc] initWithWindow:w
											  rebuild:^{
												  [weakPages rebuildIfShowing:PageMods];
											  }];
		[self buildChrome];
		__weak DashboardWindowController *weakSelf = self;
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		_libObserver = [nc addObserverForName:Maxps2LibraryChangedNotification
									   object:nil
										queue:nil
								   usingBlock:^(NSNotification *n) {
									   [weakSelf rebuild];
								   }];
		_settingsObserver = [nc addObserverForName:Maxps2SettingsChangedNotification
											object:nil
											 queue:nil
										usingBlock:^(NSNotification *n) {
											[weakSelf buildChrome];
										}];
		_mountObserver = [[NSWorkspace sharedWorkspace].notificationCenter
			addObserverForName:NSWorkspaceDidMountNotification
						object:nil
						 queue:nil
					usingBlock:^(NSNotification *n) {
						NSURL *url = n.userInfo[NSWorkspaceVolumeURLKey];
						[weakSelf volumeMounted:url.path];
					}];
		_clockTimer = [NSTimer scheduledTimerWithTimeInterval:15
													  repeats:YES
														block:^(NSTimer *t) {
															[weakSelf updateClock];
														}];
	}
	return self;
}

- (void)dealloc {
	[[NSNotificationCenter defaultCenter] removeObserver:_libObserver];
	[[NSNotificationCenter defaultCenter] removeObserver:_settingsObserver];
	[[NSWorkspace sharedWorkspace].notificationCenter removeObserver:_mountObserver];
}

- (void)buildChrome {
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	NSRect bounds = ((NSView *)self.window.contentView).bounds;
	_root = [[FlippedView alloc] initWithFrame:bounds];
	_root.backgroundColor = ThemeColor(th.background);
	_root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.window.contentView = _root;
	// The user's background picture or GIF, behind everything, darkened by the "dim" setting.
	NSString *bg = [AppModel shared].safeMode ? nil : PicturePathForSlot(@"background");
	_background = nil;
	if (bg) {
		_background = [[PictureView alloc] initWithFrame:bounds];
		_background.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		_background.path = bg;
		_background.alphaValueForPicture = 1.0 - m.settings.backgroundDim;
		[_root addSubview:_background];
	}
	NSColor *panelColor = bg ? [ThemeColor(th.panel) colorWithAlphaComponent:0.82] : ThemeColor(th.panel);
	self.window.appearance = [NSAppearance appearanceNamed:th.id == "daylight" ? NSAppearanceNameAqua
																			   : NSAppearanceNameVibrantDark];

	// Top bar
	FlippedView *top = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, bounds.size.width, 72)];
	top.backgroundColor = panelColor;
	top.autoresizingMask = NSViewWidthSizable;
	[_root addSubview:top];
	_avatar = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 14, 44, 44)];
	_avatar.image = [m profilePicture];
	_avatar.imageScaling = NSImageScaleProportionallyUpOrDown;
	_avatar.wantsLayer = YES;
	_avatar.layer.cornerRadius = 22;
	_avatar.layer.masksToBounds = YES;
	[top addSubview:_avatar];
	NSString *own = PicturePathForSlot(@"profile");
	_profilePicture = nil;
	if (own) {
		_avatar.hidden = YES;
		_profilePicture = [[PictureView alloc] initWithFrame:_avatar.frame];
		_profilePicture.cornerRadius = 22;
		_profilePicture.path = own;
		[top addSubview:_profilePicture];
	}
	__weak DashboardWindowController *weakChrome = self;
	void (^chromeChanged)(void) = ^{
		[weakChrome buildChrome];
	};
	NSMenu *pm = [[NSMenu alloc] init];
	AddPictureMenuItems(pm, @"profile", self.window, chromeChanged);
	_avatar.menu = pm;
	top.menu = pm;
	NSString *name = NS(m.settings.profileName);
	_hello = MakeLabel(name.length ? [NSString stringWithFormat:@"Hi, %@", name] : @"Welcome to Maxps2", 18,
					   NSFontWeightSemibold, nil);
	_hello.frame = NSMakeRect(76, 14, 400, 24);
	[top addSubview:_hello];
	auto ms = maxps2::ComputeMilestones(m.library);
	int earned = 0;
	for (const auto &x : ms) {
		earned += x.earned;
	}
	NSTextField *sub = MakeLabel([NSString stringWithFormat:@"%zu games · %d of %zu milestones",
															 m.library.Entries().size(), earned, ms.size()],
								 12, NSFontWeightRegular, ThemeColor(th.subtleText));
	sub.frame = NSMakeRect(76, 40, 400, 18);
	[top addSubview:sub];
	_clock = MakeLabel(@"", 22, NSFontWeightLight, nil);
	_clock.alignment = NSTextAlignmentRight;
	_clock.frame = NSMakeRect(bounds.size.width - 360, 22, 120, 28);
	_clock.autoresizingMask = NSViewMinXMargin;
	[top addSubview:_clock];
	NSButton *add = MakeButton(@"Add Games…", self, @selector(addGamesFolder:));
	add.frame = NSMakeRect(bounds.size.width - 230, 21, 120, 30);
	add.autoresizingMask = NSViewMinXMargin;
	[top addSubview:add];
	NSButton *gear = MakeButton(@"Settings", NSApp.delegate, NSSelectorFromString(@"showSettings:"));
	gear.frame = NSMakeRect(bounds.size.width - 106, 21, 90, 30);
	gear.autoresizingMask = NSViewMinXMargin;
	[top addSubview:gear];

	// Sidebar
	_sidebar = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 72, 200, bounds.size.height - 72)];
	_sidebar.backgroundColor = panelColor;
	_sidebar.autoresizingMask = NSViewHeightSizable;
	[_root addSubview:_sidebar];
	[_navButtons removeAllObjects];
	NSArray *pages = @[
		@"Home", @"All Games", @"PlayStation 2", @"PSP", @"Favourites", @"Recently Played", @"Entertainment",
		@"Mod Center"
	];
	CGFloat y = 16;
	for (NSUInteger i = 0; i < pages.count; i++) {
		NSButton *b = [self navButton:pages[i] tag:(NSInteger)i y:y];
		[_sidebar addSubview:b];
		y += 38;
	}
	auto cols = m.library.Collections();
	if (!cols.empty()) {
		NSTextField *h = MakeLabel(@"COLLECTIONS", 11, NSFontWeightBold, ThemeColor(th.subtleText));
		h.frame = NSMakeRect(20, y + 10, 160, 16);
		[_sidebar addSubview:h];
		y += 32;
		for (const auto &c : cols) {
			NSButton *b = [self navButton:NS(c) tag:PageCollection y:y];
			b.identifier = NS(c);
			[_sidebar addSubview:b];
			y += 34;
		}
	}
	NSButton *mb = [self navButton:@"Milestones" tag:PageMilestones y:y + 12];
	[_sidebar addSubview:mb];
	NSMenu *sideMenu = [[NSMenu alloc] init];
	AddPictureMenuItems(sideMenu, @"background", self.window, chromeChanged);
	for (NSMenuItem *i in sideMenu.itemArray) {
		i.title = [i.title stringByReplacingOccurrencesOfString:@"Picture" withString:@"Background"];
	}
	_sidebar.menu = sideMenu;

	// Content header (search, sort) and scroll area
	_content = [[FlippedView alloc] initWithFrame:NSMakeRect(200, 72, bounds.size.width - 200, bounds.size.height - 72)];
	_content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	_content.menu = sideMenu; // Right-click on empty space: change the background
	[_root addSubview:_content];
	_search = [[NSSearchField alloc] initWithFrame:NSMakeRect(24, 16, 280, 28)];
	_search.placeholderString = @"Search titles and serials";
	_search.delegate = self;
	[_content addSubview:_search];
	_sort = MakePopup(@[ @"Title", @"Recently played", @"Recently added", @"Most played", @"System" ], self,
					  @selector(rebuild));
	_sort.frame = NSMakeRect(316, 16, 170, 28);
	[_content addSubview:_sort];
	_status = MakeLabel(@"", 12, NSFontWeightRegular, ThemeColor(th.subtleText));
	_status.frame = NSMakeRect(500, 22, _content.bounds.size.width - 520, 18);
	_status.autoresizingMask = NSViewWidthSizable;
	[_content addSubview:_status];
	_scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 56, _content.bounds.size.width,
															 _content.bounds.size.height - 56)];
	_scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	_scroll.hasVerticalScroller = YES;
	_scroll.drawsBackground = NO;
	_scroll.autohidesScrollers = YES;
	[_content addSubview:_scroll];
	[self updateClock];
	[self rebuild];
}

- (NSButton *)navButton:(NSString *)title tag:(NSInteger)tag y:(CGFloat)y {
	NavButton *b = [[NavButton alloc] initWithFrame:NSMakeRect(12, y, 176, 32)];
	b.title = title;
	b.target = self;
	b.action = @selector(navigate:);
	b.baseTitle = title;
	b.slot = [@"nav:" stringByAppendingString:title];
	b.bordered = NO;
	b.alignment = NSTextAlignmentLeft;
	b.tag = tag;
	b.wantsLayer = YES;
	b.layer.cornerRadius = 8;
	NSString *pic = PicturePathForSlot(b.slot);
	if (pic) {
		b.icon = [[PictureView alloc] initWithFrame:NSMakeRect(8, 5, 22, 22)];
		b.icon.cornerRadius = 5;
		b.icon.path = pic;
		[b addSubview:b.icon];
	}
	__weak DashboardWindowController *weakSelf = self;
	NSMenu *menu = [[NSMenu alloc] init];
	AddPictureMenuItems(menu, b.slot, self.window, ^{
		[weakSelf buildChrome];
	});
	b.menu = menu;
	[_navButtons addObject:b];
	return b;
}

- (void)showPageNamed:(NSString *)name {
	NSDictionary *pages = @{@"home" : @(PageHome), @"entertainment" : @(PageEntertainment), @"mods" : @(PageMods), @"games" : @(PageAll)};
	_page = (Page)[pages[name] integerValue];
	[self rebuild];
}

- (void)rebuildIfShowing:(Page)page {
	if (_page == page) {
		[self rebuild];
	}
}

- (void)navigate:(NSButton *)sender {
	_page = (Page)sender.tag;
	_collection = sender.tag == PageCollection ? sender.identifier : nil;
	PlayUiSound(@"select");
	[self rebuild];
}

- (void)updateClock {
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.timeStyle = NSDateFormatterShortStyle;
	_clock.stringValue = [df stringFromDate:[NSDate date]];
}

- (void)controlTextDidChange:(NSNotification *)obj {
	if (_page == PageHome || _page == PageMilestones || _page == PageMods) {
		_page = PageAll;
	}
	[self rebuild];
}

- (void)rebuild {
	if (!_scroll) {
		return;
	}
	const auto &th = CurrentTheme();
	for (NavButton *b in _navButtons) {
		const BOOL on = b.tag == _page && (_page != PageCollection || [b.identifier isEqualToString:_collection]);
		b.layer.backgroundColor = on ? ThemeColor(th.tile).CGColor : [NSColor clearColor].CGColor;
		// Always built from the plain name: 0.1.0 padded the already-padded title, so items crept right.
		b.attributedTitle = [[NSAttributedString alloc]
			initWithString:[(b.icon ? @"          " : @"   ") stringByAppendingString:b.baseTitle]
				attributes:@{
					NSForegroundColorAttributeName : on ? ThemeColor(th.accent) : ThemeColor(th.text),
					NSFontAttributeName : [NSFont systemFontOfSize:14 weight:on ? NSFontWeightSemibold : NSFontWeightRegular]
				}];
	}
	const BOOL grid = _page != PageHome && _page != PageMilestones && _page != PageEntertainment && _page != PageMods;
	_search.hidden = !grid && _page != PageEntertainment && _search.stringValue.length == 0;
	_search.placeholderString = _page == PageEntertainment ? @"Search your movies" : @"Search titles and serials";
	_sort.hidden = !grid;
	const CGFloat width = _scroll.contentSize.width;
	FlippedView *doc = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, width, 100)];
	CGFloat height = 0;
	if (_page == PageHome) {
		height = [self buildHome:doc width:width];
	} else if (_page == PageMilestones) {
		height = [self buildMilestones:doc width:width];
	} else if (_page == PageEntertainment) {
		height = [_entertainment buildIn:doc width:width status:_status search:_search.stringValue];
	} else if (_page == PageMods) {
		height = [_mods buildIn:doc width:width status:_status];
	} else {
		height = [self buildGrid:doc width:width];
	}
	doc.frame = NSMakeRect(0, 0, width, MAX(height, _scroll.contentSize.height));
	doc.autoresizingMask = NSViewWidthSizable;
	_scroll.documentView = doc;
	UpdateHomeMusic(self.window.isVisible && [PlayerWindowController current] == nil);
	[_avatar3d pause:_page != PageHome || !self.window.isVisible];
}

- (void)windowDidResize:(NSNotification *)notification {
	[self rebuild];
}

- (NSMenu *)menuForGame:(NSString *)gid {
	NSMenu *menu = [[NSMenu alloc] init];
	NSMenuItem *play = [menu addItemWithTitle:@"Play" action:@selector(menuPlay:) keyEquivalent:@""];
	NSMenuItem *info = [menu addItemWithTitle:@"Game Info…" action:@selector(menuInfo:) keyEquivalent:@""];
	NSMenuItem *fav = [menu addItemWithTitle:@"Favourite" action:@selector(menuFavorite:) keyEquivalent:@""];
	NSMenuItem *show = [menu addItemWithTitle:@"Show in Finder" action:@selector(menuShow:) keyEquivalent:@""];
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *cover = [menu addItemWithTitle:@"Change Cover Picture or GIF…" action:@selector(menuCover:) keyEquivalent:@""];
	cover.target = self;
	cover.representedObject = gid;
	const maxps2::LibraryEntry *ce = [AppModel shared].library.Find(Std(gid));
	if (ce && ce->cover == maxps2::CoverSource::UserPicture) {
		NSMenuItem *reset = [menu addItemWithTitle:@"Use Generated Cover" action:@selector(menuCoverReset:) keyEquivalent:@""];
		reset.target = self;
		reset.representedObject = gid;
	}
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *rm = [menu addItemWithTitle:@"Remove from Library" action:@selector(menuRemove:) keyEquivalent:@""];
	for (NSMenuItem *i in @[ play, info, fav, show, rm ]) {
		i.target = self;
		i.representedObject = gid;
	}
	const maxps2::LibraryEntry *e = [AppModel shared].library.Find(Std(gid));
	fav.state = e && e->favorite ? NSOnState : NSOffState;
	return menu;
}

- (TileView *)tileForEntry:(const maxps2::LibraryEntry &)e frame:(NSRect)frame missing:(BOOL)missing {
	TileView *t = [[TileView alloc] initWithFrame:frame];
	t.image = CoverFor(e);
	t.title = NS(e.DisplayTitle());
	t.subtitle = missing ? @"File not found (drive unplugged?)"
						 : (e.sessions ? FormatPlayTime(e.playSeconds) : NS(e.info.serial));
	t.badge = e.info.system == maxps2::GameSystem::PS2 ? @"PS2" : @"PSP";
	t.dimmed = missing;
	NSString *gid = NS(e.id);
	__weak DashboardWindowController *weakSelf = self;
	t.onClick = ^{
		[GameWindowController showGame:gid];
	};
	t.onDoubleClick = ^{
		[weakSelf playGameWithId:gid];
	};
	t.contextMenu = [self menuForGame:gid];
	if (e.cover == maxps2::CoverSource::UserPicture && IsAnimatedPicture(NS(e.coverPath))) {
		t.picturePath = NS(e.coverPath); // GIF covers move
	}
	return t;
}

- (CGFloat)addSectionTitle:(NSString *)title to:(NSView *)doc y:(CGFloat)y {
	NSTextField *l = MakeLabel(title, 18, NSFontWeightSemibold, nil);
	l.frame = NSMakeRect(24, y, 600, 24);
	[doc addSubview:l];
	return y + 34;
}

// The user's 3D avatar, made once and moved onto each rebuilt page.
- (CGFloat)placeAvatarIn:(NSView *)doc x:(CGFloat)x width:(CGFloat)w {
	AppModel *m = [AppModel shared];
	if (!m.settings.showAvatar) {
		return 0;
	}
	if (!_avatar3d) {
		_avatar3d = [[AvatarView alloc] initWithFrame:NSMakeRect(0, 0, w, 420)];
		NSString *err = nil;
		if (![_avatar3d loadAvatar:&err]) {
			AppLog(@"Avatar not shown: %@", err);
		}
		_avatarAnim = MakePopup(@[], self, @selector(avatarAnimationChanged:));
		for (const auto &a : maxps2::AvatarAnimations()) {
			[_avatarAnim addItemWithTitle:NS(a)];
		}
		[_avatarAnim selectItemWithTitle:NS(m.settings.avatarAnimation)];
	}
	[_avatar3d removeFromSuperview];
	[_avatarAnim removeFromSuperview];
	_avatar3d.frame = NSMakeRect(x, 0, w, 420);
	NSMenu *menu = [[NSMenu alloc] init];
	NSMenuItem *pick = [menu addItemWithTitle:@"Choose Avatar File (.glb)…" action:@selector(chooseAvatar:) keyEquivalent:@""];
	pick.target = self;
	if (!m.settings.avatarFile.empty()) {
		NSMenuItem *def = [menu addItemWithTitle:@"Use the Built-in Avatar" action:@selector(defaultAvatar:) keyEquivalent:@""];
		def.target = self;
	}
	NSMenuItem *hide = [menu addItemWithTitle:@"Hide Avatar" action:@selector(hideAvatar:) keyEquivalent:@""];
	hide.target = self;
	_avatar3d.menu = menu;
	[doc addSubview:_avatar3d];
	_avatarAnim.frame = NSMakeRect(x + (w - 160) / 2, 424, 160, 26);
	[doc addSubview:_avatarAnim];
	return 460;
}
- (void)avatarAnimationChanged:(NSPopUpButton *)p {
	AppModel *m = [AppModel shared];
	m.settings.avatarAnimation = Std(p.titleOfSelectedItem);
	_avatar3d.animation = p.titleOfSelectedItem;
	[m saveSettingsQuietly];
}
- (void)chooseAvatar:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"glb" ];
	p.message = @"Choose an avatar saved as a .glb file (for example from 360sona).";
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) return;
				  [self useAvatarFile:p.URL.path];
			  }];
}
- (void)useAvatarFile:(NSString *)src {
	AppModel *m = [AppModel shared];
	NSString *dst = [NS(m.data.PicturesDir()) stringByAppendingPathComponent:@"avatar.glb"];
	NSString *tmp = [dst stringByAppendingString:@".new"];
	[[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
	[[NSFileManager defaultManager] copyItemAtPath:src toPath:tmp error:nil];
	maxps2::GltfModel test;
	std::string err;
	if (!maxps2::LoadGlb(Std(tmp), &test, &err)) {
		[[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
		ShowError(self.window, @"Maxps2 can't use that avatar", NS(err));
		return;
	}
	[[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
	[[NSFileManager defaultManager] moveItemAtPath:tmp toPath:dst error:nil];
	m.settings.avatarFile = Std(dst);
	m.settings.showAvatar = true;
	[m saveSettings];
	[self reloadAvatar];
}
- (void)defaultAvatar:(id)sender {
	AppModel *m = [AppModel shared];
	m.settings.avatarFile.clear();
	[m saveSettings];
	[self reloadAvatar];
}
- (void)hideAvatar:(id)sender {
	AppModel *m = [AppModel shared];
	m.settings.showAvatar = false;
	[m saveSettings];
	[self reloadAvatar];
}
- (void)reloadAvatar {
	[_avatar3d removeFromSuperview];
	[_avatarAnim removeFromSuperview];
	_avatar3d = nil;
	_avatarAnim = nil;
	[self rebuild];
}

- (CGFloat)buildHome:(NSView *)doc width:(CGFloat)fullWidth {
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	auto &lib = m.library;
	CGFloat y = 8;
	// The avatar stands on the right, Xbox-dashboard style; the rest of Home uses the space to its left.
	const BOOL avatar = m.settings.showAvatar && !m.safeMode && fullWidth >= 760;
	const CGFloat avatarW = 280;
	const CGFloat width = avatar ? fullWidth - avatarW - 10 : fullWidth;
	const CGFloat avatarH = avatar ? [self placeAvatarIn:doc x:fullWidth - avatarW - 10 width:avatarW] : 0;
	if (!avatar) {
		[_avatar3d removeFromSuperview];
		[_avatarAnim removeFromSuperview];
	}
	auto recent = lib.RecentlyPlayed(7);
	_status.stringValue = @"";
	if (lib.Entries().empty()) {
		y = [self addSectionTitle:@"Let's add your games" to:doc y:y];
		NSTextField *t = MakeLabel(@"Maxps2 plays the PS2 and PSP games you already own. Point it at the folder or "
								   @"USB drive where your game files (.iso, .cso, .bin, .pbp) are. Maxps2 only "
								   @"remembers where they are; it never copies or changes them.",
								   14, NSFontWeightRegular, ThemeColor(th.subtleText));
		t.frame = NSMakeRect(24, y, MIN(640, width - 48), 60);
		t.maximumNumberOfLines = 3;
		t.lineBreakMode = NSLineBreakByWordWrapping;
		[doc addSubview:t];
		y += 72;
	}
	// Continue playing: the last game, big.
	if (!recent.empty()) {
		y = [self addSectionTitle:@"Continue playing" to:doc y:y];
		const auto *e = recent.front();
		const BOOL missing = !maxps2::FileExists(e->info.path);
		TileView *hero = [self tileForEntry:*e frame:NSMakeRect(20, y, 220, 300) missing:missing];
		[doc addSubview:hero];
		NSTextField *title = MakeLabel(NS(e->DisplayTitle()), 26, NSFontWeightBold, nil);
		title.frame = NSMakeRect(264, y + 20, width - 290, 34);
		[doc addSubview:title];
		NSTextField *info = MakeLabel(
			[NSString stringWithFormat:@"%s · %@ played · last played %@", maxps2::SystemLongName(e->info.system),
									   FormatPlayTime(e->playSeconds), FormatDate(e->lastPlayedAt)],
			13, NSFontWeightRegular, ThemeColor(th.subtleText));
		info.frame = NSMakeRect(264, y + 60, width - 290, 18);
		[doc addSubview:info];
		NSButton *play = MakeButton(@"Play", self, @selector(playButton:));
		play.identifier = NS(e->id);
		play.frame = NSMakeRect(260, y + 92, 120, 34);
		play.keyEquivalent = @"\r";
		[doc addSubview:play];
		NSButton *more = MakeButton(@"Game Info", self, @selector(infoButton:));
		more.identifier = NS(e->id);
		more.frame = NSMakeRect(388, y + 92, 120, 34);
		[doc addSubview:more];
		y += 320;
	}
	if (recent.size() > 1) {
		y = [self addSectionTitle:@"Recently played" to:doc y:y];
		CGFloat x = 20;
		for (size_t i = 1; i < recent.size() && x + 150 < width; i++) {
			[doc addSubview:[self tileForEntry:*recent[i]
										 frame:NSMakeRect(x, y, 150, 250)
									   missing:!maxps2::FileExists(recent[i]->info.path)]];
			x += 160;
		}
		y += 266;
	}
	// Shortcut tiles
	y = [self addSectionTitle:@"Your Maxps2" to:doc y:y];
	size_t ps2 = 0, psp = 0;
	for (const auto &e : lib.Entries()) {
		ps2 += e.info.system == maxps2::GameSystem::PS2;
		psp += e.info.system == maxps2::GameSystem::PSP;
	}
	auto ms = maxps2::ComputeMilestones(lib);
	int earned = 0;
	for (const auto &x : ms) {
		earned += x.earned;
	}
	struct Shortcut {
		NSString *title, *subtitle;
		NSImageName icon;
		uint32_t color;
		SEL action;
		Page page;
	};
	const Shortcut items[] = {
		{@"PlayStation 2", [NSString stringWithFormat:@"%zu games", ps2], NSImageNameComputer, 0x1F3B8C, nil, PagePS2},
		{@"PSP", [NSString stringWithFormat:@"%zu games", psp], NSImageNameComputer, 0x37474F, nil, PagePSP},
		{@"Add games", @"A folder or a USB drive", NSImageNameAddTemplate, 0x2E7D32, @selector(addGamesFolder:), PageHome},
		{@"Entertainment", @"Your movies", NSImageNameSlideshowTemplate, 0xC62828, nil, PageEntertainment},
		{@"Mod Center", @"PSP cheats and texture packs", NSImageNameActionTemplate, 0xEF6C00, nil, PageMods},
		{@"Milestones", [NSString stringWithFormat:@"%d of %zu earned", earned, ms.size()], NSImageNameBonjour, 0x8E24AA,
		 nil, PageMilestones},
		{@"Settings", @"Look, sound, controls, saves", NSImageNameAdvanced, 0x455A64, @selector(openSettings:), PageHome},
	};
	CGFloat x = 20;
	const CGFloat tw = 230, tht = 150;
	for (const Shortcut &s : items) {
		if (x + tw > width - 10) {
			x = 20;
			y += tht + 14;
		}
		TileView *t = [[TileView alloc] initWithFrame:NSMakeRect(x, y, tw, tht)];
		t.fill = ThemeColor(s.color);
		t.big = YES;
		t.title = s.title;
		t.subtitle = s.subtitle;
		NSImage *icon = [NSImage imageNamed:s.icon];
		t.image = icon;
		__weak DashboardWindowController *weakSelf = self;
		const SEL action = s.action;
		const Page page = s.page;
		t.onClick = ^{
			DashboardWindowController *me = weakSelf;
			if (!me) {
				return;
			}
			PlayUiSound(@"select");
			if (action) {
				[NSApp sendAction:action to:me from:nil];
			} else {
				me->_page = page;
				[me rebuild];
			}
		};
		NSString *slot = [@"home:" stringByAppendingString:s.title];
		NSMenu *menu = [[NSMenu alloc] init];
		AddPictureMenuItems(menu, slot, self.window, ^{
			[weakSelf rebuild];
		});
		t.contextMenu = menu;
		t.picturePath = PicturePathForSlot(slot);
		[doc addSubview:t];
		x += tw + 14;
	}
	y += tht + 24;
	return MAX(y, avatarH + 10);
}

- (CGFloat)buildMilestones:(NSView *)doc width:(CGFloat)width {
	const auto &th = CurrentTheme();
	CGFloat y = [self addSectionTitle:@"Milestones" to:doc y:8];
	_status.stringValue = @"Worked out from your own play history on this Mac.";
	for (const auto &m : maxps2::ComputeMilestones([AppModel shared].library)) {
		NSView *row = MakePanel(NSMakeRect(20, y, MIN(width - 40, 720), 64), ThemeColor(th.tile), 10);
		NSTextField *n = MakeLabel([NSString stringWithFormat:@"%@%@", m.earned ? @"✓ " : @"", NS(m.name)], 15,
								   NSFontWeightSemibold, m.earned ? ThemeColor(th.accent) : nil);
		n.frame = NSMakeRect(16, 34, 400, 20);
		[row addSubview:n];
		NSTextField *d = MakeLabel(NS(m.description), 12, NSFontWeightRegular, ThemeColor(th.subtleText));
		d.frame = NSMakeRect(16, 12, 400, 18);
		[row addSubview:d];
		NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(row.frame.size.width - 220, 22, 200, 20)];
		p.style = NSProgressIndicatorStyleBar;
		p.indeterminate = NO;
		p.minValue = 0;
		p.maxValue = 1;
		p.doubleValue = m.progress;
		[row addSubview:p];
		[doc addSubview:row];
		y += 74;
	}
	return y + 20;
}

- (CGFloat)buildGrid:(NSView *)doc width:(CGFloat)width {
	auto &lib = [AppModel shared].library;
	maxps2::LibraryFilter f;
	f.search = Std(_search.stringValue);
	f.system = _page == PagePS2 ? maxps2::GameSystem::PS2 : _page == PagePSP ? maxps2::GameSystem::PSP : maxps2::GameSystem::Unknown;
	f.favoritesOnly = _page == PageFavorites;
	f.collection = _page == PageCollection ? Std(_collection) : "";
	static const maxps2::SortOrder orders[] = {maxps2::SortOrder::Title, maxps2::SortOrder::RecentlyPlayed,
											   maxps2::SortOrder::RecentlyAdded, maxps2::SortOrder::PlayTime,
											   maxps2::SortOrder::System};
	f.sort = _page == PageRecent ? maxps2::SortOrder::RecentlyPlayed : orders[MAX(0, _sort.indexOfSelectedItem)];
	auto games = lib.Query(f);
	if (_page == PageRecent) {
		games = lib.RecentlyPlayed(60);
	}
	auto missing = lib.MissingFiles();
	_status.stringValue = [NSString stringWithFormat:@"%zu %@%@", games.size(), games.size() == 1 ? @"game" : @"games",
													 missing.empty() ? @""
																	 : [NSString stringWithFormat:@" · %zu can't be found right now",
																								  missing.size()]];
	if (games.empty()) {
		NSTextField *t = MakeLabel(lib.Entries().empty() ? @"No games yet. Use Add Games… to add a folder or USB drive."
														 : @"Nothing matches.",
								   15, NSFontWeightRegular, ThemeColor(CurrentTheme().subtleText));
		t.frame = NSMakeRect(24, 20, width - 48, 22);
		[doc addSubview:t];
		return 80;
	}
	const CGFloat tw = 160, th = 270, gap = 12;
	const int cols = MAX(1, (int)((width - 20) / (tw + gap)));
	int i = 0;
	CGFloat y = 4;
	for (const auto *e : games) {
		const int c = i % cols;
		if (c == 0 && i > 0) {
			y += th + gap;
		}
		const BOOL miss = std::find(missing.begin(), missing.end(), e->id) != missing.end();
		[doc addSubview:[self tileForEntry:*e frame:NSMakeRect(16 + c * (tw + gap), y, tw, th) missing:miss]];
		i++;
	}
	return y + th + 24;
}

// --- Actions ---------------------------------------------------------------------------------------------------

- (void)playButton:(NSButton *)sender {
	[self playGameWithId:sender.identifier];
}
- (void)infoButton:(NSButton *)sender {
	[GameWindowController showGame:sender.identifier];
}
- (void)menuPlay:(NSMenuItem *)i {
	[self playGameWithId:i.representedObject];
}
- (void)menuInfo:(NSMenuItem *)i {
	[GameWindowController showGame:i.representedObject];
}
- (void)menuFavorite:(NSMenuItem *)i {
	AppModel *m = [AppModel shared];
	if (maxps2::LibraryEntry *e = m.library.Find(Std(i.representedObject))) {
		e->favorite = !e->favorite;
		[m saveLibrary];
	}
}
- (void)menuCover:(NSMenuItem *)i {
	NSString *gid = i.representedObject;
	ChoosePicture(self.window, @"Choose a cover for this game: a picture or a GIF (GIFs move).", ^(NSString *path) {
		if (!path) return;
		AppModel *m = [AppModel shared];
		maxps2::LibraryEntry *e = m.library.Find(Std(gid));
		NSString *err = nil;
		if (e && !SetUserCover(*e, path, &err)) {
			ShowError(self.window, @"Can't use that picture", err);
			return;
		}
		[m saveLibrary];
	});
}
- (void)menuCoverReset:(NSMenuItem *)i {
	AppModel *m = [AppModel shared];
	if (maxps2::LibraryEntry *e = m.library.Find(Std(i.representedObject))) {
		ResetCover(*e);
		[m saveLibrary];
	}
}
- (void)menuShow:(NSMenuItem *)i {
	if (const maxps2::LibraryEntry *e = [AppModel shared].library.Find(Std(i.representedObject))) {
		[[NSWorkspace sharedWorkspace] selectFile:NS(e->info.path) inFileViewerRootedAtPath:@""];
	}
}
- (void)menuRemove:(NSMenuItem *)i {
	AppModel *m = [AppModel shared];
	const maxps2::LibraryEntry *e = m.library.Find(Std(i.representedObject));
	if (!e) {
		return;
	}
	NSAlert *a = [[NSAlert alloc] init];
	a.messageText = [NSString stringWithFormat:@"Remove %@ from the library?", NS(e->DisplayTitle())];
	a.informativeText = @"The game file stays where it is. Save states for it are kept too.";
	[a addButtonWithTitle:@"Remove"];
	[a addButtonWithTitle:@"Cancel"];
	NSString *gid = i.representedObject;
	[a beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r == NSAlertFirstButtonReturn) {
					  m.library.Remove(Std(gid));
					  [m saveLibrary];
				  }
			  }];
}
- (void)openSettings:(id)sender {
	[NSApp sendAction:NSSelectorFromString(@"showSettings:") to:nil from:self];
}

- (void)playGameWithId:(NSString *)gameId {
	NSString *err = nil;
	PlayUiSound(@"select");
	UpdateHomeMusic(NO);
	if (![PlayerWindowController playGame:gameId error:&err]) {
		ShowError(self.window, @"Can't start the game", err);
	}
}

- (void)runScan:(NSArray<NSString *> *)folders {
	[self runScan:folders quiet:NO];
}

- (void)runScan:(NSArray<NSString *> *)folders quiet:(BOOL)quiet {
	_status.stringValue = @"Looking for games…";
	__weak DashboardWindowController *weakSelf = self;
	[[AppModel shared] scanFolders:folders
		progress:^(NSString *file) {
			DashboardWindowController *me = weakSelf;
			if (me) {
				me->_status.stringValue = [NSString stringWithFormat:@"Looking at %@", file];
			}
		}
		done:^(maxps2::ScanReport r) {
			DashboardWindowController *me = weakSelf;
			if (!me) {
				return;
			}
			if (quiet && r.added == 0) {
				me->_status.stringValue =
					r.problems.empty() ? @"Library up to date."
									   : [NSString stringWithFormat:@"Library up to date. %zu files couldn't be added "
																	@"(see Help > Show Log).",
																	r.problems.size()];
				for (const auto &p : r.problems) {
					AppLog(@"Not added: %@ (%@)", NS(p.first), NS(p.second));
				}
				return;
			}
			NSMutableString *msg = [NSMutableString
				stringWithFormat:@"Found %d new game%@ (%d already in the library) after looking at %d files.", r.added,
								 r.added == 1 ? @"" : @"s", r.alreadyInLibrary, r.filesLooked];
			if (!r.problems.empty()) {
				[msg appendString:@"\n\nThese files couldn't be added:\n"];
				size_t shown = 0;
				for (const auto &p : r.problems) {
					if (shown++ == 12) {
						[msg appendFormat:@"…and %zu more (see the log).", r.problems.size() - 12];
						break;
					}
					[msg appendFormat:@"• %@: %@\n", NS(maxps2::FileNameOf(p.first)), NS(p.second)];
				}
				for (const auto &p : r.problems) {
					AppLog(@"Not added: %@ (%@)", NS(p.first), NS(p.second));
				}
			}
			NSAlert *a = [[NSAlert alloc] init];
			a.messageText = r.added ? @"Games added" : @"No new games found";
			a.informativeText = msg;
			[a beginSheetModalForWindow:me.window completionHandler:nil];
		}];
}

- (IBAction)addGamesFolder:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseDirectories = YES;
	p.canChooseFiles = NO;
	p.allowsMultipleSelection = YES;
	p.prompt = @"Add Games";
	p.message = @"Choose the folder (or USB drive) with your PS2 and PSP games. Maxps2 also looks in the folders "
				@"inside it.";
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  NSMutableArray *paths = [NSMutableArray array];
				  AppModel *m = [AppModel shared];
				  for (NSURL *u in p.URLs) {
					  [paths addObject:u.path];
					  if (std::find(m.settings.gameFolders.begin(), m.settings.gameFolders.end(), Std(u.path)) ==
						  m.settings.gameFolders.end()) {
						  m.settings.gameFolders.push_back(Std(u.path));
					  }
				  }
				  [m saveSettings];
				  [self runScan:paths];
			  }];
}

- (IBAction)addGameFiles:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseFiles = YES;
	p.allowsMultipleSelection = YES;
	NSMutableArray *types = [NSMutableArray array];
	for (const auto &ext : maxps2::SupportedExtensions()) {
		[types addObject:NS(ext.substr(1))];
	}
	p.allowedFileTypes = types;
	p.prompt = @"Add";
	[p beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  NSMutableArray *files = [NSMutableArray array];
				  for (NSURL *u in p.URLs) {
					  [files addObject:u.path];
				  }
				  [[AppModel shared] addFiles:files
										 done:^(int added, NSArray<NSString *> *problems) {
											 if (problems.count) {
												 ShowError(self.window,
														   [NSString stringWithFormat:@"%d added, %lu not added", added,
																					  (unsigned long)problems.count],
														   [problems componentsJoinedByString:@"\n"]);
											 }
										 }];
			  }];
}

- (void)rescanLibraryQuietly {
	NSMutableArray *paths = [NSMutableArray array];
	for (const auto &f : [AppModel shared].settings.gameFolders) {
		if (maxps2::FileExists(f)) {
			[paths addObject:NS(f)];
		}
	}
	if (paths.count) {
		[self runScan:paths quiet:YES];
	}
}

- (IBAction)rescanLibrary:(id)sender {
	NSMutableArray *paths = [NSMutableArray array];
	for (const auto &f : [AppModel shared].settings.gameFolders) {
		if (maxps2::FileExists(f)) {
			[paths addObject:NS(f)];
		}
	}
	if (paths.count) {
		[self runScan:paths];
	}
}

// A USB drive with a MAXPS2 folder (any capitalisation) on it.
- (NSString *)gameFolderOnVolume:(NSString *)volume {
	for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:volume error:nil]) {
		BOOL dir = NO;
		NSString *p = [volume stringByAppendingPathComponent:name];
		if ([name caseInsensitiveCompare:@"MAXPS2"] == NSOrderedSame &&
			[[NSFileManager defaultManager] fileExistsAtPath:p isDirectory:&dir] && dir) {
			return p;
		}
	}
	return nil;
}

- (void)volumeMounted:(NSString *)volume {
	NSString *folder = [self gameFolderOnVolume:volume];
	if (!folder) {
		return;
	}
	AppLog(@"Drive with a MAXPS2 folder connected: %@", volume);
	[self importFromVolume:volume];
}

- (void)importFromVolume:(NSString *)volume {
	NSString *folder = [self gameFolderOnVolume:volume];
	if (!folder) {
		return;
	}
	NSAlert *a = [[NSAlert alloc] init];
	a.messageText = [NSString stringWithFormat:@"Add games from “%@”?", volume.lastPathComponent];
	a.informativeText = @"This drive has a MAXPS2 folder. Maxps2 can add the games in it to your library. The "
						@"games stay on the drive, so keep it plugged in to play them.";
	[a addButtonWithTitle:@"Add Games"];
	[a addButtonWithTitle:@"Not Now"];
	[a beginSheetModalForWindow:self.window
			  completionHandler:^(NSModalResponse r) {
				  if (r == NSAlertFirstButtonReturn) {
					  AppModel *m = [AppModel shared];
					  if (std::find(m.settings.gameFolders.begin(), m.settings.gameFolders.end(), Std(folder)) ==
						  m.settings.gameFolders.end()) {
						  m.settings.gameFolders.push_back(Std(folder));
						  [m saveSettings];
					  }
					  [self runScan:@[ folder ]];
				  }
			  }];
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
	UpdateHomeMusic([PlayerWindowController current] == nil);
}

- (void)windowDidMiniaturize:(NSNotification *)notification {
	UpdateHomeMusic(NO);
}

@end
