// SPDX-License-Identifier: GPL-3.0-or-later
#include "maxps2/LibretroHost.h"
#include "maxps2/Storage.h"
#include "maxps2/Util.h"

#include <libretro/libretro.h>

#ifdef __APPLE__
#define GL_SILENCE_DEPRECATION 1
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#else
#define GL_GLEXT_PROTOTYPES 1
#include <GL/gl.h>
#include <GL/glext.h>
#endif

#include <algorithm>
#include <chrono>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <pthread.h>
#include <fstream>

namespace maxps2 {

namespace {

LibretroHost *g_host = nullptr;

void *CurrentGlContextId() {
#ifdef __APPLE__
	return CGLGetCurrentContext();
#else
	return nullptr;
#endif
}

bool EnvCb(unsigned cmd, void *data) { return g_host ? g_host->Environment(cmd, data) : false; }
void VideoCb(const void *data, unsigned w, unsigned h, size_t pitch) {
	if (g_host) {
		g_host->Video(data, w, h, pitch);
	}
}
void AudioCb(int16_t l, int16_t r) {
	const int16_t s[2] = {l, r};
	if (g_host) {
		g_host->AudioBatch(s, 1);
	}
}
size_t AudioBatchCb(const int16_t *data, size_t frames) {
	if (g_host) {
		g_host->AudioBatch(data, frames);
	}
	return frames;
}
void InputPollCb() {}
int16_t InputStateCb(unsigned port, unsigned device, unsigned index, unsigned id) {
	return g_host ? g_host->InputState(port, device, index, id) : 0;
}
uintptr_t GetFramebufferCb() {
	const uintptr_t fb = g_host ? g_host->CurrentFramebuffer() : 0;
	static const bool trace = std::getenv("MAXPS2_GL_TRACE") != nullptr;
	static int traced = 0;
	if (trace && g_host && traced < 8) {
		traced++;
		char buf[200];
		snprintf(buf, sizeof buf, "GL fb query %d: returning %lu, is framebuffer %d, context %p, thread %p", traced,
				 static_cast<unsigned long>(fb), fb ? static_cast<int>(glIsFramebuffer(static_cast<GLuint>(fb))) : -1,
				 CurrentGlContextId(), reinterpret_cast<void *>(pthread_self()));
		std::string s(buf);
		g_host->Environment(0xFFFF0000u, &s);
	}
	return fb;
}
bool RumbleCb(unsigned, enum retro_rumble_effect, uint16_t) { return false; }

void LogCb(enum retro_log_level level, const char *fmt, ...) {
	char buf[2048];
	va_list ap;
	va_start(ap, fmt);
	std::vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	std::string s(buf);
	while (!s.empty() && (s.back() == '\n' || s.back() == '\r')) {
		s.pop_back();
	}
	if (g_host) {
		g_host->Environment(0xFFFF0000u, &s); // Private command: route to the host's logger.
		(void)level;
	}
}

} // namespace

struct LibretroHost::Api {
	void (*init)() = nullptr;
	void (*deinit)() = nullptr;
	unsigned (*api_version)() = nullptr;
	void (*get_system_info)(retro_system_info *) = nullptr;
	void (*get_system_av_info)(retro_system_av_info *) = nullptr;
	void (*set_environment)(retro_environment_t) = nullptr;
	void (*set_video_refresh)(retro_video_refresh_t) = nullptr;
	void (*set_audio_sample)(retro_audio_sample_t) = nullptr;
	void (*set_audio_sample_batch)(retro_audio_sample_batch_t) = nullptr;
	void (*set_input_poll)(retro_input_poll_t) = nullptr;
	void (*set_input_state)(retro_input_state_t) = nullptr;
	void (*set_controller_port_device)(unsigned, unsigned) = nullptr;
	void (*reset)() = nullptr;
	void (*run)() = nullptr;
	size_t (*serialize_size)() = nullptr;
	bool (*serialize)(void *, size_t) = nullptr;
	bool (*unserialize)(const void *, size_t) = nullptr;
	bool (*load_game)(const retro_game_info *) = nullptr;
	void (*unload_game)() = nullptr;
	retro_hw_context_reset_t contextReset = nullptr;
	retro_hw_context_reset_t contextDestroy = nullptr;
	bool initialised = false;
};

namespace {
GlContext *g_gl = nullptr;
retro_proc_address_t GetProcFromContext(const char *sym) {
	void *p = g_gl ? g_gl->GetProcAddress(sym) : nullptr;
	static const bool trace = std::getenv("MAXPS2_GL_TRACE") != nullptr;
	if (trace && g_host) {
		Dl_info info{};
		const char *image = (p && dladdr(p, &info) && info.dli_fname) ? info.dli_fname : "-";
		std::string s = std::string("GL proc ") + sym + (p ? " found in " : " missing ") + image;
		g_host->Environment(0xFFFF0000u, &s);
	}
	return reinterpret_cast<retro_proc_address_t>(p);
}
} // namespace

LibretroHost::LibretroHost() : api_(new Api) {}

LibretroHost::~LibretroHost() {
	UnloadCore();
	delete api_;
}

void LibretroHost::UnloadCore() {
	UnloadGame();
	if (api_->initialised && api_->deinit) {
		g_host = this;
		api_->deinit();
	}
	api_->initialised = false;
	lib_ = nullptr; // Not dlclose'd on purpose; see the header.
	if (g_host == this) {
		g_host = nullptr;
	}
}

void LibretroHost::Log(int level, const std::string &msg) {
	if (log_) {
		log_(level, msg);
	}
}

template <typename T> static bool Sym(void *lib, const char *name, T *out) {
	*out = reinterpret_cast<T>(dlsym(lib, name));
	return *out != nullptr;
}

bool LibretroHost::LoadCore(const std::string &path, const std::string &systemDir, const std::string &saveDir,
							std::string *error) {
	lib_ = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
	if (!lib_) {
		const char *e = dlerror();
		*error = std::string("The emulator couldn't be loaded: ") + (e ? e : "unknown reason");
		return false;
	}
	bool ok = Sym(lib_, "retro_init", &api_->init) && Sym(lib_, "retro_deinit", &api_->deinit) &&
			  Sym(lib_, "retro_api_version", &api_->api_version) &&
			  Sym(lib_, "retro_get_system_info", &api_->get_system_info) &&
			  Sym(lib_, "retro_get_system_av_info", &api_->get_system_av_info) &&
			  Sym(lib_, "retro_set_environment", &api_->set_environment) &&
			  Sym(lib_, "retro_set_video_refresh", &api_->set_video_refresh) &&
			  Sym(lib_, "retro_set_audio_sample", &api_->set_audio_sample) &&
			  Sym(lib_, "retro_set_audio_sample_batch", &api_->set_audio_sample_batch) &&
			  Sym(lib_, "retro_set_input_poll", &api_->set_input_poll) &&
			  Sym(lib_, "retro_set_input_state", &api_->set_input_state) &&
			  Sym(lib_, "retro_set_controller_port_device", &api_->set_controller_port_device) &&
			  Sym(lib_, "retro_reset", &api_->reset) && Sym(lib_, "retro_run", &api_->run) &&
			  Sym(lib_, "retro_serialize_size", &api_->serialize_size) &&
			  Sym(lib_, "retro_serialize", &api_->serialize) && Sym(lib_, "retro_unserialize", &api_->unserialize) &&
			  Sym(lib_, "retro_load_game", &api_->load_game) && Sym(lib_, "retro_unload_game", &api_->unload_game);
	if (!ok) {
		*error = "This file isn't a complete emulator core.";
		return false;
	}
	if (api_->api_version() != RETRO_API_VERSION) {
		*error = "The emulator core uses a different interface version.";
		return false;
	}
	systemDir_ = systemDir;
	saveDir_ = saveDir;
	MakeDirs(systemDir_);
	MakeDirs(saveDir_);

	retro_system_info si{};
	api_->get_system_info(&si);
	coreName_ = si.library_name ? si.library_name : "";
	coreVersion_ = si.library_version ? si.library_version : "";
	validExtensions_ = si.valid_extensions ? si.valid_extensions : "";
	needFullpath_ = si.need_fullpath;

	g_host = this;
	api_->set_environment(EnvCb);
	api_->set_video_refresh(VideoCb);
	api_->set_audio_sample(AudioCb);
	api_->set_audio_sample_batch(AudioBatchCb);
	api_->set_input_poll(InputPollCb);
	api_->set_input_state(InputStateCb);
	api_->init();
	api_->initialised = true;
	Log(RETRO_LOG_INFO, "Loaded " + coreName_ + " " + coreVersion_);
	return true;
}

void LibretroHost::SetOptionValues(const std::map<std::string, std::string> &values) {
	for (const auto &kv : values) {
		requested_[kv.first] = kv.second;
	}
	ApplyRequestedOptions();
}

void LibretroHost::ApplyRequestedOptions() {
	if (options_.empty()) {
		return; // Applied once the core declares its options.
	}
	rejected_.clear();
	for (const auto &kv : requested_) {
		auto it = std::find_if(options_.begin(), options_.end(), [&](const CoreOption &o) { return o.key == kv.first; });
		if (it == options_.end()) {
			rejected_.push_back(kv.first + " (not an option of this core)");
			continue;
		}
		if (!it->values.empty() && std::find(it->values.begin(), it->values.end(), kv.second) == it->values.end()) {
			rejected_.push_back(kv.first + "=" + kv.second + " (not an accepted value)");
			continue;
		}
		if (current_[kv.first] != kv.second) {
			current_[kv.first] = kv.second;
			optionsDirty_ = true;
		}
	}
	for (const auto &r : rejected_) {
		Log(RETRO_LOG_WARN, "Option skipped: " + r);
	}
}

bool LibretroHost::LoadGame(const std::string &gamePath, GlContext *gl, AudioSink *audio, std::string *error) {
	gl_ = gl;
	g_gl = gl;
	audio_ = audio;
	g_host = this;
	if (gl_) {
		gl_->MakeCurrent();
	}
	retro_game_info info{};
	info.path = gamePath.c_str();
	if (!needFullpath_) {
		std::ifstream in(gamePath, std::ios::binary);
		gameData_.assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
		info.data = gameData_.data();
		info.size = gameData_.size();
	}
	if (!api_->load_game(&info)) {
		*error = "The emulator couldn't start this game. It may be damaged, or not supported yet.";
		return false;
	}
	if (hwRender_ && !gl_) {
		*error = "This emulator needs OpenGL, which isn't available.";
		api_->unload_game();
		return false;
	}
	retro_system_av_info av{};
	api_->get_system_av_info(&av);
	sampleRate_ = av.timing.sample_rate > 0 ? av.timing.sample_rate : 48000.0;
	stats_.coreFps = av.timing.fps;
	aspect_ = av.geometry.aspect_ratio > 0 ? av.geometry.aspect_ratio
										   : static_cast<double>(av.geometry.base_width) / std::max(1u, av.geometry.base_height);
	if (hwRender_) {
		if (!CreateFramebuffer(std::max(av.geometry.max_width, 640u), std::max(av.geometry.max_height, 480u))) {
			*error = "The graphics card couldn't create the game's picture buffer.";
			api_->unload_game();
			return false;
		}
		if (api_->contextReset) {
			api_->contextReset();
		}
	}
	api_->set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
	if (audio_) {
		audio_->Start(sampleRate_);
	}
	gameLoaded_ = true;
	Log(RETRO_LOG_INFO, "Game loaded: " + FileNameOf(gamePath));
	return true;
}

void LibretroHost::RunFrame() {
	if (!gameLoaded_) {
		return;
	}
	g_host = this;
	g_gl = gl_;
	if (gl_) {
		gl_->MakeCurrent();
	}
	const auto t0 = std::chrono::steady_clock::now();
	api_->run();
	const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	stats_.frames++;
	stats_.lastFrameMs = ms;
	stats_.avgFrameMs = stats_.frames == 1 ? ms : stats_.avgFrameMs * 0.95 + ms * 0.05;
}

void LibretroHost::Redraw() {
	if (!gameLoaded_ || !gl_ || lastW_ == 0 || lastH_ == 0) {
		return;
	}
	gl_->MakeCurrent();
	const bool saved = bottomLeft_;
	if (lastWasSoftware_) {
		bottomLeft_ = false;
	}
	Present(lastW_, lastH_);
	bottomLeft_ = saved;
}

void LibretroHost::Reset() {
	if (gameLoaded_) {
		api_->reset();
	}
}

void LibretroHost::UnloadGame() {
	if (!gameLoaded_) {
		return;
	}
	g_host = this;
	if (gl_) {
		gl_->MakeCurrent();
	}
	if (hwRender_ && api_->contextDestroy) {
		api_->contextDestroy();
	}
	api_->unload_game();
	DestroyFramebuffer();
	if (audio_) {
		audio_->Stop();
	}
	gameLoaded_ = false;
	gameData_.clear();
}

bool LibretroHost::SaveState(std::vector<uint8_t> *out) {
	if (!gameLoaded_) {
		return false;
	}
	const size_t n = api_->serialize_size();
	if (n == 0) {
		return false;
	}
	out->resize(n);
	return api_->serialize(out->data(), n);
}

bool LibretroHost::LoadState(const std::vector<uint8_t> &in) {
	return gameLoaded_ && !in.empty() && api_->unserialize(in.data(), in.size());
}

bool LibretroHost::SaveStateFile(const std::string &path, std::string *error) {
	std::vector<uint8_t> data;
	if (!SaveState(&data)) {
		*error = "This game can't be saved right now. Try again in a moment.";
		return false;
	}
	return WriteTextFileAtomic(path, std::string(data.begin(), data.end()), error);
}

bool LibretroHost::LoadStateFile(const std::string &path, std::string *error) {
	std::string data;
	if (!ReadTextFile(path, &data)) {
		*error = "That saved state is missing.";
		return false;
	}
	if (!LoadState(std::vector<uint8_t>(data.begin(), data.end()))) {
		*error = "That saved state doesn't fit this game or this emulator version.";
		return false;
	}
	return true;
}

void LibretroHost::SetPad(int port, const PadState &state) {
	if (port < 0 || port > 1) {
		return;
	}
	std::lock_guard<std::mutex> lock(padMutex_);
	pads_[port] = state;
}

int16_t LibretroHost::InputState(unsigned port, unsigned device, unsigned index, unsigned id) {
	if (port > 1) {
		return 0;
	}
	std::lock_guard<std::mutex> lock(padMutex_);
	const PadState &p = pads_[port];
	if (device == RETRO_DEVICE_JOYPAD) {
		if (id == RETRO_DEVICE_ID_JOYPAD_MASK) {
			int16_t mask = 0;
			for (int i = 0; i < static_cast<int>(PadButton::Count); i++) {
				if (p.buttons[i]) {
					mask |= static_cast<int16_t>(1 << i);
				}
			}
			return mask;
		}
		return id < static_cast<unsigned>(PadButton::Count) && p.buttons[id] ? 1 : 0;
	}
	if (device == RETRO_DEVICE_ANALOG) {
		if (index == RETRO_DEVICE_INDEX_ANALOG_LEFT) {
			return id == RETRO_DEVICE_ID_ANALOG_X ? p.leftX : p.leftY;
		}
		if (index == RETRO_DEVICE_INDEX_ANALOG_RIGHT) {
			return id == RETRO_DEVICE_ID_ANALOG_X ? p.rightX : p.rightY;
		}
		if (index == RETRO_DEVICE_INDEX_ANALOG_BUTTON && id < static_cast<unsigned>(PadButton::Count)) {
			return p.buttons[id] ? 0x7FFF : 0;
		}
	}
	return 0;
}

void LibretroHost::AudioBatch(const int16_t *data, size_t frames) {
	stats_.audioFrames += frames;
	if (audio_ && !fastForward_) {
		audio_->Push(data, frames);
	}
}

static void CollectV1(const retro_core_option_definition *defs, std::vector<CoreOption> *out) {
	for (; defs && defs->key; defs++) {
		CoreOption o;
		o.key = defs->key;
		o.description = defs->desc ? defs->desc : "";
		o.defaultValue = defs->default_value ? defs->default_value : "";
		for (int i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && defs->values[i].value; i++) {
			o.values.push_back(defs->values[i].value);
		}
		if (o.defaultValue.empty() && !o.values.empty()) {
			o.defaultValue = o.values[0];
		}
		out->push_back(o);
	}
}

static void CollectV2(const retro_core_options_v2 *opts, std::vector<CoreOption> *out) {
	if (!opts) {
		return;
	}
	for (const retro_core_option_v2_definition *d = opts->definitions; d && d->key; d++) {
		CoreOption o;
		o.key = d->key;
		o.description = d->desc ? d->desc : "";
		o.defaultValue = d->default_value ? d->default_value : "";
		for (int i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && d->values[i].value; i++) {
			o.values.push_back(d->values[i].value);
		}
		if (o.defaultValue.empty() && !o.values.empty()) {
			o.defaultValue = o.values[0];
		}
		out->push_back(o);
	}
}

bool LibretroHost::Environment(unsigned cmd, void *data) {
	if (cmd == 0xFFFF0000u) { // Log routing from LogCb
		Log(RETRO_LOG_INFO, *static_cast<std::string *>(data));
		return true;
	}
	const unsigned base = cmd & ~static_cast<unsigned>(RETRO_ENVIRONMENT_EXPERIMENTAL);
	switch (base) {
	case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
		*static_cast<const char **>(data) = systemDir_.c_str();
		return true;
	case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
		*static_cast<const char **>(data) = saveDir_.c_str();
		return true;
	case RETRO_ENVIRONMENT_GET_CONTENT_DIRECTORY:
		*static_cast<const char **>(data) = systemDir_.c_str();
		return true;
	case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
		const auto fmt = *static_cast<const retro_pixel_format *>(data);
		if (fmt > RETRO_PIXEL_FORMAT_RGB565) {
			return false;
		}
		pixelFormat_ = fmt;
		return true;
	}
	case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
		*static_cast<unsigned *>(data) = RETRO_HW_CONTEXT_OPENGL_CORE;
		return true;
	case RETRO_ENVIRONMENT_SET_HW_RENDER: {
		auto *cb = static_cast<retro_hw_render_callback *>(data);
		const bool gl = cb->context_type == RETRO_HW_CONTEXT_OPENGL || cb->context_type == RETRO_HW_CONTEXT_OPENGL_CORE;
		if (!gl) {
			Log(RETRO_LOG_INFO, "Core asked for a graphics API other than OpenGL; declined.");
			return false;
		}
		// macOS offers 3.2 and 4.1 core profiles; anything up to 4.1 works.
		if (cb->context_type == RETRO_HW_CONTEXT_OPENGL_CORE &&
			(cb->version_major > 4 || (cb->version_major == 4 && cb->version_minor > 1))) {
			Log(RETRO_LOG_WARN, "Core asked for OpenGL " + std::to_string(cb->version_major) + "." +
									std::to_string(cb->version_minor) + "; macOS stops at 4.1.");
			return false;
		}
		hwRender_ = true;
		bottomLeft_ = cb->bottom_left_origin;
		wantDepth_ = cb->depth;
		wantStencil_ = cb->stencil;
		api_->contextReset = cb->context_reset;
		api_->contextDestroy = cb->context_destroy;
		cb->get_current_framebuffer = GetFramebufferCb;
		cb->get_proc_address = GetProcFromContext;
		return true;
	}
	case RETRO_ENVIRONMENT_SET_HW_SHARED_CONTEXT:
		return true;
	case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
		*static_cast<unsigned *>(data) = 2;
		return true;
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS:
		options_.clear();
		CollectV1(static_cast<const retro_core_option_definition *>(data), &options_);
		ApplyRequestedOptions();
		return true;
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL:
		options_.clear();
		CollectV1(static_cast<const retro_core_options_intl *>(data)->us, &options_);
		ApplyRequestedOptions();
		return true;
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2:
		options_.clear();
		CollectV2(static_cast<const retro_core_options_v2 *>(data), &options_);
		ApplyRequestedOptions();
		return true;
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL:
		options_.clear();
		CollectV2(static_cast<const retro_core_options_v2_intl *>(data)->us, &options_);
		ApplyRequestedOptions();
		return true;
	case RETRO_ENVIRONMENT_SET_VARIABLES: {
		options_.clear();
		for (auto *v = static_cast<const retro_variable *>(data); v && v->key; v++) {
			CoreOption o;
			o.key = v->key;
			std::string spec = v->value ? v->value : "";
			const size_t semi = spec.find(';');
			o.description = Trim(spec.substr(0, semi));
			if (semi != std::string::npos) {
				for (const auto &val : Split(Trim(spec.substr(semi + 1)), '|')) {
					o.values.push_back(val);
				}
			}
			o.defaultValue = o.values.empty() ? "" : o.values[0];
			options_.push_back(o);
		}
		ApplyRequestedOptions();
		return true;
	}
	case RETRO_ENVIRONMENT_GET_VARIABLE: {
		auto *v = static_cast<retro_variable *>(data);
		if (!v || !v->key) {
			return false;
		}
		auto cur = current_.find(v->key);
		if (cur != current_.end()) {
			v->value = cur->second.c_str();
			return true;
		}
		for (const auto &o : options_) {
			if (o.key == v->key) {
				current_[o.key] = o.defaultValue;
				v->value = current_[o.key].c_str();
				return true;
			}
		}
		v->value = nullptr;
		return false;
	}
	case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
		*static_cast<bool *>(data) = optionsDirty_.exchange(false);
		return true;
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY:
	case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK:
	case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
	case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
	case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL:
	case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
	case RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS:
	case RETRO_ENVIRONMENT_SET_MEMORY_MAPS:
	case RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO:
	case RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE:
	case RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS:
	case RETRO_ENVIRONMENT_SET_MINIMUM_AUDIO_LATENCY:
		return true;
	case RETRO_ENVIRONMENT_GET_CAN_DUPE:
		*static_cast<bool *>(data) = true;
		return true;
	case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
		static_cast<retro_log_callback *>(data)->log = LogCb;
		return true;
	case RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE:
		static_cast<retro_rumble_interface *>(data)->set_rumble_state = RumbleCb;
		return true;
	case RETRO_ENVIRONMENT_GET_INPUT_DEVICE_CAPABILITIES:
		*static_cast<uint64_t *>(data) = (1 << RETRO_DEVICE_JOYPAD) | (1 << RETRO_DEVICE_ANALOG);
		return true;
	case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
		return true;
	case RETRO_ENVIRONMENT_GET_LANGUAGE:
		*static_cast<unsigned *>(data) = RETRO_LANGUAGE_ENGLISH;
		return true;
	case RETRO_ENVIRONMENT_GET_USERNAME:
		*static_cast<const char **>(data) = "Player";
		return true;
	case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE:
		*static_cast<int *>(data) = 3;
		return true;
	case RETRO_ENVIRONMENT_GET_FASTFORWARDING:
		*static_cast<bool *>(data) = fastForward_;
		return true;
	case RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION:
		*static_cast<unsigned *>(data) = 1;
		return true;
	case RETRO_ENVIRONMENT_SET_MESSAGE: {
		const auto *m = static_cast<const retro_message *>(data);
		if (m && m->msg) {
			messages_.push_back(m->msg);
			Log(RETRO_LOG_INFO, std::string("Core message: ") + m->msg);
		}
		return true;
	}
	case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: {
		const auto *m = static_cast<const retro_message_ext *>(data);
		if (m && m->msg) {
			messages_.push_back(m->msg);
			Log(RETRO_LOG_INFO, std::string("Core message: ") + m->msg);
		}
		return true;
	}
	case RETRO_ENVIRONMENT_SET_GEOMETRY: {
		const auto *g = static_cast<const retro_game_geometry *>(data);
		if (g->aspect_ratio > 0) {
			aspect_ = g->aspect_ratio;
		}
		return true;
	}
	case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
		const auto *av = static_cast<const retro_system_av_info *>(data);
		stats_.coreFps = av->timing.fps;
		if (av->geometry.aspect_ratio > 0) {
			aspect_ = av->geometry.aspect_ratio;
		}
		if (av->timing.sample_rate > 0 && av->timing.sample_rate != sampleRate_) {
			sampleRate_ = av->timing.sample_rate;
			if (audio_) {
				audio_->Stop();
				audio_->Start(sampleRate_);
			}
		}
		if (hwRender_ && (av->geometry.max_width > fboW_ || av->geometry.max_height > fboH_)) {
			DestroyFramebuffer();
			CreateFramebuffer(av->geometry.max_width, av->geometry.max_height);
		}
		return true;
	}
	default:
		return false;
	}
}

