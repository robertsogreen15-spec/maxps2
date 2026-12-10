// SPDX-License-Identifier: GPL-3.0-or-later
#import "Tiles.h"
#import "Pictures.h"
#import "UiKit.h"

@implementation TileView {
	BOOL _hover;
	NSTrackingArea *_track;
	PictureView *_picture;
	NSTextField *_overTitle, *_overSubtitle;
}
// The art area, in this view's (flipped) coordinates.
- (NSRect)artRect {
	NSRect b = NSInsetRect(self.bounds, 4, 4);
	const CGFloat labelH = (self.title.length && !self.big) ? (self.subtitle.length ? 40 : 22) : 0;
	return NSMakeRect(b.origin.x, b.origin.y, b.size.width, b.size.height - labelH);
}
- (void)setPicturePath:(NSString *)picturePath {
	_picturePath = [picturePath copy];
	[_picture removeFromSuperview];
	[_overTitle removeFromSuperview];
	[_overSubtitle removeFromSuperview];
	_picture = nil;
	_overTitle = _overSubtitle = nil;
	if (!_picturePath) {
		self.needsDisplay = YES;
		return;
	}
	_picture = [[PictureView alloc] initWithFrame:[self artRect]];
	_picture.cornerRadius = 10;
	_picture.path = _picturePath;
	_picture.alphaValueForPicture = self.dimmed ? 0.35 : 1;
	[self addSubview:_picture];
	if (self.big && self.title.length) {
		// Big shortcut tiles keep their name, on top of the picture.
		NSShadow *sh = [[NSShadow alloc] init];
		sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.9];
		sh.shadowBlurRadius = 4;
		NSRect art = [self artRect];
		_overTitle = MakeLabel(self.title, 20, NSFontWeightSemibold, [NSColor whiteColor]);
		_overTitle.shadow = sh;
		_overTitle.frame = NSMakeRect(art.origin.x + 16, NSMaxY(art) - 62, art.size.width - 24, 26);
		[self addSubview:_overTitle];
		if (self.subtitle.length) {
			_overSubtitle = MakeLabel(self.subtitle, 13, NSFontWeightRegular, [NSColor colorWithWhite:1 alpha:0.9]);
			_overSubtitle.shadow = sh;
			_overSubtitle.frame = NSMakeRect(art.origin.x + 16, NSMaxY(art) - 34, art.size.width - 24, 18);
			[self addSubview:_overSubtitle];
		}
	}
	self.needsDisplay = YES;
}
- (NSView *)hitTest:(NSPoint)point {
	// The picture and labels on top never take clicks from the tile.
	return NSPointInRect([self convertPoint:point fromView:self.superview], self.bounds) ? self : nil;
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
	NSRect art = [self artRect];
	const BOOL own = _picture != nil; // The user's picture covers the drawn art
	NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:art xRadius:10 yRadius:10];
	if (_hover) {
		NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(art, -3, -3) xRadius:12 yRadius:12];
		[ThemeColor(th.accent) setStroke];
		ring.lineWidth = 3;
		[ring stroke];
	}
	[NSGraphicsContext saveGraphicsState];
	[clip addClip];
	if (self.fill && !own) {
		[self.fill setFill];
		NSRectFill(art);
	}
	if (self.image && !own) {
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
	if (self.fill && self.big && self.title.length && !own) {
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
	if (self.badge.length && !own) {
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

