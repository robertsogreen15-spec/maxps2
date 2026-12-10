// SPDX-License-Identifier: GPL-3.0-or-later
// maxps2-headless: runs a game through Maxps2's player engine without a window, for automated tests.
//   maxps2-headless --core ppsspp_libretro.dylib --game test.prx --frames 600 --screenshot out.png
//                   [--system DIR] [--saves DIR] [--option key=value]... [--press start@120]...
//                   [--state-test]
// Prints a JSON summary. Exit code 0 when the game loaded and ran every frame.
#include "HeadlessGl.h"

#include "maxps2/LibretroHost.h"
#include "maxps2/Presets.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#include <stb/stb_image_write.h>

#include <chrono>
#include <thread>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

using namespace maxps2;

namespace {

class CountingAudio final : public AudioSink {
public:
	void Start(double rate) override { rate_ = rate; }
	void Push(const int16_t *frames, size_t count) override {
		for (size_t i = 0; i < count * 2; i++) {
			if (frames[i] != 0) {
				nonSilent_++;
			}
		}
		total_ += count;
	}
	void Stop() override {}
	double rate_ = 0;
	uint64_t total_ = 0, nonSilent_ = 0;
};

std::string JsonEscape(const std::string &s) {
	std::string o;
	for (char c : s) {
		if (c == '"' || c == '\\') {
			o += '\\';
			o += c;
		} else if (static_cast<unsigned char>(c) < 0x20) {
			o += ' ';
		} else {
			o += c;
		}
	}
	return o;
}

} // namespace

