// SPDX-License-Identifier: GPL-3.0-or-later
#import "AppLog.h"

#include <csignal>
#include <initializer_list>
#include <cstdio>
#include <execinfo.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *g_logPath;
static NSString *g_markerPath;
static BOOL g_lastCrashed;
static int g_logFd = -1;
static dispatch_queue_t g_queue;

static void WriteCrash(const char *what) {
	if (g_logFd < 0) {
		return;
	}
	char buf[160];
	const int n = snprintf(buf, sizeof buf, "\n*** Maxps2 stopped unexpectedly: %s ***\n", what);
	write(g_logFd, buf, n);
	void *frames[64];
	const int count = backtrace(frames, 64);
	backtrace_symbols_fd(frames, count, g_logFd);
}

static void OnSignal(int sig) {
	WriteCrash(sig == SIGSEGV ? "SIGSEGV" : sig == SIGBUS ? "SIGBUS" : sig == SIGILL ? "SIGILL" : sig == SIGFPE ? "SIGFPE" : "SIGABRT");
	signal(sig, SIG_DFL);
	raise(sig);
}

static void OnException(NSException *e) {
	AppLog(@"Uncaught exception %@: %@\n%@", e.name, e.reason, e.callStackSymbols);
}

void AppLogStart(NSString *logsDir) {
	[[NSFileManager defaultManager] createDirectoryAtPath:logsDir withIntermediateDirectories:YES attributes:nil error:nil];
	g_logPath = [logsDir stringByAppendingPathComponent:@"maxps2.log"];
	g_markerPath = [logsDir stringByAppendingPathComponent:@".running"];
	g_lastCrashed = [[NSFileManager defaultManager] fileExistsAtPath:g_markerPath];
	[@"" writeToFile:g_markerPath atomically:NO encoding:NSUTF8StringEncoding error:nil];
	// Keep the previous session's log as maxps2-previous.log.
	NSString *prev = [logsDir stringByAppendingPathComponent:@"maxps2-previous.log"];
	[[NSFileManager defaultManager] removeItemAtPath:prev error:nil];
	[[NSFileManager defaultManager] moveItemAtPath:g_logPath toPath:prev error:nil];
	g_logFd = open(g_logPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
	g_queue = dispatch_queue_create("maxps2.log", DISPATCH_QUEUE_SERIAL);
	for (int sig : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT}) {
		signal(sig, OnSignal);
	}
	NSSetUncaughtExceptionHandler(OnException);
	NSDictionary *info = [NSBundle mainBundle].infoDictionary;
	AppLog(@"Maxps2 %@ started", info[@"CFBundleShortVersionString"] ?: @"(dev)");
}

void AppLog(NSString *format, ...) {
	va_list ap;
	va_start(ap, format);
	NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
	va_end(ap);
	NSDateFormatter *df = [[NSDateFormatter alloc] init];
	df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
	NSString *line = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:[NSDate date]], msg];
	NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
	fputs(line.UTF8String, stderr);
	if (g_logFd >= 0 && g_queue) {
		dispatch_async(g_queue, ^{
			write(g_logFd, data.bytes, data.length);
		});
	}
}

NSString *AppLogPath(void) {
	return g_logPath;
}

BOOL AppLogLastSessionCrashed(void) {
	return g_lastCrashed;
}

void AppLogCleanExit(void) {
	if (g_queue) {
		dispatch_sync(g_queue, ^{
		});
	}
	[[NSFileManager defaultManager] removeItemAtPath:g_markerPath error:nil];
}
