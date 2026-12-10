// SPDX-License-Identifier: GPL-3.0-or-later
// Loads a libretro core and prints what it reports, proving the dylib links and initialises.
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

struct retro_system_info {
	const char *library_name;
	const char *library_version;
	const char *valid_extensions;
	int need_fullpath;
	int block_extract;
};

int main(int argc, char **argv) {
	if (argc < 2) {
		return 2;
	}
	void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
	if (!h) {
		printf("FAIL %s: %s\n", argv[1], dlerror());
		return 1;
	}
	void (*info)(struct retro_system_info *) = (void (*)(struct retro_system_info *))dlsym(h, "retro_get_system_info");
	unsigned (*api)(void) = (unsigned (*)(void))dlsym(h, "retro_api_version");
	if (!info || !api) {
		printf("FAIL %s: not a libretro core\n", argv[1]);
		return 1;
	}
	struct retro_system_info si;
	memset(&si, 0, sizeof(si));
	info(&si);
	printf("OK %s: %s %s, API %u, extensions %s\n", argv[1], si.library_name, si.library_version, api(),
		   si.valid_extensions ? si.valid_extensions : "");
	return 0;
}
