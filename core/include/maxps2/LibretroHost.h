// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: runs a libretro emulator core (Play! for PS2, PPSSPP for PSP) behind a small C++ interface.
// Platform code supplies the OpenGL context, the audio output and the controller state.
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <vector>

namespace maxps2 {

// The PS2/PSP-style buttons every pad maps onto (same order as libretro's joypad ids).
enum class PadButton : int {
	B = 0, Y = 1, Select = 2, Start = 3, Up = 4, Down = 5, Left = 6, Right = 7,
	A = 8, X = 9, L1 = 10, R1 = 11, L2 = 12, R2 = 13, L3 = 14, R3 = 15, Count = 16
};

struct PadState {
	bool buttons[static_cast<int>(PadButton::Count)] = {};
	int16_t leftX = 0, leftY = 0, rightX = 0, rightY = 0; // -32768..32767
};

// The OpenGL context the core draws into. Implemented per platform (NSOpenGLContext, CGL, GLX).
class GlContext {
public:
	virtual ~GlContext() = default;
	virtual bool MakeCurrent() = 0;
	virtual void *GetProcAddress(const char *name) = 0;
	// The framebuffer the picture should end up in (0 for a window's default framebuffer).
	virtual unsigned DisplayFramebuffer() { return 0; }
	virtual void DisplaySize(int *w, int *h) = 0;
	virtual void SwapBuffers() = 0;
};

class AudioSink {
public:
	virtual ~AudioSink() = default;
	virtual void Start(double sampleRate) = 0;
	// Interleaved stereo 16-bit frames.
	virtual void Push(const int16_t *frames, size_t count) = 0;
	virtual void Stop() = 0;
};

struct CoreOption {
	std::string key, description, defaultValue;
	std::vector<std::string> values;
};

struct FrameStats {
	uint64_t frames = 0;
	double lastFrameMs = 0;   // Time retro_run took
	double avgFrameMs = 0;    // Moving average of the above
	double coreFps = 0;       // The rate the game wants (e.g. 59.94)
	int width = 0, height = 0; // Last picture size
	uint64_t audioFrames = 0;
	uint64_t videoFramesDrawn = 0; // Frames where the core produced a picture (not duped)
};

class LibretroHost {
public:
	using LogFn = std::function<void(int level, const std::string &msg)>;

	LibretroHost();
	~LibretroHost();
	LibretroHost(const LibretroHost &) = delete;
	LibretroHost &operator=(const LibretroHost &) = delete;

	// systemDir holds the core's own data files; saveDir gets memory cards and PSP saves.
	bool LoadCore(const std::string &dylibPath, const std::string &systemDir, const std::string &saveDir,
				  std::string *error);
	void SetOptionValues(const std::map<std::string, std::string> &values); // Before or after LoadGame
	bool LoadGame(const std::string &gamePath, GlContext *gl, AudioSink *audio, std::string *error);
	void RunFrame();
	// Draws the last picture again (window resized while paused).
	void Redraw();
	void Reset();
	void UnloadGame();
	// Shuts the core down (retro_deinit). The library stays mapped: cores with their own threads and C++
	// statics aren't always safe to dlclose, and loading it again later just reuses it.
	void UnloadCore();

	// Save states, in memory and to files.
	bool SaveState(std::vector<uint8_t> *out);
	bool LoadState(const std::vector<uint8_t> &in);
	bool SaveStateFile(const std::string &path, std::string *error);
	bool LoadStateFile(const std::string &path, std::string *error);

	void SetPad(int port, const PadState &state);
	void SetFastForward(bool on) { fastForward_ = on; }
	void SetLogger(LogFn fn) { log_ = std::move(fn); }
	// Keep the picture's shape when drawing into the display (true) or stretch it (false).
	void SetKeepAspect(bool keep) { keepAspect_ = keep; }

	// Reads back the last picture as top-down RGBA (for screenshots and the smoke test).
	bool Screenshot(std::vector<uint8_t> *rgba, int *w, int *h);
	// Reads the next picture back the moment the core hands it over (call from the emulation thread).
	// More reliable than Screenshot() between frames: some cores reuse their framebuffer as soon as a frame ends.
	using CaptureFn = std::function<void(const std::vector<uint8_t> &rgba, int w, int h)>;
	void CaptureNextFrame(CaptureFn fn) { captures_.push_back(std::move(fn)); }

	const std::string &CoreName() const { return coreName_; }
	const std::string &CoreVersion() const { return coreVersion_; }
	const std::string &ValidExtensions() const { return validExtensions_; }
	const std::vector<CoreOption> &Options() const { return options_; }
	// Option values the caller asked for that the core doesn't declare, or values it doesn't accept.
	const std::vector<std::string> &RejectedOptions() const { return rejected_; }
	const FrameStats &Stats() const { return stats_; }
	double SampleRate() const { return sampleRate_; }
	double AspectRatio() const { return aspect_; }
	bool GameLoaded() const { return gameLoaded_; }
	bool UsesHardwareRendering() const { return hwRender_; }
	const std::vector<std::string> &Messages() const { return messages_; } // On-screen messages from the core

	// libretro callbacks land here (the C API has no user pointer, so one host is active at a time).
	bool Environment(unsigned cmd, void *data);
	void Video(const void *data, unsigned w, unsigned h, size_t pitch);
	void AudioBatch(const int16_t *data, size_t frames);
	int16_t InputState(unsigned port, unsigned device, unsigned index, unsigned id);
	uintptr_t CurrentFramebuffer() const { return fbo_; }

private:
	struct Api;
	void Log(int level, const std::string &msg);
	bool CreateFramebuffer(unsigned w, unsigned h);
	void DestroyFramebuffer();
	void Present(unsigned w, unsigned h);
	void PresentSoftware(const void *data, unsigned w, unsigned h, size_t pitch);
	void ApplyRequestedOptions();

	Api *api_;
	void *lib_ = nullptr;
	std::string coreName_, coreVersion_, validExtensions_;
	std::string systemDir_, saveDir_;
	bool needFullpath_ = true;

	std::vector<CoreOption> options_;
	std::map<std::string, std::string> requested_;
	std::map<std::string, std::string> current_;
	std::vector<std::string> rejected_;
	std::atomic<bool> optionsDirty_{false};

	GlContext *gl_ = nullptr;
	AudioSink *audio_ = nullptr;
	bool hwRender_ = false;
	bool bottomLeft_ = true;
	bool wantDepth_ = false, wantStencil_ = false;
	unsigned fbo_ = 0, fboTex_ = 0, fboDepth_ = 0, fboW_ = 0, fboH_ = 0;
	unsigned swTex_ = 0, swFbo_ = 0;
	int pixelFormat_ = 0; // 0RGB1555, XRGB8888, RGB565
	unsigned lastW_ = 0, lastH_ = 0;
	bool lastWasSoftware_ = false;
	double aspect_ = 4.0 / 3.0;
	double sampleRate_ = 48000.0;
	bool keepAspect_ = true;
	bool fastForward_ = false;
	bool gameLoaded_ = false;

	std::mutex padMutex_;
	PadState pads_[2];
	FrameStats stats_;
	std::vector<std::string> messages_;
	std::vector<CaptureFn> captures_;
	std::vector<uint8_t> gameData_;
	LogFn log_;
};

} // namespace maxps2
