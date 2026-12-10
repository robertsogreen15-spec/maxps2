// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: small helpers for building the windows in code, in the chosen theme's colours.
#pragma once
#import <Cocoa/Cocoa.h>

#include "maxps2/Settings.h"

NSColor *ThemeColor(uint32_t rgb);
const maxps2::Theme &CurrentTheme(void);

NSTextField *MakeLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color);
NSButton *MakeButton(NSString *title, id target, SEL action);
NSButton *MakeCheckbox(NSString *title, BOOL on, id target, SEL action);
NSPopUpButton *MakePopup(NSArray<NSString *> *items, id target, SEL action);
// A plain coloured view (layer backed).
NSView *MakePanel(NSRect frame, NSColor *color, CGFloat cornerRadius);
NSString *FormatPlayTime(uint64_t seconds);
NSString *FormatDate(int64_t unixSeconds); // "Never" for 0
void ShowError(NSWindow *window, NSString *title, NSString *detail);

// A view that draws its own background colour and uses top-left coordinates.
@interface FlippedView : NSView
@property(nonatomic, strong) NSColor *backgroundColor;
@end
