// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the start-up chime (made in code, no sound files) and the optional home-screen music.
#pragma once
#import <Cocoa/Cocoa.h>

void PlayStartupChime(void);
void PlayUiSound(NSString *name); // "select", "back"
// Starts, stops or updates the home music from the settings (the user's own audio file).
void UpdateHomeMusic(BOOL dashboardVisible);