bool LibretroHost::CreateFramebuffer(unsigned w, unsigned h) {
	if (!gl_) {
		return false;
	}
	gl_->MakeCurrent();
	glGenTextures(1, &fboTex_);
	glBindTexture(GL_TEXTURE_2D, fboTex_);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, static_cast<GLsizei>(w), static_cast<GLsizei>(h), 0, GL_RGBA,
				 GL_UNSIGNED_BYTE, nullptr);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
	glGenFramebuffers(1, &fbo_);
	glBindFramebuffer(GL_FRAMEBUFFER, fbo_);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, fboTex_, 0);
	if (wantDepth_ || wantStencil_) {
		glGenRenderbuffers(1, &fboDepth_);
		glBindRenderbuffer(GL_RENDERBUFFER, fboDepth_);
		glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, static_cast<GLsizei>(w), static_cast<GLsizei>(h));
		glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, fboDepth_);
	}
	const GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
	glBindFramebuffer(GL_FRAMEBUFFER, 0);
	fboW_ = w;
	fboH_ = h;
	if (status != GL_FRAMEBUFFER_COMPLETE) {
		Log(RETRO_LOG_ERROR, "Framebuffer incomplete: " + std::to_string(status));
		return false;
	}
	char where[120];
	snprintf(where, sizeof where, " (id %u, context %p, thread %p)", fbo_, CurrentGlContextId(),
			 reinterpret_cast<void *>(pthread_self()));
	Log(RETRO_LOG_INFO, "Game framebuffer " + std::to_string(w) + "x" + std::to_string(h) + where);
	return true;
}

