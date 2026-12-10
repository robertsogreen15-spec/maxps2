// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: plays the game's sound through Core Audio (AudioQueue, available on macOS 10.12).
#pragma once

#include "maxps2/AudioRing.h"
#include "maxps2/LibretroHost.h"

#include <AudioToolbox/AudioToolbox.h>
#include <atomic>

class MacAudio final : public maxps2::AudioSink {
public:
	explicit MacAudio(int latencyMs) : latencyMs_(latencyMs) {}
	~MacAudio() override { Stop(); }
	void Start(double sampleRate) override;
	void Push(const int16_t *frames, size_t count) override;
	void Stop() override;
	void SetVolume(float v) { volume_ = v; }
	void SetMuted(bool m) { muted_ = m; }
	size_t BufferedFrames() const { return ring_.Buffered(); }
	double SampleRate() const { return rate_; }
	uint64_t Underruns() const { return ring_.Underruns(); }

private:
	static void Callback(void *user, AudioQueueRef q, AudioQueueBufferRef buf);
	int latencyMs_;
	double rate_ = 48000;
	maxps2::AudioRing ring_{48000};
	AudioQueueRef queue_ = nullptr;
	std::atomic<float> volume_{1.0f};
	std::atomic<bool> muted_{false};
	size_t framesPerBuffer_ = 512;
};
