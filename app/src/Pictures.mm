// SPDX-License-Identifier: GPL-3.0-or-later
#import "Pictures.h"
#import "AppLog.h"
#import "AppModel.h"
#import "UiKit.h"

#include "maxps2/Util.h"

NSString *PicturePathForSlot(NSString *slot) {
	const auto &pics = [AppModel shared].settings.customPictures;
	auto it = pics.find(Std(slot));
	if (it == pics.end() || it->second.empty()) {
		return nil;
	}
	NSString *p = NS(it->second);
	return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil;
}

NSImage *PictureForSlot(NSString *slot) {
	NSString *p = PicturePathForSlot(slot);
	return p ? [[NSImage alloc] initWithContentsOfFile:p] : nil;
}

BOOL IsAnimatedPicture(NSString *path) {
	if (![path.pathExtension.lowercaseString isEqualToString:@"gif"]) {
		return NO;
	}
	NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
	for (NSImageRep *r in img.representations) {
		if ([r isKindOfClass:[NSBitmapImageRep class]]) {
			NSNumber *frames = [(NSBitmapImageRep *)r valueForProperty:NSImageFrameCount];
			return frames.integerValue > 1;
		}
	}
	return NO;
}

static NSString *SafeName(NSString *slot) {
	NSMutableString *s = [NSMutableString string];
	for (NSUInteger i = 0; i < slot.length; i++) {
		const unichar c = [slot characterAtIndex:i];
		[s appendString:(isalnum(c) || c == '-') ? [NSString stringWithCharacters:&c length:1] : @"_"];
	}
	return s;
}

NSString *SetPictureForSlot(NSString *slot, NSString *sourcePath, NSString **error) {
	if (![[NSImage alloc] initWithContentsOfFile:sourcePath]) {
		if (error) {
			*error = @"That file isn't a picture macOS can open. PNG, JPEG, GIF, TIFF and BMP work.";
		}
		return nil;
	}
	AppModel *m = [AppModel shared];
	NSString *ext = sourcePath.pathExtension.lowercaseString.length ? sourcePath.pathExtension.lowercaseString : @"png";
	// A new name each time, so views showing the old picture never read a half-written file.
	NSString *name = [NSString stringWithFormat:@"%@-%lld.%@", SafeName(slot),
												(long long)([NSDate date].timeIntervalSince1970 * 1000), ext];
	NSString *dst = [NS(m.data.PicturesDir()) stringByAppendingPathComponent:name];
	NSError *e = nil;
	if (![[NSFileManager defaultManager] copyItemAtPath:sourcePath toPath:dst error:&e]) {
		if (error) {
			*error = [NSString stringWithFormat:@"Maxps2 couldn't copy the picture: %@", e.localizedDescription];
		}
		return nil;
	}
	ResetPictureForSlot(slot);
	m.settings.customPictures[Std(slot)] = Std(dst);
	[m saveSettings];
	AppLog(@"New picture for %@: %@", slot, sourcePath.lastPathComponent);
	return dst;
}

void ResetPictureForSlot(NSString *slot) {
	AppModel *m = [AppModel shared];
	auto &pics = m.settings.customPictures;
	auto it = pics.find(Std(slot));
	if (it == pics.end()) {
		return;
	}
	[[NSFileManager defaultManager] removeItemAtPath:NS(it->second) error:nil];
	pics.erase(it);
	[m saveSettings];
}

void ChoosePicture(NSWindow *window, NSString *message, void (^done)(NSString *path)) {
	NSOpenPanel *p = [NSOpenPanel openPanel];
	p.allowedFileTypes = @[ @"png", @"jpg", @"jpeg", @"gif", @"tif", @"tiff", @"bmp", @"heic" ];
	p.message = message ?: @"Choose a picture or GIF. GIFs move.";
	p.prompt = @"Use Picture";
	void (^finish)(NSModalResponse) = ^(NSModalResponse r) {
		done(r == NSModalResponseOK ? p.URL.path : nil);
	};
	if (window) {
		[p beginSheetModalForWindow:window completionHandler:finish];
	} else {
		finish([p runModal]);
	}
}

