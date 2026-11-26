cmake_minimum_required(VERSION 3.14)
project(dedicated_launcher_fixture LANGUAGES CXX)

add_executable(dedicated_runtime_bridge_test "runtime_bridge_test.cpp")
target_compile_features(dedicated_runtime_bridge_test PRIVATE cxx_std_17)
target_compile_definitions(dedicated_runtime_bridge_test PRIVATE NOMINMAX UNICODE _UNICODE)
target_link_libraries(dedicated_runtime_bridge_test PRIVATE shell32.lib)

enable_testing()
add_test(NAME dedicated_runtime_bridge
  COMMAND dedicated_runtime_bridge_test "${CMAKE_CURRENT_BINARY_DIR}/runtime")
