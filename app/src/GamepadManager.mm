// SPDX-License-Identifier: GPL-3.0-or-later
#import "GamepadManager.h"
#import "AppLog.h"

#include "maxps2/Gamepad.h"

#import <IOKit/hid/IOHIDLib.h>
#include <algorithm>
#include <map>
#include <memory>
#include <mutex>
#include <vector>

NSString *const Maxps2ControllersChangedNotification = @"Maxps2ControllersChanged";

namespace {
struct Pad {
	IOHIDDeviceRef device;
	std::unique_ptr<maxps2::GamepadState> state;
	std::string name;
	bool lastGuide = false;
};

int IntProperty(IOHIDDeviceRef d, CFStringRef key) {
	int v = 0;
	CFTypeRef ref = IOHIDDeviceGetProperty(d, key);
	if (ref && CFGetTypeID(ref) == CFNumberGetTypeID()) {
		CFNumberGetValue(static_cast<CFNumberRef>(ref), kCFNumberIntType, &v);
	}
	return v;
}

std::string StringProperty(IOHIDDeviceRef d, CFStringRef key) {
	CFTypeRef ref = IOHIDDeviceGetProperty(d, key);
	if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
		char buf[256] = {};
		CFStringGetCString(static_cast<CFStringRef>(ref), buf, sizeof buf, kCFStringEncodingUTF8);
		return buf;
	}
	return "";
}
} // namespace

@implementation GamepadManager {
	IOHIDManagerRef _manager;
	std::mutex _mutex;
	std::vector<Pad> _pads;
}

+ (instancetype)shared {
	static GamepadManager *m;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		m = [[GamepadManager alloc] init];
	});
	return m;
}

static void DeviceAdded(void *ctx, IOReturn, void *, IOHIDDeviceRef device) {
	GamepadManager *self = (__bridge GamepadManager *)ctx;
	const int vendor = IntProperty(device, CFSTR(kIOHIDVendorIDKey));
	const int product = IntProperty(device, CFSTR(kIOHIDProductIDKey));
	std::string name = StringProperty(device, CFSTR(kIOHIDProductKey));
	auto profile = maxps2::ProfileFor(static_cast<uint16_t>(vendor), static_cast<uint16_t>(product), name);
	{
		std::lock_guard<std::mutex> l(self->_mutex);
		Pad p;
		p.device = device;
		p.name = name.empty() ? profile.name : name;
		p.state = std::make_unique<maxps2::GamepadState>(profile);
		self->_pads.push_back(std::move(p));
	}
	AppLog(@"Controller connected: %s (%04x:%04x), layout %s", name.c_str(), vendor, product, profile.name.c_str());
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:Maxps2ControllersChangedNotification object:nil];
	});
}

static void DeviceRemoved(void *ctx, IOReturn, void *, IOHIDDeviceRef device) {
	GamepadManager *self = (__bridge GamepadManager *)ctx;
	{
		std::lock_guard<std::mutex> l(self->_mutex);
		self->_pads.erase(std::remove_if(self->_pads.begin(), self->_pads.end(),
										 [&](const Pad &p) { return p.device == device; }),
						  self->_pads.end());
	}
	AppLog(@"Controller disconnected");
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:Maxps2ControllersChangedNotification object:nil];
	});
}

