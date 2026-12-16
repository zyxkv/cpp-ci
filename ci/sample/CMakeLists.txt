cmake_minimum_required(VERSION 3.20)
project(sample_ci LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# ---- C 库 ----
add_library(sample_c STATIC src/ringbuf.c)
target_include_directories(sample_c PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

# ---- C++ 库（调用 C 库） ----
add_library(sample_cpp STATIC cpp/mathx.cpp)
target_include_directories(sample_cpp PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/cpp)
target_link_libraries(sample_cpp PUBLIC sample_c)

# ---- 测试 ----
enable_testing()
add_executable(test_ringbuf tests/test_ringbuf.c)
target_link_libraries(test_ringbuf PRIVATE sample_c)
add_test(NAME ringbuf COMMAND test_ringbuf)

add_executable(test_mathx tests/test_mathx.cpp)
target_link_libraries(test_mathx PRIVATE sample_cpp)
add_test(NAME mathx COMMAND test_mathx)
