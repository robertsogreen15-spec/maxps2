// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the app's shared state (library, settings, data folder) and the work every window needs.
#pragma once

#import <Cocoa/Cocoa.h>

#include "maxps2/DataFolder.h"
#include "maxps2/GameInfo.h"
#include "maxps2/Library.h"
#include "maxps2/Presets.h"
#include "maxps2/Settings.h"

#include <memory>
#include <string>

extern NSString *const Maxps2LibraryChangedNotification;
extern NSString *const Maxps2SettingsChangedNotification;

NSString *NS(const std::string &s);
std::string Std(NSString *s);

@interface AppModel : NSObject
+ (instancetype)shared;

- (maxps2::Library &)library;
- (maxps2::Settings &)settings;
- (const maxps2::DataFolder &)data;
- (const maxps2::HardwareProfile &)hardware;

// Safe mode: the last start-up crashed (or Option was held). No start-up video, avatar, background picture,
// automatic rescans or USB imports, so whatever broke start-up can't stop Maxps2 opening.
@property(nonatomic) BOOL safeMode;

- (void)saveLibrary;
- (void)saveSettings; // Also posts Maxps2SettingsChangedNotification
- (void)saveSettingsQuietly; // For small bookkeeping (movie positions, avatar animation): no window rebuilds

// Emulator core for a system, inside the app bundle (or next to it while developing). nil if missing.
- (NSString *)corePathFor:(maxps2::GameSystem)system;
- (NSString *)coreNameFor:(maxps2::GameSystem)system;
// Copies PPSSPP's data files into the data folder the first time (and after an update).
- (void)prepareCoreSystemFolder;

// The preset a game will use, with "default"/"auto" resolved for this Mac.
- (std::string)effectivePresetFor:(const maxps2::LibraryEntry &)entry;

// Scans in the background; `done` runs on the main thread.
- (void)scanFolders:(NSArray<NSString *> *)folders
		   progress:(void (^)(NSString *file))progress
			   done:(void (^)(maxps2::ScanReport report))done;
- (void)addFiles:(NSArray<NSString *> *)files done:(void (^)(int added, NSArray<NSString *> *problems))done;

- (NSImage *)profilePicture;
- (void)setProfilePictureFrom:(NSString *)path;
@end
