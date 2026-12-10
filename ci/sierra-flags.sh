#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Source this to compile C++ for macOS 10.12 against Maxps2's own static libc++ (see build-runtime.sh).
: "${MAXPS2_RUNTIME:?set MAXPS2_RUNTIME to the runtime install prefix}"
export MACOSX_DEPLOYMENT_TARGET=10.12
export MAXPS2_CXXFLAGS="-nostdinc++ -isystem ${MAXPS2_RUNTIME}/include/c++/v1 -mmacosx-version-min=10.12"
export MAXPS2_LDFLAGS="-nostdlib++ ${MAXPS2_RUNTIME}/lib/libc++.a ${MAXPS2_RUNTIME}/lib/libc++abi.a -mmacosx-version-min=10.12"
