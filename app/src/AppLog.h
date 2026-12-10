// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: a plain log file (~/Library/Application Support/Maxps2/logs/maxps2.log) for problem reports.
#pragma once
#import <Foundation/Foundation.h>

void AppLogStart(NSString *logsDir);
void AppLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *AppLogPath(void);
// YES when the last session didn't close normally (it crashed or was force-quit).
BOOL AppLogLastSessionCrashed(void);
void AppLogCleanExit(void);

// Start-up and play markers, so a crash that keeps happening can't lock the person out.
// YES when the last start-up never reached the dashboard (Maxps2 then starts in safe mode).
BOOL AppLogLastStartupFailed(void);
void AppLogStartupFinished(void);
// Title of the game that was running when Maxps2 last stopped unexpectedly, or nil.
NSString *AppLogLastCrashGame(void);
void AppLogGameStarted(NSString *title);
void AppLogGameStopped(void);
