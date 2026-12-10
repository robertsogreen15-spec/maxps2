# SPDX-License-Identifier: GPL-3.0-or-later
# The Maxps2 Mac app (AppKit, Objective-C++), x86_64, macOS 10.12 Sierra and later.
enable_language(OBJCXX)

set(MAXPS2_CORES_DIR "" CACHE PATH "Folder with ppsspp_libretro.dylib, play_libretro.dylib and PPSSPP/ (from ci/build-cores.sh)")

set(APP_SOURCES
	src/main.mm
	src/AppDelegate.mm
	src/AppModel.mm
	src/AppLog.mm
	src/CoverArt.mm
	src/DashboardWindowController.mm
	src/GameWindowController.mm
	src/GamepadManager.mm
	src/MacAudio.mm
	src/PlayerWindowController.mm
	src/SettingsWindowController.mm
	src/SetupWindowController.mm
	src/Sounds.mm
	src/UiKit.mm
	src/Pictures.mm
	src/Tiles.mm
	src/AvatarView.mm
	src/IntroWindow.mm
	src/EntertainmentPage.mm
	src/ModCenterPage.mm
)

add_executable(Maxps2 MACOSX_BUNDLE ${APP_SOURCES})
set_target_properties(Maxps2 PROPERTIES
	OUTPUT_NAME "Maxps2"
	MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
	MACOSX_BUNDLE_BUNDLE_NAME "Maxps2"
	MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.robertsogreen15.maxps2"
	MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
	MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
)
target_compile_options(Maxps2 PRIVATE -fobjc-arc -Wall -Wno-unused-parameter
	-Werror=unguarded-availability -Werror=unguarded-availability-new -Werror=objc-method-access)
target_link_libraries(Maxps2 PRIVATE maxps2core
	"-framework Cocoa" "-framework OpenGL" "-framework AudioToolbox" "-framework IOKit"
	"-framework CoreVideo" "-framework QuartzCore" "-framework SceneKit"
	"-framework AVFoundation" "-framework AVKit" "-framework CoreMedia")
target_compile_definitions(Maxps2 PRIVATE MAXPS2_VERSION="${PROJECT_VERSION}")

# Put the emulator cores and their data inside the app: Maxps2.app/Contents/Resources/cores
if(MAXPS2_CORES_DIR)
	add_custom_command(TARGET Maxps2 POST_BUILD
		COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/cores"
		COMMAND ${CMAKE_COMMAND} -E copy_directory "${MAXPS2_CORES_DIR}" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/cores"
		COMMENT "Copying emulator cores into Maxps2.app")
endif()
add_custom_command(TARGET Maxps2 POST_BUILD
	COMMAND ${CMAKE_COMMAND} -E copy "${PROJECT_SOURCE_DIR}/LICENSE" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/LICENSE.txt"
	COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/resources/AppIcon.icns" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/AppIcon.icns"
	COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/resources/AppIcon.png" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/AppIcon.png"
	COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/resources/Intro.mp4" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/Intro.mp4"
	COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_SOURCE_DIR}/resources/Avatar.glb" "$<TARGET_BUNDLE_CONTENT_DIR:Maxps2>/Resources/Avatar.glb")