void LibretroHost::DestroyFramebuffer() {
	if (!gl_) {
		return;
	}
	gl_->MakeCurrent();
	if (fbo_) {
		glDeleteFramebuffers(1, &fbo_);
	}
	if (fboTex_) {
		glDeleteTextures(1, &fboTex_);
	}
	if (fboDepth_) {
		glDeleteRenderbuffers(1, &fboDepth_);
	}
	if (swFbo_) {
		glDeleteFramebuffers(1, &swFbo_);
	}
	if (swTex_) {
		glDeleteTextures(1, &swTex_);
	}
	fbo_ = fboTex_ = fboDepth_ = swFbo_ = swTex_ = 0;
	fboW_ = fboH_ = 0;
}

void LibretroHost::Video(const void *data, unsigned w, unsigned h, size_t pitch) {
	if (!data) {
		return; // Duplicate frame: the last picture stays on screen.
	}
	stats_.videoFramesDrawn++;
	stats_.width = static_cast<int>(w);
	stats_.height = static_cast<int>(h);
	if (!gl_) {
		return;
	}
	static const bool trace = std::getenv("MAXPS2_GL_TRACE") != nullptr;
	if (trace && (stats_.videoFramesDrawn <= 5 || stats_.videoFramesDrawn % 120 == 0)) {
		GLint fb = -1, dfb = -1, rfb = -1, vp[4] = {};
		glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fb);
		glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &dfb);
		glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &rfb);
		glGetIntegerv(GL_VIEWPORT, vp);
		const GLenum err = glGetError();
		unsigned char px[4] = {};
		if (data == RETRO_HW_FRAME_BUFFER_VALID) {
			GLint pack = 0;
			glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &pack);
			glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
			glBindFramebuffer(GL_READ_FRAMEBUFFER, fbo_);
			glReadPixels(static_cast<GLint>(w / 2), static_cast<GLint>(h / 2), 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
			glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(rfb));
			glBindBuffer(GL_PIXEL_PACK_BUFFER, static_cast<GLuint>(pack));
		}
		char buf[256];
		snprintf(buf, sizeof buf,
				 "GL trace frame %llu: %s %ux%u, bound fb %d (draw %d read %d), ours %u (is fb %d), viewport %d,%d %dx%d, "
				 "err 0x%x, center %u,%u,%u,%u, context %p, thread %p",
				 static_cast<unsigned long long>(stats_.videoFramesDrawn),
				 data == RETRO_HW_FRAME_BUFFER_VALID ? "hw" : "sw", w, h, fb, dfb, rfb, fbo_,
				 fbo_ ? static_cast<int>(glIsFramebuffer(fbo_)) : -1, vp[0], vp[1], vp[2], vp[3], err, px[0], px[1], px[2],
				 px[3], CurrentGlContextId(), reinterpret_cast<void *>(pthread_self()));
		Log(RETRO_LOG_INFO, buf);
	}
	if (data == RETRO_HW_FRAME_BUFFER_VALID) {
		lastWasSoftware_ = false;
		Present(w, h);
	} else {
		lastWasSoftware_ = true;
		PresentSoftware(data, w, h, pitch);
	}
	if (!captures_.empty()) {
		std::vector<CaptureFn> todo;
		todo.swap(captures_);
		std::vector<uint8_t> rgba;
		int cw = 0, ch = 0;
		if (Screenshot(&rgba, &cw, &ch)) {
			for (auto &fn : todo) {
				fn(rgba, cw, ch);
			}
		} else {
			captures_.swap(todo);
		}
	}
}

