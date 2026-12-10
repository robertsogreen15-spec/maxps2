// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: a game's page. Cover, details, play time, performance preset, compatibility, collections,
// save states, and the cover editor.
#pragma once
#import <Cocoa/Cocoa.h>

@interface GameWindowController : NSWindowController <NSWindowDelegate>
+ (void)showGame:(NSString *)gameId;
@end
