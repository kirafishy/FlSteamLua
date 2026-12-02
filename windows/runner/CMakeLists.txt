cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

add_executable(cloud_sync_worker "cloud_sync_worker.cpp")
apply_standard_settings(cloud_sync_worker)
target_compile_definitions(cloud_sync_worker PRIVATE NOMINMAX)
add_dependencies(${BINARY_NAME} cloud_sync_worker)

add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../native/cloud760_tool"
  "${CMAKE_CURRENT_BINARY_DIR}/cloud760_tool")
# Keep the helper beside the worker and app in both build and install trees.
set_target_properties(cloud760_tool PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:${BINARY_NAME}>")
add_dependencies(${BINARY_NAME} cloud760_tool)

add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../native/store_native_host"
  "${CMAKE_CURRENT_BINARY_DIR}/store_native_host")
add_dependencies(${BINARY_NAME} flsteamlua_native_host)

add_executable(dedicated_steam_launcher WIN32
  "dedicated_steam_launcher.cpp"
  "dedicated_steam_launcher.rc"
)
apply_standard_settings(dedicated_steam_launcher)
target_compile_definitions(dedicated_steam_launcher PRIVATE NOMINMAX)
target_link_libraries(dedicated_steam_launcher PRIVATE "shell32.lib")
add_dependencies(${BINARY_NAME} dedicated_steam_launcher)
