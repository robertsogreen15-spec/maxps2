// SPDX-License-Identifier: GPL-3.0-or-later
#import "EntertainmentPage.h"
#import "AppLog.h"
#import "AppModel.h"
#import "Pictures.h"
#import "Sounds.h"
#import "Tiles.h"
#import "UiKit.h"

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>

#include "maxps2/Movies.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <algorithm>
#include <cmath>

static NSString *MovieSlot(const std::string &path) { return [@"movie:" stringByAppendingString:NS(maxps2::HashId(path))]; }

static NSString *ThumbPath(const std::string &path) {
	return [NS([AppModel shared].data.MovieCacheDir())
		stringByAppendingPathComponent:[NS(maxps2::HashId(path)) stringByAppendingPathExtension:@"jpg"]];
}

// ---------------------------------------------------------------------------------------------------------------
// The movie player: AVKit's own controls, resuming where you stopped, saving the spot as you watch.
@interface MoviePlayerWindowController : NSWindowController <NSWindowDelegate>
+ (void)play:(NSString *)path title:(NSString *)title;
@end

@implementation MoviePlayerWindowController {
	AVPlayer *_player;
	NSString *_path;
	id _timeObserver;
}
static NSMutableArray *g_players;

+ (void)play:(NSString *)path title:(NSString *)title {
	if (!g_players) {
		g_players = [NSMutableArray array];
	}
	MoviePlayerWindowController *c = [[MoviePlayerWindowController alloc] initWithPath:path title:title];
	[g_players addObject:c];
	[c showWindow:nil];
}

- (instancetype)initWithPath:(NSString *)path title:(NSString *)title {
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 960, 560)
											  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
														NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
												backing:NSBackingStoreBuffered
												  defer:NO];
	w.title = title;
	w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
	w.releasedWhenClosed = NO;
	[w center];
	if ((self = [super initWithWindow:w])) {
		w.delegate = self;
		_path = [path copy];
		_player = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]];
		AVPlayerView *pv = [[AVPlayerView alloc] initWithFrame:((NSView *)w.contentView).bounds];
		pv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		pv.controlsStyle = AVPlayerViewControlsStyleFloating;
		pv.showsFullScreenToggleButton = YES;
		pv.player = _player;
		w.contentView = pv;
		auto &pos = [AppModel shared].settings.moviePositions;
		auto it = pos.find(Std(path));
		if (it != pos.end() && it->second > 5) {
			[_player seekToTime:CMTimeMakeWithSeconds(it->second - 3, 600)];
		}
		__weak MoviePlayerWindowController *weakSelf = self;
		_timeObserver = [_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(10, 600)
															  queue:dispatch_get_main_queue()
														 usingBlock:^(CMTime t) {
															 [weakSelf rememberPosition];
														 }];
		UpdateHomeMusic(NO);
		[_player play];
		AppLog(@"Playing movie %@", path.lastPathComponent);
	}
	return self;
}

- (void)rememberPosition {
	const double t = CMTimeGetSeconds(_player.currentTime);
	const double d = CMTimeGetSeconds(_player.currentItem.duration);
	AppModel *m = [AppModel shared];
	if (std::isfinite(d) && d > 0 && t > d - 30) {
		m.settings.moviePositions.erase(Std(_path)); // Finished: start from the top next time
	} else if (std::isfinite(t) && t > 5) {
		m.settings.moviePositions[Std(_path)] = t;
	}
	[m saveSettingsQuietly];
}

- (void)windowWillClose:(NSNotification *)n {
	[self rememberPosition];
	[[AppModel shared] saveSettings]; // Refreshes "Continue watching"
	[_player pause];
	if (_timeObserver) {
		[_player removeTimeObserver:_timeObserver];
		_timeObserver = nil;
	}
	[g_players removeObject:self];
}
@end

// ---------------------------------------------------------------------------------------------------------------
@implementation EntertainmentPage {
	__weak NSWindow *_window;
	void (^_rebuild)(void);
	std::vector<maxps2::MovieFile> _movies;
	BOOL _scanned, _scanning;
	NSMutableSet<NSString *> *_thumbsPending;
}

- (instancetype)initWithWindow:(NSWindow *)window rebuild:(void (^)(void))rebuild {
	if ((self = [super init])) {
		_window = window;
		_rebuild = [rebuild copy];
		_thumbsPending = [NSMutableSet set];
	}
	return self;
}

