// SPDX-License-Identifier: GPL-3.0-or-later
#import "AppModel.h"
#import "AppLog.h"

#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#include <sys/sysctl.h>

NSString *const Maxps2LibraryChangedNotification = @"Maxps2LibraryChanged";
NSString *const Maxps2SettingsChangedNotification = @"Maxps2SettingsChanged";

NSString *NS(const std::string &s) {
	NSString *r = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
	return r ?: @"";
}

std::string Std(NSString *s) {
	const char *c = s.UTF8String;
	return c ? std::string(c) : std::string();
}

namespace {
std::string Sysctl(const char *name) {
	size_t len = 0;
	if (sysctlbyname(name, nullptr, &len, nullptr, 0) != 0 || len == 0) {
		return "";
	}
	std::string s(len, '\0');
	sysctlbyname(name, &s[0], &len, nullptr, 0);
	while (!s.empty() && s.back() == '\0') {
		s.pop_back();
	}
	return s;
}
template <typename T> T SysctlNum(const char *name) {
	T v = 0;
	size_t len = sizeof(v);
	sysctlbyname(name, &v, &len, nullptr, 0);
	return v;
}

// Asks OpenGL which graphics chip and driver this Mac has (4.1 core profile, the same one the games use).
void ReadGpu(maxps2::HardwareProfile *hw) {
	CGLPixelFormatAttribute attrs[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
									   kCGLPFAAccelerated, (CGLPixelFormatAttribute)0};
	CGLPixelFormatObj pf = nullptr;
	GLint n = 0;
	if (CGLChoosePixelFormat(attrs, &pf, &n) != kCGLNoError || !pf) {
		CGLPixelFormatAttribute sw[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
										(CGLPixelFormatAttribute)0};
		if (CGLChoosePixelFormat(sw, &pf, &n) != kCGLNoError || !pf) {
			return;
		}
	}
	CGLContextObj ctx = nullptr;
	CGLCreateContext(pf, nullptr, &ctx);
	CGLDestroyPixelFormat(pf);
	if (!ctx) {
		return;
	}
	CGLContextObj prev = CGLGetCurrentContext();
	CGLSetCurrentContext(ctx);
	if (const GLubyte *r = glGetString(GL_RENDERER)) {
		hw->gpu = reinterpret_cast<const char *>(r);
	}
	if (const GLubyte *v = glGetString(GL_VERSION)) {
		hw->glVersion = reinterpret_cast<const char *>(v);
	}
	CGLSetCurrentContext(prev);
	CGLDestroyContext(ctx);
}
} // namespace

@implementation AppModel {
	std::unique_ptr<maxps2::DataFolder> _data;
	std::unique_ptr<maxps2::Library> _library;
	maxps2::Settings _settings;
	maxps2::TitleDatabase _titles;
	maxps2::HardwareProfile _hw;
	BOOL _scanning;
}

+ (instancetype)shared {
	static AppModel *model;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		model = [[AppModel alloc] init];
	});
	return model;
}

- (instancetype)init {
	if ((self = [super init])) {
		NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
		NSString *root = [dirs.firstObject stringByAppendingPathComponent:@"Maxps2"];
		_data = std::make_unique<maxps2::DataFolder>(Std(root));
		_data->Create();
		AppLogStart(NS(_data->LogsDir()));

		std::string err;
		if (!maxps2::LoadSettings(_data->SettingsFile(), &_settings, &err)) {
			AppLog(@"Settings: %@", NS(err));
		}
		_titles.LoadTsv(_data->TitleDatabaseFile());
		_library = std::make_unique<maxps2::Library>(_data->LibraryFile());
		_library->SetTitleDatabase(&_titles);
		if (!_library->Load(&err)) {
			AppLog(@"Library: %@", NS(err));
		}

		_hw.model = Sysctl("hw.model");
		_hw.cpu = Sysctl("machdep.cpu.brand_string");
		_hw.physicalCores = SysctlNum<int32_t>("hw.physicalcpu");
		_hw.logicalCores = SysctlNum<int32_t>("hw.logicalcpu");
		_hw.memoryBytes = SysctlNum<uint64_t>("hw.memsize");
		NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
		_hw.osVersion = Std([NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion,
														  (long)v.patchVersion]);
		ReadGpu(&_hw);
		AppLog(@"Mac: %@, %@, %d cores, %@ memory, %@ (%@), macOS %@", NS(_hw.model), NS(_hw.cpu), _hw.physicalCores,
			   NS(maxps2::FormatBytes(_hw.memoryBytes)), NS(_hw.gpu), NS(_hw.glVersion), NS(_hw.osVersion));
		AppLog(@"This Mac is rated %s for Maxps2", maxps2::TierName(maxps2::ClassifyHardware(_hw)));
	}
	return self;
}

