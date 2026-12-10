// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Entertainment Center. The user's own movie files (.mp4, .m4v, .mov) from folders they choose,
// with pictures, "continue watching" and a player that remembers where you stopped.
#pragma once
#import <Cocoa/Cocoa.h>

@interface EntertainmentPage : NSObject
- (instancetype)initWithWindow:(NSWindow *)window rebuild:(void (^)(void))rebuild;
// Lays the page out in doc (flipped) and returns the height used.
- (CGFloat)buildIn:(NSView *)doc width:(CGFloat)width status:(NSTextField *)status search:(NSString *)search;
@end