void LibretroHost::PresentSoftware(const void *data, unsigned w, unsigned h, size_t pitch) {
	if (!swTex_) {
		glGenTextures(1, &swTex_);
		glGenFramebuffers(1, &swFbo_);
	}
	glBindTexture(GL_TEXTURE_2D, swTex_);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
	const int bpp = pixelFormat_ == RETRO_PIXEL_FORMAT_XRGB8888 ? 4 : 2;
	glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
	glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
	glPixelStorei(GL_UNPACK_ROW_LENGTH, static_cast<GLint>(pitch / bpp));
	if (pixelFormat_ == RETRO_PIXEL_FORMAT_XRGB8888) {
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, static_cast<GLsizei>(w), static_cast<GLsizei>(h), 0, GL_BGRA,
					 GL_UNSIGNED_INT_8_8_8_8_REV, data);
	} else if (pixelFormat_ == RETRO_PIXEL_FORMAT_RGB565) {
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB8, static_cast<GLsizei>(w), static_cast<GLsizei>(h), 0, GL_RGB,
					 GL_UNSIGNED_SHORT_5_6_5, data);
	} else {
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB5_A1, static_cast<GLsizei>(w), static_cast<GLsizei>(h), 0, GL_BGRA,
					 GL_UNSIGNED_SHORT_1_5_5_5_REV, data);
	}
	glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
	glBindFramebuffer(GL_FRAMEBUFFER, swFbo_);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, swTex_, 0);
	glBindFramebuffer(GL_FRAMEBUFFER, 0);
	// Software frames arrive top-down.
	const bool saved = bottomLeft_;
	const unsigned savedFbo = fbo_;
	bottomLeft_ = false;
	fbo_ = swFbo_;
	Present(w, h);
	fbo_ = savedFbo;
	bottomLeft_ = saved;
}