- (maxps2::Library &)library {
	return *_library;
}
- (maxps2::Settings &)settings {
	return _settings;
}
- (const maxps2::DataFolder &)data {
	return *_data;
}
- (const maxps2::HardwareProfile &)hardware {
	return _hw;
}

- (void)saveLibrary {
	std::string err;
	if (!_library->Save(&err)) {
		AppLog(@"Couldn't save the library: %@", NS(err));
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:Maxps2LibraryChangedNotification object:self];
}

- (void)saveSettingsQuietly {
	std::string err;
	if (!maxps2::SaveSettings(_data->SettingsFile(), _settings, &err)) {
		AppLog(@"Couldn't save settings: %@", NS(err));
	}
}

- (void)saveSettings {
	std::string err;
	if (!maxps2::SaveSettings(_data->SettingsFile(), _settings, &err)) {
		AppLog(@"Couldn't save settings: %@", NS(err));
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:Maxps2SettingsChangedNotification object:self];
}

- (NSString *)coresFolder {
	NSString *inBundle = [[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"cores"];
	if ([[NSFileManager defaultManager] fileExistsAtPath:inBundle]) {
		return inBundle;
	}
	// Developer builds: cores next to the app.
	return [[NSBundle mainBundle].bundlePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"cores"];
}

- (NSString *)corePathFor:(maxps2::GameSystem)system {
	NSString *name = system == maxps2::GameSystem::PS2 ? @"play_libretro.dylib" : @"ppsspp_libretro.dylib";
	NSString *p = [[self coresFolder] stringByAppendingPathComponent:name];
	return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil;
}

- (NSString *)coreNameFor:(maxps2::GameSystem)system {
	return system == maxps2::GameSystem::PS2 ? @"Play!" : @"PPSSPP";
}

- (void)prepareCoreSystemFolder {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *src = [[self coresFolder] stringByAppendingPathComponent:@"PPSSPP"];
	NSString *dst = [NS(_data->CoreSystemDir()) stringByAppendingPathComponent:@"PPSSPP"];
	NSString *stamp = [dst stringByAppendingPathComponent:@".maxps2-version"];
	NSString *want = @MAXPS2_VERSION;
	NSString *have = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:nil];
	if (![fm fileExistsAtPath:src] || [have isEqualToString:want]) {
		return;
	}
	[fm removeItemAtPath:dst error:nil];
	NSError *e = nil;
	if ([fm copyItemAtPath:src toPath:dst error:&e]) {
		[want writeToFile:stamp atomically:YES encoding:NSUTF8StringEncoding error:nil];
		AppLog(@"Installed PPSSPP data files");
	} else {
		AppLog(@"Couldn't copy PPSSPP data files: %@", e.localizedDescription);
	}
}

- (std::string)effectivePresetFor:(const maxps2::LibraryEntry &)entry {
	if (entry.preset != "default" && maxps2::FindPreset(entry.preset)) {
		return entry.preset;
	}
	const std::string &def =
		entry.info.system == maxps2::GameSystem::PS2 ? _settings.defaultPresetPs2 : _settings.defaultPresetPsp;
	if (def != "auto" && maxps2::FindPreset(def)) {
		return def;
	}
	return maxps2::RecommendedPreset(_hw, entry.info.system);
}

