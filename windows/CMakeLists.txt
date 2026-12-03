# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(fl_steam_lua LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "fl_steam_lua")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(TARGETS cloud_sync_worker RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(TARGETS cloud760_tool RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(TARGETS flsteamlua_native_host RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../native/cloud760_tool/LICENSE"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/data/licenses/cloud760_tool"
  COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../native/cloud760_tool/third_party/miniz/LICENSE"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/data/licenses/cloud760_tool/miniz"
  COMPONENT Runtime)
set(PATCH_ARCHIVE_RUNTIME "${CMAKE_CURRENT_SOURCE_DIR}/../native/patch_archive/third_party/7zip")
install(FILES
  "${PATCH_ARCHIVE_RUNTIME}/7z.exe"
  "${PATCH_ARCHIVE_RUNTIME}/7z.dll"
  "${PATCH_ARCHIVE_RUNTIME}/License.txt"
  "${PATCH_ARCHIVE_RUNTIME}/LGPL-2.1.txt"
  "${PATCH_ARCHIVE_RUNTIME}/readme.txt"
  "${PATCH_ARCHIVE_RUNTIME}/UPSTREAM.md"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/tools/7zip"
  COMPONENT Runtime)
install(TARGETS dedicated_steam_launcher RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../extensions/steam-store"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/extensions"
  COMPONENT Runtime)
set(STORE_EXTENSION_BUILD "${CMAKE_CURRENT_BINARY_DIR}/store-extension")
get_directory_property(STORE_FLUTTER_ROOT
  DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_ROOT)
file(GLOB_RECURSE STORE_EXTENSION_SOURCES CONFIGURE_DEPENDS
  "${CMAKE_CURRENT_SOURCE_DIR}/../extensions/steam-store/*")
add_custom_command(
  OUTPUT "${STORE_EXTENSION_BUILD}/steam-store.crx"
    "${STORE_EXTENSION_BUILD}/steam-store.json"
  COMMAND "${STORE_FLUTTER_ROOT}/bin/dart.bat"
    "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/build_store_extension.dart"
    "${STORE_EXTENSION_BUILD}"
  DEPENDS ${STORE_EXTENSION_SOURCES}
    "${CMAKE_CURRENT_SOURCE_DIR}/../scripts/build_store_extension.dart"
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
  VERBATIM)
add_custom_target(store_extension_package ALL DEPENDS
  "${STORE_EXTENSION_BUILD}/steam-store.crx"
  "${STORE_EXTENSION_BUILD}/steam-store.json")
install(FILES "${STORE_EXTENSION_BUILD}/steam-store.crx"
  "${STORE_EXTENSION_BUILD}/steam-store.json"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/extensions"
  COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../docs/STEAM_STORE_EXTENSION.md"
  DESTINATION "${CMAKE_INSTALL_PREFIX}/extensions"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
