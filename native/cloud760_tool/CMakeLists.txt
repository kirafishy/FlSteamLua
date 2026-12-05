cmake_minimum_required(VERSION 3.14)
project(cloud760_tool LANGUAGES C CXX)

if(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "cloud760_tool requires Windows x64")
endif()

add_library(cloud760_request STATIC steam760_cleanup.cpp steam760_storage.cpp json.cpp)
target_compile_features(cloud760_request PUBLIC cxx_std_20)
target_include_directories(cloud760_request PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_definitions(cloud760_request PUBLIC NOMINMAX UNICODE _UNICODE)

add_library(cloud760_zip STATIC
  third_party/miniz/miniz.c
  third_party/miniz/miniz_tinfl.c
  third_party/miniz/miniz_zip.c)
target_include_directories(cloud760_zip PUBLIC third_party/miniz)
target_compile_definitions(cloud760_zip PUBLIC
  MINIZ_NO_STDIO MINIZ_NO_TIME MINIZ_NO_DEFLATE_APIS
  MINIZ_NO_ZLIB_COMPATIBLE_NAMES)

add_executable(cloud760_tool cloud760_tool.cpp steam760_remote.cpp)
target_link_libraries(cloud760_tool PRIVATE cloud760_request cloud760_zip winhttp bcrypt)
if(MSVC)
  target_compile_options(cloud760_request PRIVATE /utf-8 /W4 /EHsc)
  target_compile_options(cloud760_tool PRIVATE /utf-8 /W4 /EHsc)
endif()

option(CLOUD760_BUILD_TESTS "Build offline cloud760 helper and worker tests" OFF)
if(CLOUD760_BUILD_TESTS)
  enable_testing()
  add_executable(steam760_cleanup_tests test/steam760_cleanup_tests.cpp)
  target_link_libraries(steam760_cleanup_tests PRIVATE cloud760_request)
  if(MSVC)
    target_compile_options(steam760_cleanup_tests PRIVATE /utf-8 /EHsc)
  endif()
  add_test(NAME steam760_cleanup_tests COMMAND steam760_cleanup_tests)
  set_tests_properties(steam760_cleanup_tests PROPERTIES TIMEOUT 20)

  add_executable(cloud_worker_fixture test/worker_process_fixture.cpp)
  target_compile_features(cloud_worker_fixture PRIVATE cxx_std_17)
  target_compile_definitions(cloud_worker_fixture PRIVATE NOMINMAX UNICODE _UNICODE)
  if(MSVC)
    target_compile_options(cloud_worker_fixture PRIVATE /utf-8 /W4 /WX /EHsc)
  endif()
  target_compile_definitions(cloud_worker_fixture PRIVATE CLOUD760_WORKER_TIMEOUT_MS=1500)
  add_library(cloud_cli_fixture SHARED test/worker_api_fixture.cpp)
  target_link_libraries(cloud_cli_fixture PRIVATE cloud760_request)
  if(MSVC)
    target_compile_options(cloud_cli_fixture PRIVATE /utf-8 /EHsc)
  endif()
  # Installed plugin releases use the release CRT even in a Debug host.
  add_library(cloud_cli_release_fixture SHARED test/worker_api_fixture.cpp json.cpp)
  target_include_directories(cloud_cli_release_fixture PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
  target_compile_features(cloud_cli_release_fixture PRIVATE cxx_std_20)
  target_compile_definitions(cloud_cli_release_fixture PRIVATE NOMINMAX UNICODE _UNICODE)
  if(MSVC)
    target_compile_options(cloud_cli_release_fixture PRIVATE /utf-8 /EHsc /MD /U_DEBUG)
  endif()
  add_executable(cloud_fake_steam test/fake_steam.cpp)
  set_target_properties(cloud_fake_steam PROPERTIES OUTPUT_NAME steam)
  add_executable(cloud_sleep_helper test/sleep_helper.cpp)
  target_link_libraries(cloud_sleep_helper PRIVATE cloud760_request)
  if(MSVC)
    target_compile_options(cloud_sleep_helper PRIVATE /utf-8 /EHsc)
  endif()
  find_package(Python3 COMPONENTS Interpreter REQUIRED)
  add_test(NAME cloud760_worker_cli_output
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/test/worker_cli_output_test.py"
      "$<TARGET_FILE:cloud_worker_fixture>" "$<TARGET_FILE:cloud_cli_release_fixture>")
  set_tests_properties(cloud760_worker_cli_output PROPERTIES TIMEOUT 20)
  add_library(cloud760_steamclient_fixture SHARED test/steamclient_fixture.cpp)
  target_link_libraries(cloud760_steamclient_fixture PRIVATE bcrypt)
  target_compile_features(cloud760_steamclient_fixture PRIVATE cxx_std_20)
  target_compile_definitions(cloud760_steamclient_fixture PRIVATE NOMINMAX UNICODE _UNICODE)
  if(MSVC)
    target_compile_options(cloud760_steamclient_fixture PRIVATE /utf-8 /EHsc)
  endif()
  add_test(NAME cloud760_storage_protocol
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/test/storage_protocol_test.py"
      "$<TARGET_FILE:cloud760_tool>" "$<TARGET_FILE:cloud760_steamclient_fixture>")
  set_tests_properties(cloud760_storage_protocol PROPERTIES TIMEOUT 30)
  add_test(NAME cloud760_worker_protocol
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/test/worker_protocol_test.py"
      "$<TARGET_FILE:cloud_worker_fixture>" "$<TARGET_FILE:cloud760_tool>"
      "$<TARGET_FILE:cloud_cli_fixture>" "$<TARGET_FILE:cloud_sleep_helper>"
      "$<TARGET_FILE:cloud_fake_steam>")
  set_tests_properties(cloud760_worker_protocol PROPERTIES TIMEOUT 30)
  add_test(NAME cloud760_worker_job
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/test/worker_job_test.py"
      "$<TARGET_FILE:cloud_worker_fixture>" "$<TARGET_FILE:cloud_sleep_helper>"
      "$<TARGET_FILE:cloud_fake_steam>")
  set_tests_properties(cloud760_worker_job PROPERTIES TIMEOUT 30)
endif()