void LibretroHost::Present(unsigned w, unsigned h) {
	lastW_ = w;
	lastH_ = h;
	int dw = 0, dh = 0;
	gl_->DisplaySize(&dw, &dh);
	if (dw <= 0 || dh <= 0) {
		return;
	}
	int x0 = 0, y0 = 0, x1 = dw, y1 = dh;
	if (keepAspect_) {
		const double target = aspect_ > 0 ? aspect_ : static_cast<double>(w) / h;
		if (static_cast<double>(dw) / dh > target) {
			const int vw = static_cast<int>(dh * target + 0.5);
			x0 = (dw - vw) / 2;
			x1 = x0 + vw;
		} else {
			const int vh = static_cast<int>(dw / target + 0.5);
			y0 = (dh - vh) / 2;
			y1 = y0 + vh;
		}
	}
	const unsigned src = lastWasSoftware_ ? swFbo_ : fbo_;
	glBindFramebuffer(GL_DRAW_FRAMEBUFFER, gl_->DisplayFramebuffer());
	glDisable(GL_SCISSOR_TEST);
	glViewport(0, 0, dw, dh);
	glClearColor(0, 0, 0, 1);
	glClear(GL_COLOR_BUFFER_BIT);
	glBindFramebuffer(GL_READ_FRAMEBUFFER, src);
	if (bottomLeft_) {
		glBlitFramebuffer(0, 0, static_cast<GLint>(w), static_cast<GLint>(h), x0, y0, x1, y1, GL_COLOR_BUFFER_BIT,
						  GL_LINEAR);
	} else {
		glBlitFramebuffer(0, static_cast<GLint>(h), static_cast<GLint>(w), 0, x0, y0, x1, y1, GL_COLOR_BUFFER_BIT,
						  GL_LINEAR);
	}
	glBindFramebuffer(GL_FRAMEBUFFER, 0);
	gl_->SwapBuffers();
}

