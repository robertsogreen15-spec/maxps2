#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the two emulator cores Maxps2 plays games with, as libretro dylibs for x86_64 macOS 10.12:
#   PPSSPP (PSP, GPL-2.0-or-later)  -> ppsspp_libretro.dylib
#   Play!  (PS2, BSD-2-Clause)      -> play_libretro.dylib
# Each links Maxps2's private static libc++ (build-runtime.sh) so it can load on macOS Sierra.
#
# Usage: build-cores.sh <ppsspp|play|all> <out-dir>
set -euo pipefail
WHICH="${1:?ppsspp|play|all}"
OUT="${2:?out dir}"
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=sierra-flags.sh
source "$HERE/sierra-flags.sh"
SRC="${CORES_SRC:-$PWD/.cores-src}"
mkdir -p "$SRC" "$OUT"
JOBS="$(sysctl -n hw.ncpu)"
# Warn (and count) whenever a core calls a macOS API newer than Sierra without checking first.
AVAIL="-Wunguarded-availability -Wunguarded-availability-new"

# macOS 10.12 ships zlib 1.2.8. Both cores call zlib 1.2.9+ functions (uncompress2, adler32_z, crc32_z), which
# would stop them loading on Sierra, so they get a private static zlib instead of the system one.
ZLIB_VER=1.3.1
ZLIB_PREFIX="$SRC/zlib-$ZLIB_VER-x86_64-10.12"
build_zlib() {
	[ -f "$ZLIB_PREFIX/lib/libz.a" ] && return 0
	curl -fsSL "https://github.com/madler/zlib/releases/download/v$ZLIB_VER/zlib-$ZLIB_VER.tar.gz" -o "$SRC/zlib.tgz"
	tar -xzf "$SRC/zlib.tgz" -C "$SRC"
	cmake -G Ninja -S "$SRC/zlib-$ZLIB_VER" -B "$SRC/build-zlib" -DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=10.12 -DCMAKE_INSTALL_PREFIX="$ZLIB_PREFIX" \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON
	cmake --build "$SRC/build-zlib" --target install
	rm -f "$ZLIB_PREFIX"/lib/libz*.dylib # Only the static library, so nothing links the dylib by accident
}
build_zlib
ZLIB_ARGS=(-DZLIB_INCLUDE_DIR="$ZLIB_PREFIX/include" -DZLIB_LIBRARY="$ZLIB_PREFIX/lib/libz.a" -DZLIB_ROOT="$ZLIB_PREFIX")

PPSSPP_REF="${PPSSPP_REF:-c4d46b8}"
PLAY_REF="${PLAY_REF:-c15873b}"

fetch() { # url dir ref
	if [ ! -d "$2/.git" ]; then
		git clone --filter=blob:none "$1" "$2"
	fi
	git -C "$2" fetch --depth 1 origin "$3" 2>/dev/null || true
	git -C "$2" checkout -q "$3"
	git -C "$2" submodule update --init --recursive --depth 1 -q
}

