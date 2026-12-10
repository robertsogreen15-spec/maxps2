#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds LLVM's libc++ and libc++abi as hidden static libraries for x86_64 macOS 10.12.
#
# Why: the Mac's own libc++ on Sierra predates C++17 pieces (std::filesystem, aligned new, std::optional's
# exceptions) that Play! and PPSSPP use. Each core links its own private copy instead, so it never depends
# on what Sierra's system library has. The copies are hermetic (symbols hidden), so two cores and the app
# can sit in one process without clashing.
set -euo pipefail
LLVM_VERSION="${LLVM_VERSION:-19.1.7}"
OUT="${1:?usage: build-runtime.sh <install-prefix>}"
WORK="${WORK:-$PWD/.runtime-work}"
mkdir -p "$WORK" "$OUT"
cd "$WORK"
if [ ! -d "llvm-project-${LLVM_VERSION}.src" ]; then
	curl -sSL -o llvm.tar.xz "https://github.com/llvm/llvm-project/releases/download/llvmorg-${LLVM_VERSION}/llvm-project-${LLVM_VERSION}.src.tar.xz"
	tar xf llvm.tar.xz "llvm-project-${LLVM_VERSION}.src/runtimes" "llvm-project-${LLVM_VERSION}.src/libcxx" \
		"llvm-project-${LLVM_VERSION}.src/libcxxabi" "llvm-project-${LLVM_VERSION}.src/libunwind" \
		"llvm-project-${LLVM_VERSION}.src/llvm/cmake" "llvm-project-${LLVM_VERSION}.src/llvm/utils" \
		"llvm-project-${LLVM_VERSION}.src/cmake" "llvm-project-${LLVM_VERSION}.src/third-party"
fi
# Sierra has no utimensat (10.13+); make libc++'s filesystem use utimes, which it already supports.
sed -i '' 's|^#if defined(UTIME_OMIT)$|#if 0 /* Maxps2: macOS 10.12 has no utimensat */|' \
	"llvm-project-${LLVM_VERSION}.src/libcxx/src/filesystem/time_utils.h"
grep -n "Maxps2" "llvm-project-${LLVM_VERSION}.src/libcxx/src/filesystem/time_utils.h"
cmake -G Ninja -S "llvm-project-${LLVM_VERSION}.src/runtimes" -B build \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_INSTALL_PREFIX="$OUT" \
	-DCMAKE_OSX_DEPLOYMENT_TARGET=10.12 \
	-DCMAKE_OSX_ARCHITECTURES=x86_64 \
	-DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi" \
	-DLIBCXX_ENABLE_SHARED=OFF \
	-DLIBCXXABI_ENABLE_SHARED=OFF \
	-DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON \
	-DLIBCXX_HERMETIC_STATIC_LIBRARY=ON \
	-DLIBCXXABI_HERMETIC_STATIC_LIBRARY=ON \
	-DLIBCXX_ENABLE_VENDOR_AVAILABILITY_ANNOTATIONS=OFF \
	-DLIBCXX_INCLUDE_BENCHMARKS=OFF \
	-DLIBCXX_INCLUDE_TESTS=OFF \
	-DLIBCXXABI_INCLUDE_TESTS=OFF \
	-DLIBCXXABI_USE_LLVM_UNWINDER=OFF
cmake --build build -j"$(sysctl -n hw.ncpu)"
cmake --install build
ls -la "$OUT/lib"
