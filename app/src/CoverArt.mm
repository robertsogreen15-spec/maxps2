// SPDX-License-Identifier: GPL-3.0-or-later
#import "CoverArt.h"
#import "AppModel.h"

static NSCache<NSString *, NSImage *> *Cache() {
	static NSCache *c;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		c = [[NSCache alloc] init];
		c.countLimit = 400;
	});
	return c;
}

NSSize CoverSizeFor(maxps2::GameSystem s) {
	return s == maxps2::GameSystem::PSP ? NSMakeSize(300, 520) : NSMakeSize(300, 420);
}

static NSImage *DrawCover(const maxps2::LibraryEntry &e) {
	const bool psp = e.info.system == maxps2::GameSystem::PSP;
	const NSSize size = CoverSizeFor(e.info.system);
	NSString *title = NS(e.DisplayTitle());
	NSString *serial = NS(e.info.serial);
	// A colour picked from the title, so covers are told apart at a glance.
	const uint32_t h = static_cast<uint32_t>(std::hash<std::string>()(e.DisplayTitle()));
	const CGFloat hue = (h % 360) / 360.0;
	return [NSImage imageWithSize:size
						  flipped:NO
				   drawingHandler:^BOOL(NSRect r) {
					   NSColor *top = [NSColor colorWithHue:hue saturation:0.55 brightness:0.55 alpha:1];
					   NSColor *bottom = [NSColor colorWithHue:hue saturation:0.7 brightness:0.12 alpha:1];
					   [[[NSGradient alloc] initWithStartingColor:bottom endingColor:top] drawInRect:r angle:90];
					   // System band at the top, like a game case.
					   NSRect band = NSMakeRect(0, r.size.height - 46, r.size.width, 46);
					   [(psp ? [NSColor colorWithWhite:0.92 alpha:1] : [NSColor colorWithWhite:0.06 alpha:1]) setFill];
					   NSRectFill(band);
					   NSDictionary *bandAttrs = @{
						   NSFontAttributeName : [NSFont systemFontOfSize:22 weight:NSFontWeightHeavy],
						   NSForegroundColorAttributeName : psp ? [NSColor colorWithWhite:0.1 alpha:1] : [NSColor whiteColor]
					   };
					   NSString *sys = psp ? @"PSP" : @"PlayStation 2";
					   [sys drawAtPoint:NSMakePoint(16, band.origin.y + 10) withAttributes:bandAttrs];
					   // Title, wrapped and centred.
					   NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
					   ps.alignment = NSTextAlignmentCenter;
					   ps.lineBreakMode = NSLineBreakByWordWrapping;
					   NSShadow *sh = [[NSShadow alloc] init];
					   sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.6];
					   sh.shadowBlurRadius = 6;
					   sh.shadowOffset = NSMakeSize(0, -2);
					   NSDictionary *ta = @{
						   NSFontAttributeName : [NSFont systemFontOfSize:30 weight:NSFontWeightBold],
						   NSForegroundColorAttributeName : [NSColor whiteColor],
						   NSParagraphStyleAttributeName : ps,
						   NSShadowAttributeName : sh
					   };
					   NSRect tr = NSMakeRect(20, 60, r.size.width - 40, r.size.height - 140);
					   NSRect needed = [title boundingRectWithSize:tr.size
														   options:NSStringDrawingUsesLineFragmentOrigin
														attributes:ta];
					   tr.origin.y += (tr.size.height - needed.size.height) / 2;
					   tr.size.height = needed.size.height;
					   [title drawWithRect:tr options:NSStringDrawingUsesLineFragmentOrigin attributes:ta];
					   if (serial.length) {
						   NSDictionary *sa = @{
							   NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:15 weight:NSFontWeightMedium],
							   NSForegroundColorAttributeName : [NSColor colorWithWhite:1 alpha:0.7]
						   };
						   [serial drawAtPoint:NSMakePoint(16, 16) withAttributes:sa];
					   }
					   return YES;
				   }];
}

NSImage *CoverFor(const maxps2::LibraryEntry &e) {
	NSString *key = [NSString stringWithFormat:@"%@|%@|%d|%@", NS(e.id), NS(e.DisplayTitle()), (int)e.cover, NS(e.coverPath)];
	NSImage *img = [Cache() objectForKey:key];
	if (img) {
		return img;
	}
	if (e.cover == maxps2::CoverSource::UserPicture && !e.coverPath.empty()) {
		img = [[NSImage alloc] initWithContentsOfFile:NS(e.coverPath)];
	}
	if (!img) {
		img = DrawCover(e);
	}
	[Cache() setObject:img forKey:key];
	return img;
}

void ForgetCachedCover(const std::string &gameId) {
	// Keys include the title, so a rename or new picture misses the cache anyway; clear all to free memory.
	(void)gameId;
	[Cache() removeAllObjects];
}

BOOL SetUserCover(maxps2::LibraryEntry &e, NSString *picturePath, NSString **error) {
	NSImage *img = [[NSImage alloc] initWithContentsOfFile:picturePath];
	if (!img) {
		if (error) {
			*error = @"That file isn't a picture macOS can open (PNG, JPEG, TIFF, GIF, BMP and HEIC on newer macOS work).";
		}
		return NO;
	}
	const BOOL gif = [picturePath.pathExtension.lowercaseString isEqualToString:@"gif"];
	// A new file name each time, so a cover already on screen is never half-overwritten.
	NSString *name = [NSString stringWithFormat:@"%@-%lld", NS(e.id), (long long)([NSDate date].timeIntervalSince1970 * 1000)];
	NSString *dst = [[NS([AppModel shared].data.CoversDir()) stringByAppendingPathComponent:name]
		stringByAppendingPathExtension:gif ? @"gif" : @"png"];
	BOOL written;
	if (gif) {
		// GIFs are kept as they are, so they keep moving.
		written = [[NSFileManager defaultManager] copyItemAtPath:picturePath toPath:dst error:nil];
	} else {
		NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
		written = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:dst atomically:YES];
	}
	if (written && !e.coverPath.empty()) {
		[[NSFileManager defaultManager] removeItemAtPath:NS(e.coverPath) error:nil];
	}
	if (!written) {
		if (error) {
			*error = @"Maxps2 couldn't save the picture in its covers folder.";
		}
		return NO;
	}
	e.cover = maxps2::CoverSource::UserPicture;
	e.coverPath = Std(dst);
	ForgetCachedCover(e.id);
	return YES;
}

void ResetCover(maxps2::LibraryEntry &e) {
	if (!e.coverPath.empty()) {
		[[NSFileManager defaultManager] removeItemAtPath:NS(e.coverPath) error:nil];
	}
	e.cover = maxps2::CoverSource::Generated;
	e.coverPath.clear();
	ForgetCachedCover(e.id);
}
