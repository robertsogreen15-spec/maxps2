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
static NSString *g_startingPath;
static NSString *g_playingPath;
static BOOL g_lastStartupFailed;
static NSString *g_lastCrashGame;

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
	g_startingPath = [logsDir stringByAppendingPathComponent:@".starting"];
	g_playingPath = [logsDir stringByAppendingPathComponent:@".playing"];
	g_lastStartupFailed = [[NSFileManager defaultManager] fileExistsAtPath:g_startingPath];
	if (g_lastCrashed) {
		g_lastCrashGame = [NSString stringWithContentsOfFile:g_playingPath encoding:NSUTF8StringEncoding error:nil];
		if (!g_lastCrashGame.length) {
			g_lastCrashGame = g_lastCrashed && [[NSFileManager defaultManager] fileExistsAtPath:g_playingPath] ? @"a game" : nil;
		}
	}
	[[NSFileManager defaultManager] removeItemAtPath:g_playingPath error:nil];
	[@"" writeToFile:g_startingPath atomically:NO encoding:NSUTF8StringEncoding error:nil];
	// Keep the previous session's log as maxps2-previous.log.
	NSString *prev = [logsDir stringByAppendingPathComponent:@"maxps2-previous.log"];
	[[NSFileManager defaultManager] removeItemAtPath:prev error:nil];
	[[NSFileManager defaultManager] moveItemAtPath:g_logPath toPath:prev error:nil];
	g_logFd = open(g_logPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
	g_queue = dispatch_queue_create("maxps2.log", DISPATCH_QUEUE_SERIAL);
	// backtrace() loads libraries the first time it runs; doing that inside a crash handler can hang the
	// process (it then never quits and can't be opened again), so warm it up now. Run the handler on its own
	// stack so a stack overflow still gets logged.
	void *warm[4];
	backtrace(warm, 4);
	static char altStack[64 * 1024];
	stack_t ss = {};
	ss.ss_sp = altStack;
	ss.ss_size = sizeof altStack;
	sigaltstack(&ss, nullptr);
	for (int sig : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT}) {
		struct sigaction sa = {};
		sa.sa_handler = OnSignal;
		sa.sa_flags = SA_ONSTACK | SA_RESETHAND;
		sigemptyset(&sa.sa_mask);
		sigaction(sig, &sa, nullptr);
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
	// Written straight away (one append per line), so the last lines before a crash are in the file.
	if (g_logFd >= 0) {
		write(g_logFd, data.bytes, data.length);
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
	[[NSFileManager defaultManager] removeItemAtPath:g_startingPath error:nil];
}

BOOL AppLogLastStartupFailed(void) {
	return g_lastStartupFailed;
}

void AppLogStartupFinished(void) {
	[[NSFileManager defaultManager] removeItemAtPath:g_startingPath error:nil];
}

NSString *AppLogLastCrashGame(void) {
	return g_lastCrashGame;
}

void AppLogGameStarted(NSString *title) {
	[(title.length ? title : @"a game") writeToFile:g_playingPath atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

void AppLogGameStopped(void) {
	[[NSFileManager defaultManager] removeItemAtPath:g_playingPath error:nil];
}
