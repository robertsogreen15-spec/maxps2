# SPDX-License-Identifier: GPL-3.0-or-later
cmake_minimum_required(VERSION 3.16)
project(Maxps2 VERSION 0.1.2 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(APPLE)
	# The person's iMac runs macOS Sierra 10.12.5. Never raise this without asking.
	set(CMAKE_OSX_DEPLOYMENT_TARGET "10.12" CACHE STRING "" FORCE)
	set(CMAKE_OSX_ARCHITECTURES "x86_64" CACHE STRING "" FORCE)
endif()

option(MAXPS2_BUILD_APP "Build the macOS app" ${APPLE})
option(MAXPS2_BUILD_TESTS "Build unit tests" ON)

find_package(ZLIB REQUIRED)

add_library(maxps2core STATIC
	core/src/DiscImage.cpp
	core/src/GameInfo.cpp
	core/src/LibretroHost.cpp
	core/src/Library.cpp
	core/src/Presets.cpp
	core/src/Storage.cpp
	core/src/Util.cpp core/src/Mods.cpp core/src/Movies.cpp core/src/Gltf.cpp core/src/AvatarPose.cpp core/src/Settings.cpp core/src/Gamepad.cpp core/src/Milestones.cpp core/src/DataFolder.cpp
)
target_include_directories(maxps2core PUBLIC core/include third_party)
target_compile_definitions(maxps2core PUBLIC GL_SILENCE_DEPRECATION=1)
if(APPLE)
	target_link_libraries(maxps2core PUBLIC ZLIB::ZLIB "-framework OpenGL" ${CMAKE_DL_LIBS})
else()
	find_package(OpenGL REQUIRED)
	target_link_libraries(maxps2core PUBLIC ZLIB::ZLIB OpenGL::GL ${CMAKE_DL_LIBS})
endif()
if(CMAKE_CXX_COMPILER_ID MATCHES "Clang|GNU")
	target_compile_options(maxps2core PRIVATE -Wall -Wextra -Wno-unused-parameter)
endif()

if(MAXPS2_BUILD_TESTS)
	enable_testing()
	add_executable(maxps2tests tests/main.cpp tests/test_core.cpp tests/test_app_logic.cpp tests/test_extras.cpp)
	target_compile_definitions(maxps2tests PRIVATE MAXPS2_SOURCE_DIR="${CMAKE_SOURCE_DIR}")
	target_link_libraries(maxps2tests PRIVATE maxps2core)
	add_test(NAME core COMMAND maxps2tests)
	add_executable(maxps2-avatar-preview tools/avatar-preview/main.cpp)
	target_link_libraries(maxps2-avatar-preview PRIVATE maxps2core)
endif()

option(MAXPS2_BUILD_HEADLESS "Build the headless test player" ON)
if(MAXPS2_BUILD_HEADLESS)
	if(APPLE)
		add_executable(maxps2-headless tools/headless/main.cpp tools/headless/GlContextCgl.cpp)
	else()
		find_package(X11 REQUIRED)
		add_executable(maxps2-headless tools/headless/main.cpp tools/headless/GlContextGlx.cpp)
		target_link_libraries(maxps2-headless PRIVATE X11::X11)
	endif()
	target_include_directories(maxps2-headless PRIVATE tools/headless)
	target_link_libraries(maxps2-headless PRIVATE maxps2core)
endif()

if(MAXPS2_BUILD_APP)
	add_subdirectory(app)
endif()