bool LibretroHost::Screenshot(std::vector<uint8_t> *rgba, int *w, int *h) {
	if (!gl_ || lastW_ == 0 || lastH_ == 0) {
		return false;
	}
	gl_->MakeCurrent();
	*w = static_cast<int>(lastW_);
	*h = static_cast<int>(lastH_);
	rgba->assign(static_cast<size_t>(*w) * *h * 4, 0);
	// Cores may leave a pixel-pack buffer or pack settings behind (PPSSPP reads back through PBOs); without
	// resetting them glReadPixels writes into the core's buffer and the screenshot comes out black.
	GLint packBuffer = 0, rowLength = 0, skipRows = 0, skipPixels = 0, alignment = 4;
	glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &packBuffer);
	glGetIntegerv(GL_PACK_ROW_LENGTH, &rowLength);
	glGetIntegerv(GL_PACK_SKIP_ROWS, &skipRows);
	glGetIntegerv(GL_PACK_SKIP_PIXELS, &skipPixels);
	glGetIntegerv(GL_PACK_ALIGNMENT, &alignment);
	glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
	glPixelStorei(GL_PACK_ROW_LENGTH, 0);
	glPixelStorei(GL_PACK_SKIP_ROWS, 0);
	glPixelStorei(GL_PACK_SKIP_PIXELS, 0);
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glBindFramebuffer(GL_READ_FRAMEBUFFER, lastWasSoftware_ ? swFbo_ : fbo_);
	glReadPixels(0, 0, *w, *h, GL_RGBA, GL_UNSIGNED_BYTE, rgba->data());
	glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
	glBindBuffer(GL_PIXEL_PACK_BUFFER, static_cast<GLuint>(packBuffer));
	glPixelStorei(GL_PACK_ROW_LENGTH, rowLength);
	glPixelStorei(GL_PACK_SKIP_ROWS, skipRows);
	glPixelStorei(GL_PACK_SKIP_PIXELS, skipPixels);
	glPixelStorei(GL_PACK_ALIGNMENT, alignment);
	// Cores leave alpha undefined (often 0); a screenshot is always opaque.
	for (size_t i = 3; i < rgba->size(); i += 4) {
		(*rgba)[i] = 255;
	}
	const bool flip = lastWasSoftware_ ? false : bottomLeft_;
	if (flip) {
		const size_t row = static_cast<size_t>(*w) * 4;
		for (int y = 0; y < *h / 2; y++) {
			std::swap_ranges(rgba->begin() + y * row, rgba->begin() + (y + 1) * row, rgba->begin() + (*h - 1 - y) * row);
		}
	}
	return true;
}

} // namespace maxps2
