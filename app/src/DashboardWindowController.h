// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the main window. Home (tile dashboard), the game library grid, milestones, and importing games.
#pragma once
#import <Cocoa/Cocoa.h>

@interface DashboardWindowController : NSWindowController <NSWindowDelegate, NSSearchFieldDelegate>
- (void)rebuild;
- (IBAction)addGamesFolder:(id)sender;
- (IBAction)addGameFiles:(id)sender;
- (IBAction)rescanLibrary:(id)sender;
- (void)rescanLibraryQuietly;
- (void)playGameWithId:(NSString *)gameId;
- (void)importFromVolume:(NSString *)volumePath;
// For the automated UI check: "home", "entertainment", "mods", "games".
- (void)showPageNamed:(NSString *)name;
@end
