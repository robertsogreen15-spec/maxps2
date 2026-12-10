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
