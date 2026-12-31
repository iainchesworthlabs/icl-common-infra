# SPDX-License-Identifier: GPL-3.0-or-later
# Reads the manifest and the version resource that IclWindowsProgram.cmake gives a program. For Windows only.
#
#   cmake -S tests/windows-program -B build && cmake --build build --config Release && ctest --test-dir build -C Release
cmake_minimum_required(VERSION 3.25)
project(windows_program_test VERSION 1.2.3 LANGUAGES CXX)
list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/../../cmake")
set(CMAKE_CXX_STANDARD 20)
include(IclWindowsProgram)
enable_testing()

# "setup" is a name that Windows takes for an installer if the program has no manifest.
add_executable(setup_test main.cpp)
set_target_properties(setup_test PROPERTIES ICL_FILE_DESCRIPTION "Program for a test")
target_link_libraries(setup_test PRIVATE version)
add_test(NAME resources COMMAND setup_test)

# This program keeps its own settings.
add_executable(plain_test main.cpp)
set_target_properties(plain_test PROPERTIES ICL_NO_WINDOWS_PROGRAM ON)
target_link_libraries(plain_test PRIVATE version)
add_test(NAME no_resources COMMAND plain_test)
set_tests_properties(no_resources PROPERTIES WILL_FAIL ON)
