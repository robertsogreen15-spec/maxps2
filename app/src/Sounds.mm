// SPDX-License-Identifier: GPL-3.0-or-later
#import "Sounds.h"
#import "AppModel.h"

#include <cmath>
#include <vector>

namespace {
// Builds a 16-bit stereo WAV in memory from a list of (frequency, start, length) notes.
struct Note {
	double freq, start, length, gain;
};

NSData *Synth(const std::vector<Note> &notes, double total) {
	const int rate = 44100;
	const size_t frames = static_cast<size_t>(total * rate);
	std::vector<float> mix(frames * 2, 0.0f);
	for (const Note &n : notes) {
		const size_t s = static_cast<size_t>(n.start * rate);
		const size_t len = static_cast<size_t>(n.length * rate);
		for (size_t i = 0; i < len && s + i < frames; i++) {
			const double t = static_cast<double>(i) / rate;
			const double attack = std::min(1.0, t / 0.01);
			const double env = attack * std::exp(-3.2 * t / n.length);
			// A soft bell: fundamental plus quieter octave and fifth.
			const double v = std::sin(2 * M_PI * n.freq * t) + 0.35 * std::sin(2 * M_PI * n.freq * 2 * t) +
							 0.15 * std::sin(2 * M_PI * n.freq * 3 * t);
			const float sample = static_cast<float>(v * env * n.gain * 0.25);
			const double pan = 0.5 + 0.25 * std::sin(n.freq);
			mix[(s + i) * 2] += sample * static_cast<float>(1 - pan + 0.5);
			mix[(s + i) * 2 + 1] += sample * static_cast<float>(pan + 0.5);
		}
	}
	NSMutableData *wav = [NSMutableData data];
	auto u32 = [&](uint32_t v) { [wav appendBytes:&v length:4]; };
	auto u16 = [&](uint16_t v) { [wav appendBytes:&v length:2]; };
	const uint32_t dataBytes = static_cast<uint32_t>(frames * 4);
	[wav appendBytes:"RIFF" length:4];
	u32(36 + dataBytes);
	[wav appendBytes:"WAVEfmt " length:8];
	u32(16);
	u16(1);
	u16(2);
	u32(rate);
	u32(rate * 4);
	u16(4);
	u16(16);
	[wav appendBytes:"data" length:4];
	u32(dataBytes);
	for (float f : mix) {
		const int16_t s = static_cast<int16_t>(std::max(-1.0f, std::min(1.0f, f)) * 32000);
		[wav appendBytes:&s length:2];
	}
	return wav;
}

NSSound *g_chime, *g_select, *g_back, *g_music;
NSString *g_musicFile;
} // namespace

void PlayStartupChime(void) {
	const auto &st = [AppModel shared].settings;
	if (!st.startupSound) {
		return;
	}
	NSString *own = NS(st.startupSoundFile);
	NSSound *snd = nil;
	if (own.length && [[NSFileManager defaultManager] fileExistsAtPath:own]) {
		snd = [[NSSound alloc] initWithContentsOfFile:own byReference:YES];
	}
	if (!snd) {
		if (!g_chime) {
			// A short, soft two-note rise (0.1.0's five-note chord was too much).
			g_chime = [[NSSound alloc] initWithData:Synth({{392.00, 0.00, 0.9, 0.45}, {587.33, 0.12, 0.9, 0.35}}, 1.1)];
		}
		snd = g_chime;
	}
	snd.volume = static_cast<float>(st.soundVolume);
	[snd play];
}

void PlayUiSound(NSString *name) {
	const auto &st = [AppModel shared].settings;
	if (!st.menuSounds) {
		return;
	}
	if (!g_select) {
		g_select = [[NSSound alloc] initWithData:Synth({{1046.5, 0, 0.07, 0.25}}, 0.09)];
		g_back = [[NSSound alloc] initWithData:Synth({{783.99, 0, 0.07, 0.22}}, 0.09)];
	}
	NSSound *s = [name isEqualToString:@"back"] ? g_back : g_select;
	s.volume = static_cast<float>(st.soundVolume * 0.6);
	[s stop];
	[s play];
}

void UpdateHomeMusic(BOOL dashboardVisible) {
	const auto &st = [AppModel shared].settings;
	NSString *file = NS(st.homeMusicFile);
	const BOOL want = dashboardVisible && st.homeMusic && file.length > 0;
	if (!want) {
		[g_music stop];
		return;
	}
	if (!g_music || ![g_musicFile isEqualToString:file]) {
		[g_music stop];
		g_music = [[NSSound alloc] initWithContentsOfFile:file byReference:YES];
		g_music.loops = YES;
		g_musicFile = file;
	}
	g_music.volume = static_cast<float>(st.homeMusicVolume);
	if (!g_music.isPlaying) {
		[g_music play];
	}
}
