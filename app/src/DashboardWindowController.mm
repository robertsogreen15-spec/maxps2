// SPDX-License-Identifier: GPL-3.0-or-later
#import "DashboardWindowController.h"
#import "AppLog.h"
#import "AppModel.h"
#import "CoverArt.h"
#import "GameWindowController.h"
#import "PlayerWindowController.h"
#import "Sounds.h"
#import "UiKit.h"

#include "maxps2/Storage.h"
#include "maxps2/Milestones.h"
#include "maxps2/Util.h"

#include <algorithm>

typedef NS_ENUM(NSInteger, Page) { PageHome, PageAll, PagePS2, PagePSP, PageFavorites, PageRecent, PageCollection, PageMilestones };

// ---------------------------------------------------------------------------------------------------------------
// One clickable tile: a game cover, or a dashboard shortcut.
@interface TileView : NSView
@property(nonatomic, strong) NSImage *image;
@property(nonatomic, copy) NSString *title, *subtitle, *badge;
@property(nonatomic, strong) NSColor *fill;
@property(nonatomic, assign) BOOL dimmed, big;
@property(nonatomic, copy) void (^onClick)(void);
@property(nonatomic, copy) void (^onDoubleClick)(void);
@property(nonatomic, strong) NSMenu *contextMenu;
@end

@implementation TileView {
	BOOL _hover;
	NSTrackingArea *_track;
}
- (BOOL)isFlipped {
	return YES;
}
- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	if (_track) {
		[self removeTrackingArea:_track];
	}
	_track = [[NSTrackingArea alloc] initWithRect:self.bounds
										  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
											owner:self
										 userInfo:nil];
	[self addTrackingArea:_track];
}
- (void)mouseEntered:(NSEvent *)e {
	_hover = YES;
	self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)e {
	_hover = NO;
	self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)e {
	if (e.clickCount == 2 && self.onDoubleClick) {
		self.onDoubleClick();
	} else if (e.clickCount == 1 && self.onClick) {
		self.onClick();
	}
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
	return self.contextMenu;
}
- (void)drawRect:(NSRect)dirty {
	const auto &th = CurrentTheme();
	NSRect b = NSInsetRect(self.bounds, 4, 4);
	const CGFloat labelH = self.title.length ? (self.subtitle.length ? 40 : 22) : 0;
	NSRect art = NSMakeRect(b.origin.x, b.origin.y, b.size.width, b.size.height - labelH);
	NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:art xRadius:10 yRadius:10];
	if (_hover) {
		NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(art, -3, -3) xRadius:12 yRadius:12];
		[ThemeColor(th.accent) setStroke];
		ring.lineWidth = 3;
		[ring stroke];
	}
	[NSGraphicsContext saveGraphicsState];
	[clip addClip];
	if (self.fill) {
		[self.fill setFill];
		NSRectFill(art);
	}
	if (self.image) {
		const NSSize is = self.image.size;
		NSRect dst = art;
		if (!self.fill) {
			// Fill the tile with the cover, cropping the edges.
			const CGFloat scale = MAX(art.size.width / is.width, art.size.height / is.height);
			dst.size = NSMakeSize(is.width * scale, is.height * scale);
			dst.origin = NSMakePoint(NSMidX(art) - dst.size.width / 2, NSMidY(art) - dst.size.height / 2);
		} else {
			const CGFloat side = MIN(art.size.width, art.size.height) * 0.38;
			dst = NSMakeRect(NSMidX(art) - side / 2, art.origin.y + art.size.height * 0.2, side, side);
		}
		[self.image drawInRect:dst
					  fromRect:NSZeroRect
					 operation:NSCompositingOperationSourceOver
					  fraction:self.dimmed ? 0.35 : 1
				respectFlipped:YES
						 hints:nil];
	}
	if (self.fill && self.big && self.title.length) {
		NSDictionary *a = @{
			NSFontAttributeName : [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold],
			NSForegroundColorAttributeName : [NSColor whiteColor]
		};
		[self.title drawAtPoint:NSMakePoint(art.origin.x + 16, NSMaxY(art) - 58) withAttributes:a];
		if (self.subtitle.length) {
			NSDictionary *sa = @{
				NSFontAttributeName : [NSFont systemFontOfSize:13],
				NSForegroundColorAttributeName : [NSColor colorWithWhite:1 alpha:0.8]
			};
			[self.subtitle drawAtPoint:NSMakePoint(art.origin.x + 16, NSMaxY(art) - 32) withAttributes:sa];
		}
	}
	if (self.badge.length) {
		NSDictionary *a = @{
			NSFontAttributeName : [NSFont systemFontOfSize:11 weight:NSFontWeightBold],
			NSForegroundColorAttributeName : [NSColor whiteColor]
		};
		const NSSize s = [self.badge sizeWithAttributes:a];
		NSRect r = NSMakeRect(NSMaxX(art) - s.width - 16, art.origin.y + 8, s.width + 10, s.height + 4);
		[[NSColor colorWithWhite:0 alpha:0.65] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:r xRadius:5 yRadius:5] fill];
		[self.badge drawAtPoint:NSMakePoint(r.origin.x + 5, r.origin.y + 2) withAttributes:a];
	}
	[NSGraphicsContext restoreGraphicsState];
	if (self.title.length && !(self.fill && self.big)) {
		NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
		ps.lineBreakMode = NSLineBreakByTruncatingTail;
		NSDictionary *a = @{
			NSFontAttributeName : [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
			NSForegroundColorAttributeName : ThemeColor(th.text),
			NSParagraphStyleAttributeName : ps
		};
		[self.title drawInRect:NSMakeRect(b.origin.x, NSMaxY(art) + 4, b.size.width, 18) withAttributes:a];
		if (self.subtitle.length) {
			NSDictionary *sa = @{
				NSFontAttributeName : [NSFont systemFontOfSize:11],
				NSForegroundColorAttributeName : ThemeColor(th.subtleText),
				NSParagraphStyleAttributeName : ps
			};
			[self.subtitle drawInRect:NSMakeRect(b.origin.x, NSMaxY(art) + 22, b.size.width, 16) withAttributes:sa];
		}
	}
}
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
	NSMutableArray<NSButton *> *_navButtons;
	id _libObserver, _settingsObserver, _mountObserver;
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
	self.window.appearance = [NSAppearance appearanceNamed:th.id == "daylight" ? NSAppearanceNameAqua
																			   : NSAppearanceNameVibrantDark];

	// Top bar
	FlippedView *top = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, bounds.size.width, 72)];
	top.backgroundColor = ThemeColor(th.panel);
	top.autoresizingMask = NSViewWidthSizable;
	[_root addSubview:top];
	_avatar = [[NSImageView alloc] initWithFrame:NSMakeRect(20, 14, 44, 44)];
	_avatar.image = [m profilePicture];
	_avatar.imageScaling = NSImageScaleProportionallyUpOrDown;
	_avatar.wantsLayer = YES;
	_avatar.layer.cornerRadius = 22;
	_avatar.layer.masksToBounds = YES;
	[top addSubview:_avatar];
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
	_sidebar.backgroundColor = ThemeColor(th.panel);
	_sidebar.autoresizingMask = NSViewHeightSizable;
	[_root addSubview:_sidebar];
	[_navButtons removeAllObjects];
	NSArray *pages = @[ @"Home", @"All Games", @"PlayStation 2", @"PSP", @"Favourites", @"Recently Played" ];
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

	// Content header (search, sort) and scroll area
	_content = [[FlippedView alloc] initWithFrame:NSMakeRect(200, 72, bounds.size.width - 200, bounds.size.height - 72)];
	_content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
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
	NSButton *b = [NSButton buttonWithTitle:title target:self action:@selector(navigate:)];
	b.bordered = NO;
	b.alignment = NSTextAlignmentLeft;
	b.tag = tag;
	b.frame = NSMakeRect(12, y, 176, 32);
	b.wantsLayer = YES;
	b.layer.cornerRadius = 8;
	[_navButtons addObject:b];
	return b;
}

