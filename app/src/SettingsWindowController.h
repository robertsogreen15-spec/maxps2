// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Settings. Profile, look and sound, game folders, performance defaults, controls, saved data
// (back up and restore), storage, and About.
#pragma once
#import <Cocoa/Cocoa.h>

@interface SettingsWindowController : NSWindowController <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
+ (instancetype)shared;
@end
