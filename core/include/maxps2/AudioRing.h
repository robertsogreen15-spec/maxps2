// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: the sound buffer between the emulation thread (writes) and the Mac's audio output (reads).
#pragma once

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace maxps2 {

class AudioRing {
public:
	// capacityFrames: stereo frames held at most. When full, the oldest sound is dropped (keeps latency bounded).
	explicit AudioRing(size_t capacityFrames = 4096) : buf_(capacityFrames * 2) {}

	void Clear() {
		std::lock_guard<std::mutex> l(m_);
		read_ = write_ = size_ = 0;
	}

	void Push(const int16_t *frames, size_t count) {
		std::lock_guard<std::mutex> l(m_);
		const size_t cap = buf_.size() / 2;
		if (count > cap) {
			frames += (count - cap) * 2;
			count = cap;
		}
		if (size_ + count > cap) {
			const size_t drop = size_ + count - cap;
			read_ = (read_ + drop) % cap;
			size_ -= drop;
			dropped_ += drop;
		}
		for (size_t i = 0; i < count; i++) {
			buf_[write_ * 2] = frames[i * 2];
			buf_[write_ * 2 + 1] = frames[i * 2 + 1];
			write_ = (write_ + 1) % cap;
		}
		size_ += count;
	}

	// Fills `count` frames; any shortfall is silence. Returns frames that came from the buffer.
	size_t Pull(int16_t *out, size_t count, float volume = 1.0f) {
		std::lock_guard<std::mutex> l(m_);
		const size_t cap = buf_.size() / 2;
		const size_t n = std::min(count, size_);
		for (size_t i = 0; i < n; i++) {
			out[i * 2] = Scale(buf_[read_ * 2], volume);
			out[i * 2 + 1] = Scale(buf_[read_ * 2 + 1], volume);
			read_ = (read_ + 1) % cap;
		}
		size_ -= n;
		if (n < count) {
			std::memset(out + n * 2, 0, (count - n) * 2 * sizeof(int16_t));
			underruns_++;
		}
		return n;
	}

	size_t Buffered() const {
		std::lock_guard<std::mutex> l(m_);
		return size_;
	}
	uint64_t Dropped() const { return dropped_; }
	uint64_t Underruns() const { return underruns_; }

private:
	static int16_t Scale(int16_t s, float v) {
		if (v >= 0.999f) {
			return s;
		}
		return static_cast<int16_t>(static_cast<float>(s) * std::max(0.0f, v));
	}
	mutable std::mutex m_;
	std::vector<int16_t> buf_;
	size_t read_ = 0, write_ = 0, size_ = 0;
	uint64_t dropped_ = 0, underruns_ = 0;
};

} // namespace maxps2