- (void)navigate:(NSButton *)sender {
	_page = (Page)sender.tag;
	_collection = sender.identifier;
	PlayUiSound(@"select");
	[self rebuild];
}

- (void)updateClock {
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.timeStyle = NSDateFormatterShortStyle;
	_clock.stringValue = [df stringFromDate:[NSDate date]];
}

- (void)controlTextDidChange:(NSNotification *)obj {
	if (_page == PageHome || _page == PageMilestones) {
		_page = PageAll;
	}
	[self rebuild];
}

- (void)rebuild {
	if (!_scroll) {
		return;
	}
	const auto &th = CurrentTheme();
	for (NSButton *b in _navButtons) {
		const BOOL on = b.tag == _page && (_page != PageCollection || [b.identifier isEqualToString:_collection]);
		b.layer.backgroundColor = on ? ThemeColor(th.tile).CGColor : [NSColor clearColor].CGColor;
		b.attributedTitle = [[NSAttributedString alloc]
			initWithString:[@"   " stringByAppendingString:b.title]
				attributes:@{
					NSForegroundColorAttributeName : on ? ThemeColor(th.accent) : ThemeColor(th.text),
					NSFontAttributeName : [NSFont systemFontOfSize:14 weight:on ? NSFontWeightSemibold : NSFontWeightRegular]
				}];
	}
	const BOOL grid = _page != PageHome && _page != PageMilestones;
	_search.hidden = !grid && _search.stringValue.length == 0;
	_sort.hidden = !grid;
	const CGFloat width = _scroll.contentSize.width;
	FlippedView *doc = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, width, 100)];
	CGFloat height = 0;
	if (_page == PageHome) {
		height = [self buildHome:doc width:width];
	} else if (_page == PageMilestones) {
		height = [self buildMilestones:doc width:width];
	} else {
		height = [self buildGrid:doc width:width];
	}
	doc.frame = NSMakeRect(0, 0, width, MAX(height, _scroll.contentSize.height));
	doc.autoresizingMask = NSViewWidthSizable;
	_scroll.documentView = doc;
	UpdateHomeMusic(self.window.isVisible && [PlayerWindowController current] == nil);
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
	return t;
}

- (CGFloat)addSectionTitle:(NSString *)title to:(NSView *)doc y:(CGFloat)y {
	NSTextField *l = MakeLabel(title, 18, NSFontWeightSemibold, nil);
	l.frame = NSMakeRect(24, y, 600, 24);
	[doc addSubview:l];
	return y + 34;
}

- (CGFloat)buildHome:(NSView *)doc width:(CGFloat)width {
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	auto &lib = m.library;
	CGFloat y = 8;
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
		[doc addSubview:t];
		x += tw + 14;
	}
	y += tht + 24;
	return y;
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
