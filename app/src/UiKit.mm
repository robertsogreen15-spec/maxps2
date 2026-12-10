// SPDX-License-Identifier: GPL-3.0-or-later
#import "UiKit.h"
#import "AppModel.h"

NSColor *ThemeColor(uint32_t rgb) {
	return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
							   green:((rgb >> 8) & 0xFF) / 255.0
								blue:(rgb & 0xFF) / 255.0
							   alpha:1];
}

const maxps2::Theme &CurrentTheme(void) {
	return maxps2::FindTheme([AppModel shared].settings.theme);
}

NSTextField *MakeLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
	NSTextField *l = [[NSTextField alloc] initWithFrame:NSZeroRect];
	l.stringValue = text ?: @"";
	l.editable = NO;
	l.selectable = NO;
	l.bezeled = NO;
	l.drawsBackground = NO;
	l.font = [NSFont systemFontOfSize:size weight:weight];
	l.textColor = color ?: ThemeColor(CurrentTheme().text);
	l.lineBreakMode = NSLineBreakByTruncatingTail;
	[l sizeToFit];
	return l;
}

NSButton *MakeButton(NSString *title, id target, SEL action) {
	NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
	b.bezelStyle = NSBezelStyleRounded;
	return b;
}

NSButton *MakeCheckbox(NSString *title, BOOL on, id target, SEL action) {
	NSButton *b = [NSButton checkboxWithTitle:title target:target action:action];
	b.state = on ? NSOnState : NSOffState;
	return b;
}

NSPopUpButton *MakePopup(NSArray<NSString *> *items, id target, SEL action) {
	NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 200, 26) pullsDown:NO];
	[p addItemsWithTitles:items];
	p.target = target;
	p.action = action;
	return p;
}

NSView *MakePanel(NSRect frame, NSColor *color, CGFloat cornerRadius) {
	NSView *v = [[NSView alloc] initWithFrame:frame];
	v.wantsLayer = YES;
	v.layer.backgroundColor = color.CGColor;
	v.layer.cornerRadius = cornerRadius;
	return v;
}

NSString *FormatPlayTime(uint64_t s) {
	if (s < 60) {
		return s == 0 ? @"Not played yet" : @"Less than a minute";
	}
	const uint64_t h = s / 3600, m = (s % 3600) / 60;
	if (h == 0) {
		return [NSString stringWithFormat:@"%llu min", m];
	}
	return [NSString stringWithFormat:@"%llu h %llu min", h, m];
}

NSString *FormatDate(int64_t t) {
	if (t <= 0) {
		return @"Never";
	}
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.dateStyle = NSDateFormatterMediumStyle;
	df.timeStyle = NSDateFormatterShortStyle;
	df.doesRelativeDateFormatting = YES;
	return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

void ShowError(NSWindow *window, NSString *title, NSString *detail) {
	NSAlert *a = [[NSAlert alloc] init];
	a.alertStyle = NSAlertStyleWarning;
	a.messageText = title;
	a.informativeText = detail ?: @"";
	if (window) {
		[a beginSheetModalForWindow:window completionHandler:nil];
	} else {
		[a runModal];
	}
}

@implementation FlippedView
- (BOOL)isFlipped {
	return YES;
}
- (void)drawRect:(NSRect)dirty {
	if (self.backgroundColor) {
		[self.backgroundColor setFill];
		NSRectFill(dirty);
	}
}
@end
