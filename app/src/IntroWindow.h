// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the start-up video, full screen, skipped with a click, a key or any controller button.
#pragma once
#import <Cocoa/Cocoa.h>

// Calls done when the video ends or is skipped (straight away if it's turned off or missing).
void PlayIntroVideo(void (^done)(void));
