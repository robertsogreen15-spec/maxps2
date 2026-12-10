// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Mod Center. For PSP games: cheats (CWCheat files that PPSSPP reads) and texture packs.
// PS2 games have none: the Play! emulator core doesn't support cheats or texture packs.
#pragma once
#import <Cocoa/Cocoa.h>

@interface ModCenterPage : NSObject
- (instancetype)initWithWindow:(NSWindow *)window rebuild:(void (^)(void))rebuild;
- (CGFloat)buildIn:(NSView *)doc width:(CGFloat)width status:(NSTextField *)status;
@property(nonatomic, copy) NSString *selectedGameId;
@end