- (void)scanFolders:(NSArray<NSString *> *)folders
		   progress:(void (^)(NSString *))progress
			   done:(void (^)(maxps2::ScanReport))done {
	if (_scanning) {
		return;
	}
	_scanning = YES;
	// Scan a copy so the windows can keep reading the library meanwhile, then swap it in.
	auto copy = std::make_shared<maxps2::Library>(*_library);
	std::vector<std::string> paths;
	for (NSString *f in folders) {
		paths.push_back(Std(f));
	}
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		maxps2::ScanReport total;
		for (const auto &p : paths) {
			auto r = copy->ScanFolder(p, 6, [&](const std::string &file) {
				// A block made inside a C++ lambda captures the lambda's references as references, so using
				// `progress` directly here pointed at memory that was gone by the time the main queue ran it
				// (Maxps2 0.1.0 crashed on start-up after adding a game). Copy it into a local first.
				void (^report)(NSString *) = progress;
				if (report) {
					NSString *name = NS(maxps2::FileNameOf(file));
					dispatch_async(dispatch_get_main_queue(), ^{
						report(name);
					});
				}
				return true;
			});
			total.added += r.added;
			total.alreadyInLibrary += r.alreadyInLibrary;
			total.duplicates += r.duplicates;
			total.filesLooked += r.filesLooked;
			total.problems.insert(total.problems.end(), r.problems.begin(), r.problems.end());
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			*self->_library = *copy;
			self->_library->SetTitleDatabase(&self->_titles);
			self->_scanning = NO;
			AppLog(@"Scan: %d added, %d already there, %zu problems", total.added, total.alreadyInLibrary,
				   total.problems.size());
			[self saveLibrary];
			if (done) {
				done(total);
			}
		});
	});
}

- (void)addFiles:(NSArray<NSString *> *)files done:(void (^)(int, NSArray<NSString *> *))done {
	int added = 0;
	NSMutableArray *problems = [NSMutableArray array];
	for (NSString *f in files) {
		std::string err;
		bool dup = false;
		const std::string id = _library->AddFile(Std(f), &err, &dup);
		if (id.empty()) {
			[problems addObject:[NSString stringWithFormat:@"%@: %@", f.lastPathComponent, NS(err)]];
		} else {
			added++;
		}
	}
	[self saveLibrary];
	if (done) {
		done(added, problems);
	}
}

- (NSImage *)profilePicture {
	if (!_settings.profilePicture.empty()) {
		NSImage *img = [[NSImage alloc] initWithContentsOfFile:NS(_settings.profilePicture)];
		if (img) {
			return img;
		}
	}
	return [NSImage imageNamed:NSImageNameUser];
}

- (void)setProfilePictureFrom:(NSString *)path {
	NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
	if (!img) {
		return;
	}
	// Keep a 256x256 copy, so the original can move or be deleted.
	NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
																	pixelsWide:256
																	pixelsHigh:256
																 bitsPerSample:8
															   samplesPerPixel:4
																	  hasAlpha:YES
																	  isPlanar:NO
																colorSpaceName:NSCalibratedRGBColorSpace
																   bytesPerRow:0
																  bitsPerPixel:0];
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
	const NSSize s = img.size;
	const CGFloat side = MIN(s.width, s.height);
	[img drawInRect:NSMakeRect(0, 0, 256, 256)
		   fromRect:NSMakeRect((s.width - side) / 2, (s.height - side) / 2, side, side)
		  operation:NSCompositingOperationCopy
		   fraction:1];
	[NSGraphicsContext restoreGraphicsState];
	NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
	NSString *dst = [NS(_data->Root()) stringByAppendingPathComponent:@"profile.png"];
	if ([png writeToFile:dst atomically:YES]) {
		_settings.profilePicture = Std(dst);
		[self saveSettings];
	}
}

@end