build_ppsspp() {
	fetch https://github.com/hrydgard/ppsspp "$SRC/ppsspp" "$PPSSPP_REF"
	# PPSSPP pins 12.0 for its MoltenVK; the libretro core on Sierra uses OpenGL only.
	sed -i '' 's/set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0")/set(CMAKE_OSX_DEPLOYMENT_TARGET "10.12")/' "$SRC/ppsspp/CMakeLists.txt"
	cmake -G Ninja -S "$SRC/ppsspp" -B "$SRC/build-ppsspp" \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=10.12 \
		-DLIBRETRO=ON -DHEADLESS=OFF -DUNITTEST=OFF -DUSE_DISCORD=OFF -DUSE_MINIUPNPC=OFF \
		-DUSE_SYSTEM_LIBPNG=OFF -DUSE_SYSTEM_FFMPEG=OFF "${ZLIB_ARGS[@]}" \
		-DCMAKE_CXX_FLAGS="$MAXPS2_CXXFLAGS $AVAIL" -DCMAKE_C_FLAGS="-mmacosx-version-min=10.12 $AVAIL" \
		-DCMAKE_SHARED_LINKER_FLAGS="$MAXPS2_LDFLAGS" -DCMAKE_MODULE_LINKER_FLAGS="$MAXPS2_LDFLAGS"
	cmake --build "$SRC/build-ppsspp" --target ppsspp_libretro -j"$JOBS" 2>&1 | tee "$OUT/ppsspp-build.log" | grep -E "error|FAILED" | head -50 || true
	local lib
	lib="$(find "$SRC/build-ppsspp" -name 'ppsspp_libretro.dylib' | head -1)"
	[ -n "$lib" ] || { echo "ppsspp_libretro.dylib was not built"; return 1; }
	cp "$lib" "$OUT/ppsspp_libretro.dylib"
	# PPSSPP's own data files (fonts, shaders, compat.ini) go in the system folder the core reads.
	rm -rf "$OUT/PPSSPP" && cp -R "$SRC/ppsspp/assets" "$OUT/PPSSPP"
	cp "$SRC/ppsspp/LICENSE.TXT" "$OUT/PPSSPP-LICENSE.txt"
	git -C "$SRC/ppsspp" rev-parse HEAD > "$OUT/ppsspp-commit.txt"
}

build_play() {
	fetch https://github.com/jpd002/Play- "$SRC/play" "$PLAY_REF"
	sed -i '' 's/set(CMAKE_OSX_DEPLOYMENT_TARGET "10.15"/set(CMAKE_OSX_DEPLOYMENT_TARGET "10.12"/' "$SRC/play/CMakeLists.txt"
	cmake -G Ninja -S "$SRC/play" -B "$SRC/build-play" \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=10.12 \
		-DBUILD_LIBRETRO_CORE=ON -DBUILD_PLAY=OFF -DBUILD_TESTS=OFF -DBUILD_PSFPLAYER=OFF "${ZLIB_ARGS[@]}" \
		-DCMAKE_CXX_FLAGS="$MAXPS2_CXXFLAGS $AVAIL" -DCMAKE_C_FLAGS="-mmacosx-version-min=10.12 $AVAIL" \
		-DCMAKE_SHARED_LINKER_FLAGS="$MAXPS2_LDFLAGS" -DCMAKE_MODULE_LINKER_FLAGS="$MAXPS2_LDFLAGS"
	cmake --build "$SRC/build-play" --target play_libretro -j"$JOBS" 2>&1 | tee "$OUT/play-build.log" | grep -E "error|FAILED" | head -50 || true
	local lib
	lib="$(find "$SRC/build-play" -name 'play_libretro.dylib' | head -1)"
	[ -n "$lib" ] || { echo "play_libretro.dylib was not built"; return 1; }
	cp "$lib" "$OUT/play_libretro.dylib"
	cp "$SRC/play/License.txt" "$OUT/Play-LICENSE.txt"
	git -C "$SRC/play" rev-parse HEAD > "$OUT/play-commit.txt"
}

case "$WHICH" in
ppsspp) build_ppsspp ;;
play) build_play ;;
all) build_ppsspp; build_play ;;
esac

for f in "$OUT"/*.dylib; do
	echo "== $(basename "$f")"
	file "$f"
	otool -l "$f" | grep -A4 -E "LC_BUILD_VERSION|LC_VERSION_MIN_MACOSX" | grep -E "minos|version" | head -2
	echo "linked libraries:"; otool -L "$f" | tail -n +2
	echo "newer-than-Sierra API warnings: $(grep -c 'only available on macOS' "$OUT"/*-build.log 2>/dev/null | tr '\n' ' ')"
done
for f in "$OUT"/*.dylib; do
	if otool -L "$f" | grep -qE "libz\.[0-9.]*dylib"; then
		echo "ERROR: $(basename "$f") still links the system zlib"; exit 1
	fi
done
echo "== Calls to macOS APIs newer than 10.12 (each must be checked before Sierra can run it):"
grep -h -A3 'only available on macOS' "$OUT"/*-build.log 2>/dev/null | head -60 || true