- (void)rescan {
	if (_scanning) {
		return;
	}
	_scanning = YES;
	const auto folders = [AppModel shared].settings.movieFolders;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		auto found = maxps2::ScanMovieFolders(folders);
		dispatch_async(dispatch_get_main_queue(), ^{
			self->_movies = found;
			self->_scanned = YES;
			self->_scanning = NO;
			self->_rebuild();
		});
	});
}

// A frame from 10% into the movie, saved once.
- (void)makeThumbFor:(const std::string &)path {
	NSString *p = NS(path), *dst = ThumbPath(path);
	if ([_thumbsPending containsObject:p]) {
		return;
	}
	[_thumbsPending addObject:p];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:nil];
		AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
		g.appliesPreferredTrackTransform = YES;
		g.maximumSize = CGSizeMake(480, 480);
		const double d = CMTimeGetSeconds(asset.duration);
		CGImageRef img = [g copyCGImageAtTime:CMTimeMakeWithSeconds(std::isfinite(d) && d > 0 ? d * 0.1 : 5, 600)
								   actualTime:nil
										error:nil];
		if (img) {
			NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
			[[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor : @0.8}]
				writeToFile:dst
				 atomically:YES];
			CGImageRelease(img);
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			if (img) {
				self->_rebuild();
			}
		});
	});
}

- (TileView *)tileFor:(const maxps2::MovieFile &)mv frame:(NSRect)frame {
	TileView *t = [[TileView alloc] initWithFrame:frame];
	NSString *thumb = ThumbPath(mv.path);
	if ([[NSFileManager defaultManager] fileExistsAtPath:thumb]) {
		t.image = [[NSImage alloc] initWithContentsOfFile:thumb];
	} else {
		t.fill = ThemeColor(CurrentTheme().tile);
		t.image = [NSImage imageNamed:NSImageNameQuickLookTemplate];
		[self makeThumbFor:mv.path];
	}
	t.title = NS(mv.title);
	const auto &pos = [AppModel shared].settings.moviePositions;
	auto it = pos.find(mv.path);
	t.subtitle = it != pos.end() ? [NSString stringWithFormat:@"Stopped at %@", FormatPlayTime((uint64_t)it->second)]
								 : NS(maxps2::FormatBytes(mv.bytes));
	NSString *path = NS(mv.path), *title = NS(mv.title);
	t.onClick = ^{
		PlayUiSound(@"select");
		[MoviePlayerWindowController play:path title:title];
	};
	NSMenu *menu = [[NSMenu alloc] init];
	__weak EntertainmentPage *weakSelf = self;
	AddPictureMenuItems(menu, MovieSlot(mv.path), _window, ^{
		EntertainmentPage *me = weakSelf;
		if (me) me->_rebuild();
	});
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *show = [menu addItemWithTitle:@"Show in Finder" action:@selector(showInFinder:) keyEquivalent:@""];
	show.target = self;
	show.representedObject = path;
	t.contextMenu = menu;
	t.picturePath = PicturePathForSlot(MovieSlot(mv.path));
	return t;
}

- (void)showInFinder:(NSMenuItem *)i {
	[[NSWorkspace sharedWorkspace] selectFile:i.representedObject inFileViewerRootedAtPath:@""];
}

- (void)addFolder:(id)sender {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.canChooseDirectories = YES;
	p.canChooseFiles = NO;
	p.allowsMultipleSelection = YES;
	p.prompt = @"Add Movies";
	p.message = @"Choose a folder with your movies (.mp4, .m4v or .mov). Maxps2 only remembers where they are.";
	[p beginSheetModalForWindow:_window
			  completionHandler:^(NSModalResponse r) {
				  if (r != NSModalResponseOK) {
					  return;
				  }
				  AppModel *m = [AppModel shared];
				  for (NSURL *u in p.URLs) {
					  auto &f = m.settings.movieFolders;
					  if (std::find(f.begin(), f.end(), Std(u.path)) == f.end()) {
						  f.push_back(Std(u.path));
					  }
				  }
				  [m saveSettings];
				  [self rescan];
			  }];
}

- (void)removeFolder:(NSButton *)sender {
	AppModel *m = [AppModel shared];
	auto &f = m.settings.movieFolders;
	f.erase(std::remove(f.begin(), f.end(), Std(sender.identifier)), f.end());
	[m saveSettings];
	[self rescan];
}

- (void)lookAgain:(id)sender {
	[self rescan];
}