static void ValueChanged(void *ctx, IOReturn, void *, IOHIDValueRef value) {
	GamepadManager *self = (__bridge GamepadManager *)ctx;
	IOHIDElementRef el = IOHIDValueGetElement(value);
	IOHIDDeviceRef device = IOHIDElementGetDevice(el);
	const uint32_t page = IOHIDElementGetUsagePage(el);
	const uint32_t usage = IOHIDElementGetUsage(el);
	const CFIndex v = IOHIDValueGetIntegerValue(value);
	bool guidePressed = false;
	{
		std::lock_guard<std::mutex> l(self->_mutex);
		for (Pad &p : self->_pads) {
			if (p.device != device) {
				continue;
			}
			if (page == kHIDPage_Button) {
				p.state->SetButton(static_cast<int>(usage), v != 0);
			} else if (page == kHIDPage_GenericDesktop) {
				if (usage == kHIDUsage_GD_Hatswitch) {
					const CFIndex min = IOHIDElementGetLogicalMin(el);
					const CFIndex max = IOHIDElementGetLogicalMax(el);
					// Hats with 4 positions (0..3) are scaled to the 8-position form.
					int pos = static_cast<int>(v - min);
					if (max - min == 3) {
						pos *= 2;
					}
					p.state->SetHat(v < min || v > max ? 8 : pos);
				} else if (usage >= kHIDUsage_GD_X && usage <= kHIDUsage_GD_Rz) {
					const double min = IOHIDElementGetLogicalMin(el);
					const double max = IOHIDElementGetLogicalMax(el);
					if (max > min) {
						const double unit = (v - min) / (max - min); // 0..1
						const auto &axes = p.state->Profile().axes;
						auto it = axes.find(static_cast<int>(usage));
						const bool trigger =
							it != axes.end() && (it->second == maxps2::Axis::L2 || it->second == maxps2::Axis::R2);
						p.state->SetAxis(static_cast<int>(usage), trigger ? unit : unit * 2 - 1);
					}
				} else if (usage >= kHIDUsage_GD_DPadUp && usage <= kHIDUsage_GD_DPadLeft) {
					// Some pads report the d-pad as separate generic-desktop usages.
					static const int dir[] = {0, 1, 3, 2}; // HID order: up, down, right, left
					p.state->SetDpad(dir[usage - kHIDUsage_GD_DPadUp], v != 0);
				}
			}
			const bool g = p.state->GuidePressed();
			guidePressed = g && !p.lastGuide;
			p.lastGuide = g;
		}
	}
	if (guidePressed) {
		dispatch_async(dispatch_get_main_queue(), ^{
			if (self.guideHandler) {
				self.guideHandler();
			}
		});
	}
}

- (void)start {
	if (_manager) {
		return;
	}
	_manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
	NSMutableArray *fixed = [NSMutableArray array];
	for (NSNumber *usage in @[ @(kHIDUsage_GD_GamePad), @(kHIDUsage_GD_Joystick), @(kHIDUsage_GD_MultiAxisController) ]) {
		[fixed addObject:@{@kIOHIDDeviceUsagePageKey : @(kHIDPage_GenericDesktop), @kIOHIDDeviceUsageKey : usage}];
	}
	IOHIDManagerSetDeviceMatchingMultiple(_manager, (__bridge CFArrayRef)fixed);
	IOHIDManagerRegisterDeviceMatchingCallback(_manager, DeviceAdded, (__bridge void *)self);
	IOHIDManagerRegisterDeviceRemovalCallback(_manager, DeviceRemoved, (__bridge void *)self);
	IOHIDManagerRegisterInputValueCallback(_manager, ValueChanged, (__bridge void *)self);
	IOHIDManagerScheduleWithRunLoop(_manager, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
	const IOReturn r = IOHIDManagerOpen(_manager, kIOHIDOptionsTypeNone);
	if (r != kIOReturnSuccess) {
		AppLog(@"Couldn't open game controllers (IOKit error 0x%x)", r);
	}
}

- (NSArray<NSString *> *)connectedNames {
	std::lock_guard<std::mutex> l(_mutex);
	NSMutableArray *names = [NSMutableArray array];
	for (const Pad &p : _pads) {
		[names addObject:[NSString stringWithFormat:@"%s (%s layout)", p.name.c_str(), p.state->Profile().name.c_str()]];
	}
	return names;
}

- (BOOL)hasController {
	std::lock_guard<std::mutex> l(_mutex);
	return !_pads.empty();
}

- (maxps2::PadState)padState {
	std::lock_guard<std::mutex> l(_mutex);
	return _pads.empty() ? maxps2::PadState() : _pads.front().state->State();
}

@end
