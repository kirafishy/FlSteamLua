cmake_minimum_required(VERSION 3.20)
project(steam_bridge_fixture LANGUAGES CXX)

if(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "steam_bridge_fixture requires Windows x64")
endif()

add_library(steam_bridge_fixture SHARED steam_bridge_fixture.cpp)
target_compile_features(steam_bridge_fixture PRIVATE cxx_std_17)
target_include_directories(steam_bridge_fixture PRIVATE
  "${CMAKE_CURRENT_LIST_DIR}/../../../native/steam_bridge")
target_compile_definitions(steam_bridge_fixture PRIVATE
  STEAM_BRIDGE_IMPLEMENTATION UNICODE _UNICODE WIN32_LEAN_AND_MEAN NOMINMAX)

if(MSVC)
  target_compile_options(steam_bridge_fixture PRIVATE /W4 /WX /permissive- /EHsc /utf-8)
endif()
