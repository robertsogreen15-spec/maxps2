// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: USB and Bluetooth game controllers through IOKit HID (works on macOS 10.12 with DualShock 4,
// DualSense, Xbox 360 pads with the 360Controller driver, and most generic USB pads).
#pragma once
#import <Foundation/Foundation.h>

#include "maxps2/LibretroHost.h"

extern NSString *const Maxps2ControllersChangedNotification;

@interface GamepadManager : NSObject
+ (instancetype)shared;
- (void)start;
- (NSArray<NSString *> *)connectedNames;
// Combined state of the first controller (player 1). Thread safe.
- (maxps2::PadState)padState;
- (BOOL)hasController;
// Called on the main thread when the PS / Xbox Guide button is pressed (opens the pause menu).
@property(nonatomic, copy) void (^guideHandler)(void);
@end
