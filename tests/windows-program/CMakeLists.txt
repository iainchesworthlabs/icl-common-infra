# SPDX-License-Identifier: GPL-3.0-or-later
# Reads the manifest, the icon and the version resource that IclWindowsProgram.cmake gives a program. For Windows only.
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
# qt_add_executable() gives a program a manifest in the build directory.
add_executable(qt_test main.cpp)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/qt_test.exe.manifest" "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>
<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">
  <assemblyIdentity type=\"win32\" name=\"com.yourcompany.qt_test\" version=\"1.0.0.0\"/>
</assembly>
")
target_sources(qt_test PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/qt_test.exe.manifest")
foreach(program IN ITEMS setup_test qt_test)
    set_target_properties(${program} PROPERTIES ICL_FILE_DESCRIPTION "Program for a test"
        ICL_ICON "${CMAKE_CURRENT_SOURCE_DIR}/../package/demo-window.ico")
    target_link_libraries(${program} PRIVATE version)
    add_test(NAME ${program} COMMAND ${program})
endforeach()

# This program keeps its own settings.
add_executable(plain_test main.cpp)
set_target_properties(plain_test PROPERTIES ICL_NO_WINDOWS_PROGRAM ON)
target_link_libraries(plain_test PRIVATE version)
add_test(NAME no_resources COMMAND plain_test)
set_tests_properties(no_resources PROPERTIES WILL_FAIL ON)
