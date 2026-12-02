cmake_minimum_required(VERSION 3.14)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  project(store_native_host LANGUAGES CXX)
endif()

add_executable(flsteamlua_native_host
  "store_native_host.cpp"
)

target_compile_features(flsteamlua_native_host PRIVATE cxx_std_17)
target_compile_definitions(flsteamlua_native_host PRIVATE NOMINMAX UNICODE _UNICODE)
if(MSVC)
  target_compile_options(flsteamlua_native_host PRIVATE /utf-8 /W4 /WX /EHsc)
endif()
set_target_properties(flsteamlua_native_host PROPERTIES
  OUTPUT_NAME "store_native_host")
if(DEFINED BINARY_NAME)
  set_target_properties(flsteamlua_native_host PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:${BINARY_NAME}>")
endif()

option(FLSTEAMLUA_NATIVE_HOST_BUILD_TESTS
  "Build isolated native host protocol tests" OFF)
if(FLSTEAMLUA_NATIVE_HOST_BUILD_TESTS)
  enable_testing()
  find_package(Python3 COMPONENTS Interpreter REQUIRED)
  add_executable(store_native_host_test_fixture "test/launch_fixture.cpp")
  target_compile_features(store_native_host_test_fixture PRIVATE cxx_std_17)
  target_compile_definitions(store_native_host_test_fixture PRIVATE NOMINMAX)
  add_executable(store_activation_parser_test "test/store_activation_test.cpp")
  target_compile_features(store_activation_parser_test PRIVATE cxx_std_17)
  target_compile_definitions(store_activation_parser_test PRIVATE NOMINMAX)
  add_test(NAME store_activation_parser
    COMMAND "$<TARGET_FILE:store_activation_parser_test>")
  add_test(NAME store_native_host_protocol
    COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/test/protocol_test.py"
      "$<TARGET_FILE:flsteamlua_native_host>"
      "$<TARGET_FILE:store_native_host_test_fixture>")
  set_tests_properties(store_native_host_protocol PROPERTIES TIMEOUT 15)
  add_custom_target(store_native_host_protocol_test
    COMMAND "$<TARGET_FILE:store_activation_parser_test>"
    COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/test/protocol_test.py"
      "$<TARGET_FILE:flsteamlua_native_host>"
      "$<TARGET_FILE:store_native_host_test_fixture>"
    DEPENDS flsteamlua_native_host
      store_native_host_test_fixture store_activation_parser_test
    VERBATIM)
endif()
