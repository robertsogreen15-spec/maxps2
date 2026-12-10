// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the user's 3D avatar (a .glb from 360sona or similar), drawn with SceneKit and animated in place.
// Drag to turn it around.
#pragma once
#import <Cocoa/Cocoa.h>

@interface AvatarView : NSView
// Loads the avatar from settings (or the one inside the app). NO with a reason if it can't.
- (BOOL)loadAvatar:(NSString **)error;
@property(nonatomic, copy) NSString *animation; // One of maxps2::AvatarAnimations()
- (void)pause:(BOOL)paused;
@end

NSString *AvatarFilePath(void); // The .glb in use
