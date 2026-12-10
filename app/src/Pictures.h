// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the user's own pictures and GIFs, for any tile, sidebar item, the background and the Dock icon.
// Each place has a slot key ("home:psp", "nav:Home", "background"...). Files are copied into Maxps2's
// pictures folder as they are, so GIFs keep their animation.
#pragma once
#import <Cocoa/Cocoa.h>

NSString *PicturePathForSlot(NSString *slot); // nil when the slot has no picture of the user's
NSImage *PictureForSlot(NSString *slot);
BOOL IsAnimatedPicture(NSString *path);       // GIF with more than one frame
// Copies the picture in and remembers it for the slot (saves settings). Returns the stored path, or nil.
NSString *SetPictureForSlot(NSString *slot, NSString *sourcePath, NSString **error);
void ResetPictureForSlot(NSString *slot);
// Asks for a picture or GIF, then calls done with the chosen path (main thread). nil = cancelled.
void ChoosePicture(NSWindow *window, NSString *message, void (^done)(NSString *path));
// Adds "Change Picture…" and "Use Default Picture" for a slot to a menu. "changed" runs after either.
void AddPictureMenuItems(NSMenu *menu, NSString *slot, NSWindow *window, void (^changed)(void));

// Shows a picture, animating GIFs, cropped to fill its frame (like a cover), with rounded corners.
@interface PictureView : NSView
@property(nonatomic, copy) NSString *path; // A file; GIFs animate
@property(nonatomic, strong) NSImage *image; // Or a still image
@property(nonatomic, assign) CGFloat cornerRadius;
@property(nonatomic, assign) BOOL fit;       // YES: show it whole instead of cropping
@property(nonatomic, assign) CGFloat alphaValueForPicture;
@end

void ApplyAppIcon(void); // The user's Dock icon picture, or the built-in one
