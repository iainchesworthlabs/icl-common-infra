# SPDX-License-Identifier: GPL-3.0-or-later
# A small project with the installers of icl_package. The programs only wait: a real one needs a Qt kit.
cmake_minimum_required(VERSION 3.28)
set(DEMO_VERSION 1.2.3 CACHE STRING "The version, for the test of an upgrade")
project(demo VERSION ${DEMO_VERSION} DESCRIPTION "Demonstration of the installers"
    HOMEPAGE_URL "https://github.com/iainchesworthlabs/icl-common-infra" LANGUAGES CXX)
list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/../../cmake")

set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded) # The test computer possibly has no C++ runtime
add_executable(demo-window main.cpp)
set_target_properties(demo-window PROPERTIES MACOSX_BUNDLE ON MACOSX_BUNDLE_BUNDLE_NAME "Demo Window"
    MACOSX_BUNDLE_GUI_IDENTIFIER com.iainchesworthlabs.demo-window
    ICL_ICON "${CMAKE_CURRENT_SOURCE_DIR}/demo-window.ico")
include(IclWindowsProgram)
if(APPLE)
    target_sources(demo-window PRIVATE demo-window.icns)
    set_source_files_properties(demo-window.icns PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
    set_target_properties(demo-window PROPERTIES MACOSX_BUNDLE_ICON_FILE demo-window.icns)
endif()
add_executable(demo_command main.cpp)
add_executable(demo_helper main.cpp)
install(TARGETS demo-window demo_command BUNDLE DESTINATION . RUNTIME DESTINATION bin)
install(TARGETS demo_helper RUNTIME DESTINATION bin/example)
if(DEMO_VERSION VERSION_LESS 1.2.3) # A file that the next version does not have
    install(FILES "${PROJECT_SOURCE_DIR}/../../LICENSE" DESTINATION share/doc/demo-window/earlier)
endif()
install(FILES "${PROJECT_SOURCE_DIR}/../../LICENSE" DESTINATION share/doc/demo-window)
if(APPLE)
    # macdeployqt signs a real program, then the install rules add files to the bundle.
    install(CODE "execute_process(COMMAND codesign --force --sign - \"\${CMAKE_INSTALL_PREFIX}/demo-window.app\"
        COMMAND_ERROR_IS_FATAL ANY)")
    install(FILES "${PROJECT_SOURCE_DIR}/../../LICENSE" DESTINATION demo-window.app/Contents/Resources/doc)
elseif(NOT WIN32)
    install(FILES demo-window.desktop DESTINATION share/applications)
    install(FILES demo-window.svg DESTINATION share/icons/hicolor/scalable/apps)
endif()

include(IclPackage)
# The licence is that of the repository.
set(PROJECT_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../..")
icl_package(NAME icl-demo DISPLAY_NAME "ICL Demo" ICON "${CMAKE_CURRENT_SOURCE_DIR}/demo-window.ico"
    WINDOW_PROGRAMS demo-window COMMAND_PROGRAMS demo_command OTHER_PROGRAMS example/demo_helper)
