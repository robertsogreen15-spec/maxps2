// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: game covers. A picture the user chose, or one drawn from the game's title and system.
#pragma once
#import <Cocoa/Cocoa.h>

#include "maxps2/Library.h"

NSImage *CoverFor(const maxps2::LibraryEntry &e);
NSSize CoverSizeFor(maxps2::GameSystem s); // Box shape: PS2 DVD case or PSP UMD case
// Copies the user's picture into Maxps2's covers folder and points the game at it.
BOOL SetUserCover(maxps2::LibraryEntry &e, NSString *picturePath, NSString **error);
void ResetCover(maxps2::LibraryEntry &e);
void ForgetCachedCover(const std::string &gameId);
