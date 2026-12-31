# SPDX-License-Identifier: GPL-3.0-or-later
# ---------------------------------------------------------------------------
# IclWindowsProgram.cmake
#
# Gives every program of the project an application manifest and a version
# resource. Include it once from the top-level CMakeLists.txt, after project().
# There is nothing to call: at the end of the configure step it visits each
# executable that the project defines (not those of fetched dependencies). On
# other systems it does nothing.
#
# The manifest says:
#   asInvoker             the program never asks for administrator rights. Without
#                         this, Windows can guess from the file name ("setup",
#                         "update") that a program is an installer
#   longPathAware         paths of more than 260 characters
#   activeCodePage UTF-8  argv, std::filesystem::path(std::string) and fopen use
#                         UTF-8, so a user name with an accent is not a problem
#   supportedOS           Windows 10 and 11
# DPI awareness is not here: Qt sets it, and a console program has no window.
#
# The version resource gives the UAC prompt, the firewall prompt, Task Manager
# and Explorer a name to show in place of the file name.
#
# Optional target properties, set before the end of the configure step:
#   ICL_FILE_DESCRIPTION  the name that Windows shows. The default is
#                         MACOSX_BUNDLE_BUNDLE_NAME (the DISPLAY_NAME of
#                         icl_install_qt_app), then "<project> (<program>)"
#   ICL_ICON              the path of an .ico file
#
# A target that has a .manifest source of its own, or the property
# ICL_NO_WINDOWS_PROGRAM, is left alone. qt_add_executable() gives a program a
# .manifest in the build directory. That one is not the project's own, and this
# module replaces it.
# ---------------------------------------------------------------------------

include_guard(GLOBAL)

if(NOT WIN32)
    return()
endif()

enable_language(RC)

function(_icl_windows_program target)
    get_target_property(type ${target} TYPE)
    get_target_property(skip ${target} ICL_NO_WINDOWS_PROGRAM)
    get_target_property(sources ${target} SOURCES)
    if(NOT type STREQUAL "EXECUTABLE" OR skip)
        return()
    endif()
    set(manifests "${sources}")
    list(FILTER manifests INCLUDE REGEX "\\.manifest$")
    foreach(manifest IN LISTS manifests)
        cmake_path(IS_PREFIX CMAKE_BINARY_DIR "${manifest}" NORMALIZE is_generated)
        if(NOT is_generated)
            return()
        endif()
        list(REMOVE_ITEM sources "${manifest}")
    endforeach()
    if(manifests)
        set_property(TARGET ${target} PROPERTY SOURCES "${sources}")
    endif()

    get_target_property(name ${target} OUTPUT_NAME)
    if(NOT name)
        set(name ${target})
    endif()
    get_target_property(description ${target} ICL_FILE_DESCRIPTION)
    if(NOT description)
        get_target_property(description ${target} MACOSX_BUNDLE_BUNDLE_NAME)
    endif()
    if(NOT description)
        set(description "${CMAKE_PROJECT_NAME} (${name})")
    endif()
    set(version 0 0 0 0)
    if(CMAKE_PROJECT_VERSION)
        string(REPLACE "." ";" version "${CMAKE_PROJECT_VERSION}")
        list(APPEND version 0 0 0)
        list(SUBLIST version 0 4 version)
    endif()
    list(JOIN version "." version_dots)
    list(JOIN version "," version_commas)

    set(dir "${CMAKE_BINARY_DIR}/windows-program/${target}")
    set(manifest "${dir}/${target}.manifest")
    file(CONFIGURE OUTPUT "${manifest}" @ONLY CONTENT [[<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="IainChesworthLabs.@CMAKE_PROJECT_NAME@.@target@" version="@version_dots@"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
    </application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings xmlns:ws2016="http://schemas.microsoft.com/SMI/2016/WindowsSettings"
                     xmlns:ws2019="http://schemas.microsoft.com/SMI/2019/WindowsSettings">
      <ws2016:longPathAware>true</ws2016:longPathAware>
      <ws2019:activeCodePage>UTF-8</ws2019:activeCodePage>
    </windowsSettings>
  </application>
</assembly>
]])

    # The MSVC linker merges a .manifest source with the one that it makes. Other linkers get it as a resource.
    set(manifest_line "")
    if(MSVC)
        target_sources(${target} PRIVATE "${manifest}")
    else()
        set(manifest_line "1 24 \"${manifest}\"")
    endif()
    get_target_property(icon ${target} ICL_ICON)
    set(icon_line "")
    if(icon)
        set(icon_line "1 ICON \"${icon}\"")
    endif()

    set(resource "${dir}/${target}.rc")
    file(CONFIGURE OUTPUT "${resource}" @ONLY CONTENT [[#include <winver.h>
#pragma code_page(65001)
@icon_line@
@manifest_line@
VS_VERSION_INFO VERSIONINFO
 FILEVERSION @version_commas@
 PRODUCTVERSION @version_commas@
 FILEFLAGSMASK VS_FFI_FILEFLAGSMASK
 FILEFLAGS 0
 FILEOS VOS_NT_WINDOWS32
 FILETYPE VFT_APP
 FILESUBTYPE VFT2_UNKNOWN
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904B0"
        BEGIN
            VALUE "CompanyName", "Iain Chesworth Labs"
            VALUE "FileDescription", "@description@"
            VALUE "FileVersion", "@version_dots@"
            VALUE "InternalName", "@target@"
            VALUE "OriginalFilename", "@name@.exe"
            VALUE "ProductName", "@CMAKE_PROJECT_NAME@"
            VALUE "ProductVersion", "@version_dots@"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x0409, 1200
    END
END
]])
    set_property(SOURCE "${resource}" TARGET_DIRECTORY ${target} APPEND PROPERTY OBJECT_DEPENDS "${manifest}")
    if(icon)
        set_property(SOURCE "${resource}" TARGET_DIRECTORY ${target} APPEND PROPERTY OBJECT_DEPENDS "${icon}")
    endif()
    target_sources(${target} PRIVATE "${resource}")
endfunction()

function(_icl_windows_program_in directory)
    # Dependencies that CMake fetches are inside the build directory, and a checkout outside the tree is not ours.
    cmake_path(IS_PREFIX CMAKE_SOURCE_DIR "${directory}" NORMALIZE in_tree)
    cmake_path(IS_PREFIX CMAKE_BINARY_DIR "${directory}" NORMALIZE in_build)
    if(in_tree AND NOT in_build)
        get_property(targets DIRECTORY "${directory}" PROPERTY BUILDSYSTEM_TARGETS)
        foreach(target IN LISTS targets)
            _icl_windows_program(${target})
        endforeach()
    endif()
    get_property(children DIRECTORY "${directory}" PROPERTY SUBDIRECTORIES)
    foreach(child IN LISTS children)
        _icl_windows_program_in("${child}")
    endforeach()
endfunction()

cmake_language(DEFER DIRECTORY "${CMAKE_SOURCE_DIR}" CALL _icl_windows_program_in "${CMAKE_SOURCE_DIR}")
