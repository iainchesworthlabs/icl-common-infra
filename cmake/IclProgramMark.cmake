# SPDX-License-Identifier: GPL-3.0-or-later
#
#   icl_program_mark(<target> <directory>)
#
# Gives a program its mark. <directory> has the files of one mark, with the name of the directory:
# <mark>.ico, <mark>.icns and <mark>_<size>.png.
#
#   - all systems: the resources :/mark/<mark>_<size>.png, for QGuiApplication::setWindowIcon
#   - Windows: the icon of the program file (the property ICL_ICON, which IclWindowsProgram reads)
#   - macOS: the icon of the bundle
#   - Linux: <target>.desktop from the source directory of the program, and its icons, in share. A desktop
#     finds the window through QGuiApplication::setDesktopFileName, so give it the name of the target

include_guard(GLOBAL)

function(icl_program_mark target directory)
    cmake_path(ABSOLUTE_PATH directory BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" NORMALIZE)
    cmake_path(GET directory FILENAME mark)
    file(GLOB files CONFIGURE_DEPENDS "${directory}/${mark}_*.png")
    if(NOT files OR NOT EXISTS "${directory}/${mark}.ico" OR NOT EXISTS "${directory}/${mark}.icns")
        message(FATAL_ERROR "icl_program_mark(${target}): ${directory} does not hold a mark")
    endif()
    qt_add_resources(${target} mark PREFIX /mark BASE "${directory}" FILES ${files})
    set_target_properties(${target} PROPERTIES ICL_ICON "${directory}/${mark}.ico")
    if(APPLE)
        target_sources(${target} PRIVATE "${directory}/${mark}.icns")
        set_source_files_properties("${directory}/${mark}.icns" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
        set_target_properties(${target} PROPERTIES MACOSX_BUNDLE_ICON_FILE "${mark}.icns")
    elseif(NOT WIN32)
        install(FILES "${target}.desktop" DESTINATION share/applications)
        foreach(file IN LISTS files)
            string(REGEX MATCH "_([0-9]+)[.]png$" matched "${file}")
            set(size "${CMAKE_MATCH_1}")
            install(FILES "${file}" RENAME "${target}.png" DESTINATION "share/icons/hicolor/${size}x${size}/apps")
        endforeach()
    endif()
endfunction()