// Menu items keep their slot and callback here.
@interface PictureMenuTarget : NSObject
@property(nonatomic, copy) NSString *slot;
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic, copy) void (^changed)(void);
@end
@implementation PictureMenuTarget
- (void)change:(id)sender {
	PictureMenuTarget *me = self; // Kept alive by the block while the panel is up
	ChoosePicture(self.window, nil, ^(NSString *path) {
		if (!path) {
			return;
		}
		NSString *err = nil;
		if (!SetPictureForSlot(me.slot, path, &err)) {
			ShowError(me.window, @"Can't use that picture", err);
			return;
		}
		if (me.changed) {
			me.changed();
		}
	});
}
- (void)reset:(id)sender {
	ResetPictureForSlot(self.slot);
	if (self.changed) {
		self.changed();
	}
}
@end

void AddPictureMenuItems(NSMenu *menu, NSString *slot, NSWindow *window, void (^changed)(void)) {
	PictureMenuTarget *t = [[PictureMenuTarget alloc] init];
	t.slot = slot;
	t.window = window;
	t.changed = changed;
	NSMenuItem *a = [menu addItemWithTitle:@"Change Picture or GIF…" action:@selector(change:) keyEquivalent:@""];
	a.target = t;
	a.representedObject = t; // Menu items don't keep their targets; this does.
	if (PicturePathForSlot(slot)) {
		NSMenuItem *b = [menu addItemWithTitle:@"Use Default Picture" action:@selector(reset:) keyEquivalent:@""];
		b.target = t;
		b.representedObject = t;
	}
}

@implementation PictureView {
	NSImageView *_iv;
}
- (instancetype)initWithFrame:(NSRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.wantsLayer = YES;
		self.layer.masksToBounds = YES;
		_alphaValueForPicture = 1;
		_iv = [[NSImageView alloc] initWithFrame:self.bounds];
		_iv.imageScaling = NSImageScaleAxesIndependently;
		_iv.animates = YES;
		_iv.imageFrameStyle = NSImageFrameNone;
		[self addSubview:_iv];
	}
	return self;
}
- (BOOL)isFlipped {
	return YES;
}
- (NSView *)hitTest:(NSPoint)point {
	return nil; // Clicks go to whatever is underneath (tiles handle them)
}
- (void)setCornerRadius:(CGFloat)r {
	_cornerRadius = r;
	self.layer.cornerRadius = r;
}
- (void)setAlphaValueForPicture:(CGFloat)a {
	_alphaValueForPicture = a;
	_iv.alphaValue = a;
}
- (void)setPath:(NSString *)path {
	_path = [path copy];
	_iv.image = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
	[self layoutPicture];
}
- (void)setImage:(NSImage *)image {
	_path = nil;
	_iv.image = image;
	[self layoutPicture];
}
- (NSImage *)image {
	return _iv.image;
}
- (void)setFit:(BOOL)fit {
	_fit = fit;
	[self layoutPicture];
}
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
	[self layoutPicture];
}
// Aspect fill (or fit): the image view is sized to the picture's shape and centred; the layer crops it.
- (void)layoutPicture {
	const NSSize is = _iv.image.size;
	const NSRect b = self.bounds;
	if (is.width <= 0 || is.height <= 0) {
		_iv.frame = b;
		return;
	}
	const CGFloat sx = b.size.width / is.width, sy = b.size.height / is.height;
	const CGFloat s = _fit ? MIN(sx, sy) : MAX(sx, sy);
	const NSSize sz = NSMakeSize(is.width * s, is.height * s);
	_iv.frame = NSMakeRect(NSMidX(b) - sz.width / 2, NSMidY(b) - sz.height / 2, sz.width, sz.height);
}
@end

void ApplyAppIcon(void) {
	NSString *p = NS([AppModel shared].settings.appIconPicture);
	NSImage *img = p.length ? [[NSImage alloc] initWithContentsOfFile:p] : nil;
	NSApp.applicationIconImage = img; // nil puts back the icon in the app bundle
}
