// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the clickable tiles of the dashboard (game covers, shortcuts, movies). Any tile can show the user's
// own picture or GIF in place of its drawn art.
#pragma once
#import <Cocoa/Cocoa.h>

@interface TileView : NSView
@property(nonatomic, strong) NSImage *image;
@property(nonatomic, copy) NSString *title, *subtitle, *badge;
@property(nonatomic, strong) NSColor *fill;
@property(nonatomic, assign) BOOL dimmed, big;
@property(nonatomic, copy) void (^onClick)(void);
@property(nonatomic, copy) void (^onDoubleClick)(void);
@property(nonatomic, strong) NSMenu *contextMenu;
// The user's picture or GIF for this tile (fills the art area; GIFs move). Set after the frame.
@property(nonatomic, copy) NSString *picturePath;
@end