- (CGFloat)buildIn:(NSView *)doc width:(CGFloat)width status:(NSTextField *)status search:(NSString *)search {
	const auto &th = CurrentTheme();
	AppModel *m = [AppModel shared];
	if (!_scanned) {
		[self rescan];
	}
	CGFloat y = 8;
	NSTextField *h = MakeLabel(@"Entertainment Center", 18, NSFontWeightSemibold, nil);
	h.frame = NSMakeRect(24, y, 400, 24);
	[doc addSubview:h];
	NSButton *add = MakeButton(@"Add Movie Folder…", self, @selector(addFolder:));
	add.frame = NSMakeRect(width - 330, y - 4, 170, 30);
	[doc addSubview:add];
	NSButton *again = MakeButton(@"Look Again", self, @selector(lookAgain:));
	again.frame = NSMakeRect(width - 152, y - 4, 130, 30);
	[doc addSubview:again];
	y += 40;
	status.stringValue = _scanning ? @"Looking for movies…" : [NSString stringWithFormat:@"%zu movies", _movies.size()];
	if (m.settings.movieFolders.empty()) {
		NSTextField *t = MakeLabel(@"Watch your own movies here. Add the folder (or drive) where they are. Maxps2 plays "
								   @".mp4, .m4v and .mov files, remembers where you stopped, and never copies or "
								   @"changes them.",
								   14, NSFontWeightRegular, ThemeColor(th.subtleText));
		t.frame = NSMakeRect(24, y, MIN(640, width - 48), 60);
		t.maximumNumberOfLines = 3;
		t.lineBreakMode = NSLineBreakByWordWrapping;
		[doc addSubview:t];
		return y + 80;
	}
	// Folders, each removable.
	for (const auto &f : m.settings.movieFolders) {
		NSTextField *l = MakeLabel(NS(f), 12, NSFontWeightRegular,
								   maxps2::FileExists(f) ? ThemeColor(th.subtleText) : [NSColor systemOrangeColor]);
		l.frame = NSMakeRect(24, y + 4, width - 160, 18);
		l.lineBreakMode = NSLineBreakByTruncatingMiddle;
		[doc addSubview:l];
		NSButton *rm = MakeButton(@"Remove", self, @selector(removeFolder:));
		rm.identifier = NS(f);
		rm.controlSize = NSControlSizeSmall;
		rm.frame = NSMakeRect(width - 110, y, 88, 24);
		[doc addSubview:rm];
		y += 26;
	}
	y += 10;
	std::vector<const maxps2::MovieFile *> shown;
	const std::string q = maxps2::ToLower(Std(search ?: @""));
	for (const auto &mv : _movies) {
		if (q.empty() || maxps2::ToLower(mv.title).find(q) != std::string::npos) {
			shown.push_back(&mv);
		}
	}
	const CGFloat tw = 240, tht = 190, gap = 12;
	// Continue watching
	std::vector<const maxps2::MovieFile *> started;
	for (const auto *mv : shown) {
		if (m.settings.moviePositions.count(mv->path)) {
			started.push_back(mv);
		}
	}
	if (!started.empty()) {
		NSTextField *c = MakeLabel(@"Continue watching", 16, NSFontWeightSemibold, nil);
		c.frame = NSMakeRect(24, y, 400, 22);
		[doc addSubview:c];
		y += 30;
		CGFloat x = 16;
		for (const auto *mv : started) {
			if (x + tw > width) break;
			[doc addSubview:[self tileFor:*mv frame:NSMakeRect(x, y, tw, tht)]];
			x += tw + gap;
		}
		y += tht + 20;
	}
	NSTextField *all = MakeLabel(@"My movies", 16, NSFontWeightSemibold, nil);
	all.frame = NSMakeRect(24, y, 400, 22);
	[doc addSubview:all];
	y += 30;
	if (shown.empty()) {
		NSTextField *t = MakeLabel(_scanning ? @"Looking…" : @"No .mp4, .m4v or .mov files in these folders.", 14,
								   NSFontWeightRegular, ThemeColor(th.subtleText));
		t.frame = NSMakeRect(24, y, width - 48, 20);
		[doc addSubview:t];
		return y + 40;
	}
	const int cols = MAX(1, (int)((width - 20) / (tw + gap)));
	int i = 0;
	for (const auto *mv : shown) {
		const int c = i % cols;
		if (c == 0 && i > 0) y += tht + gap;
		[doc addSubview:[self tileFor:*mv frame:NSMakeRect(16 + c * (tw + gap), y, tw, tht)]];
		i++;
	}
	return y + tht + 24;
}
@end