int main(int argc, char **argv) {
	std::string core, game, shot, systemDir = "/tmp/maxps2-system", saveDir = "/tmp/maxps2-saves";
	int frames = 300;
	int startDelayMs = 0;
	std::string preset;
	int dispW = 1280, dispH = 720;
	bool stateTest = false, verbose = false;
	std::map<std::string, std::string> options;
	std::vector<std::pair<int, PadButton>> presses;
	const std::map<std::string, PadButton> names = {
		{"start", PadButton::Start}, {"select", PadButton::Select}, {"cross", PadButton::B}, {"circle", PadButton::A},
		{"square", PadButton::Y},    {"triangle", PadButton::X},    {"up", PadButton::Up},   {"down", PadButton::Down},
		{"left", PadButton::Left},   {"right", PadButton::Right}};
	for (int i = 1; i < argc; i++) {
		const std::string a = argv[i];
		auto next = [&]() { return i + 1 < argc ? std::string(argv[++i]) : std::string(); };
		if (a == "--core") {
			core = next();
		} else if (a == "--game") {
			game = next();
		} else if (a == "--frames") {
			frames = std::stoi(next());
		} else if (a == "--screenshot") {
			shot = next();
		} else if (a == "--system") {
			systemDir = next();
		} else if (a == "--saves") {
			saveDir = next();
		} else if (a == "--display") {
			const std::string v = next();
			const size_t x = v.find('x');
			if (x != std::string::npos) {
				dispW = std::stoi(v.substr(0, x));
				dispH = std::stoi(v.substr(x + 1));
			}
		} else if (a == "--preset") {
			preset = next(); // The app's own option set for this preset (game system from the core's name)
		} else if (a == "--start-delay-ms") {
			startDelayMs = std::stoi(next()); // Wait before the first frame, like the app (audio start-up etc.)
		} else if (a == "--state-test") {
			stateTest = true;
		} else if (a == "--verbose") {
			verbose = true;
		} else if (a == "--option") {
			const std::string kv = next();
			const size_t eq = kv.find('=');
			if (eq != std::string::npos) {
				options[kv.substr(0, eq)] = kv.substr(eq + 1);
			}
		} else if (a == "--press") {
			const std::string p = next();
			const size_t at = p.find('@');
			auto it = names.find(p.substr(0, at));
			if (it != names.end() && at != std::string::npos) {
				presses.push_back({std::stoi(p.substr(at + 1)), it->second});
			}
		}
	}
	if (core.empty() || game.empty()) {
		std::fprintf(stderr, "usage: maxps2-headless --core CORE --game GAME [--frames N] [--screenshot PNG]\n");
		return 2;
	}
	auto gl = CreateHeadlessGl(dispW, dispH);
	if (!gl) {
		std::printf("{\"ok\":false,\"stage\":\"opengl\"}\n");
		return 1;
	}
	CountingAudio audio;
	LibretroHost host;
	std::vector<std::string> log;
	host.SetLogger([&](int, const std::string &m) {
		log.push_back(m);
		if (verbose) {
			std::fprintf(stderr, "[core] %s\n", m.c_str());
		}
	});
	std::string err;
	MakeDirs(systemDir);
	MakeDirs(saveDir);
	if (!host.LoadCore(core, systemDir, saveDir, &err)) {
		std::printf("{\"ok\":false,\"stage\":\"core\",\"error\":\"%s\"}\n", JsonEscape(err).c_str());
		return 1;
	}
	if (!preset.empty()) {
		const GameSystem sys = core.find("ppsspp") != std::string::npos ? GameSystem::PSP : GameSystem::PS2;
		auto merged = CoreOptionsFor(sys, preset, options);
		options.swap(merged);
	}
	host.SetOptionValues(options);
	if (!host.LoadGame(game, gl.get(), &audio, &err)) {
		std::printf("{\"ok\":false,\"stage\":\"game\",\"error\":\"%s\",\"renderer\":\"%s\"}\n", JsonEscape(err).c_str(),
					JsonEscape(gl->Renderer()).c_str());
		for (const auto &l : log) {
			std::fprintf(stderr, "%s\n", l.c_str());
		}
		return 1;
	}
	if (startDelayMs > 0) {
		std::this_thread::sleep_for(std::chrono::milliseconds(startDelayMs));
	}
	const auto t0 = std::chrono::steady_clock::now();
	bool stateOk = !stateTest;
	size_t stateBytes = 0;
	for (int f = 0; f < frames; f++) {
		PadState pad;
		for (const auto &p : presses) {
			if (f >= p.first && f < p.first + 6) {
				pad.buttons[static_cast<int>(p.second)] = true;
			}
		}
		host.SetPad(0, pad);
		host.RunFrame();
		if (stateTest && f == frames / 2) {
			std::vector<uint8_t> st;
			stateOk = host.SaveState(&st) && host.LoadState(st);
			stateBytes = st.size();
		}
	}
	const double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
	bool shotOk = false;
	uint64_t nonBlack = 0;
	if (!shot.empty()) {
		std::vector<uint8_t> px;
		int w = 0, h = 0;
		if (host.Screenshot(&px, &w, &h)) {
			for (size_t i = 0; i < px.size(); i += 4) {
				if (px[i] > 8 || px[i + 1] > 8 || px[i + 2] > 8) {
					nonBlack++;
				}
			}
			shotOk = stbi_write_png(shot.c_str(), w, h, 4, px.data(), w * 4) != 0;
		}
	}
	const FrameStats &s = host.Stats();
	std::printf("{\"ok\":true,\"core\":\"%s %s\",\"renderer\":\"%s\",\"hw\":%s,\"frames\":%llu,\"seconds\":%.2f,"
				"\"emulated_fps\":%.1f,\"core_fps\":%.2f,\"picture\":\"%dx%d\",\"frames_drawn\":%llu,"
				"\"audio_frames\":%llu,\"audio_nonsilent_samples\":%llu,\"sample_rate\":%.0f,\"screenshot\":%s,"
				"\"nonblack_pixels\":%llu,\"state_test\":%s,\"state_bytes\":%zu,\"rejected_options\":%zu}\n",
				JsonEscape(host.CoreName()).c_str(), JsonEscape(host.CoreVersion()).c_str(),
				JsonEscape(gl->Renderer()).c_str(), host.UsesHardwareRendering() ? "true" : "false",
				static_cast<unsigned long long>(s.frames), secs, s.frames / std::max(secs, 0.001), s.coreFps, s.width,
				s.height, static_cast<unsigned long long>(s.videoFramesDrawn),
				static_cast<unsigned long long>(audio.total_), static_cast<unsigned long long>(audio.nonSilent_),
				audio.rate_, shotOk ? "true" : "false", static_cast<unsigned long long>(nonBlack),
				stateTest ? (stateOk ? "\"pass\"" : "\"fail\"") : "\"skipped\"", stateBytes, host.RejectedOptions().size());
	for (const auto &r : host.RejectedOptions()) {
		std::fprintf(stderr, "rejected option: %s\n", r.c_str());
	}
	host.UnloadGame();
	return 0;
}
