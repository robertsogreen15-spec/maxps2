// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: first-time setup. Name and picture, a look, and where the games are.
#pragma once
#import <Cocoa/Cocoa.h>

@interface SetupWindowController : NSWindowController
- (instancetype)initWithCompletion:(void (^)(NSArray<NSString *> *gameFolders))done;
@end
