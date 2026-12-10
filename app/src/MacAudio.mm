// SPDX-License-Identifier: GPL-3.0-or-later
#import "MacAudio.h"
#import "AppLog.h"

#include <algorithm>

void MacAudio::Start(double sampleRate) {
	Stop();
	rate_ = sampleRate > 0 ? sampleRate : 48000;
	ring_.Clear();
	AudioStreamBasicDescription f = {};
	f.mSampleRate = rate_;
	f.mFormatID = kAudioFormatLinearPCM;
	f.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
	f.mChannelsPerFrame = 2;
	f.mBitsPerChannel = 16;
	f.mBytesPerFrame = 4;
	f.mFramesPerPacket = 1;
	f.mBytesPerPacket = 4;
	OSStatus st = AudioQueueNewOutput(&f, &MacAudio::Callback, this, nullptr, kCFRunLoopCommonModes, 0, &queue_);
	if (st != noErr) {
		AppLog(@"Sound output couldn't start (Core Audio error %d); the game will run without sound.", (int)st);
		queue_ = nullptr;
		return;
	}
	// Three buffers that together hold about the chosen latency.
	framesPerBuffer_ = std::max<size_t>(256, static_cast<size_t>(rate_ * latencyMs_ / 1000.0 / 3));
	for (int i = 0; i < 3; i++) {
		AudioQueueBufferRef b = nullptr;
		if (AudioQueueAllocateBuffer(queue_, static_cast<UInt32>(framesPerBuffer_ * 4), &b) == noErr) {
			b->mAudioDataByteSize = static_cast<UInt32>(framesPerBuffer_ * 4);
			memset(b->mAudioData, 0, b->mAudioDataByteSize);
			AudioQueueEnqueueBuffer(queue_, b, 0, nullptr);
		}
	}
	st = AudioQueueStart(queue_, nullptr);
	AppLog(@"Sound: %.0f Hz, %zu frames per buffer, start %d", rate_, framesPerBuffer_, (int)st);
}

void MacAudio::Push(const int16_t *frames, size_t count) {
	ring_.Push(frames, count);
}

void MacAudio::Callback(void *user, AudioQueueRef q, AudioQueueBufferRef buf) {
	auto *self = static_cast<MacAudio *>(user);
	const size_t frames = buf->mAudioDataBytesCapacity / 4;
	const float vol = self->muted_ ? 0.0f : self->volume_.load();
	self->ring_.Pull(static_cast<int16_t *>(buf->mAudioData), frames, vol);
	buf->mAudioDataByteSize = static_cast<UInt32>(frames * 4);
	AudioQueueEnqueueBuffer(q, buf, 0, nullptr);
}

void MacAudio::Stop() {
	if (queue_) {
		AudioQueueStop(queue_, true);
		AudioQueueDispose(queue_, true);
		queue_ = nullptr;
	}
}
