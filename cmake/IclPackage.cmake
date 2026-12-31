# SPDX-License-Identifier: GPL-3.0-or-later
# ---------------------------------------------------------------------------
# IclPackage.cmake - installers for a desktop project, made with CPack.
#
#   icl_package(
#       NAME <package name>                 lower case and "-": the file name, the Linux package, /opt/<name>
#       DISPLAY_NAME <name>                 what a person sees: the folder, Installed apps, the disk image
#       WINDOW_PROGRAMS <target>...         programs with a window. Each gets a Start menu entry
#       [COMMAND_PROGRAMS <target>...]      command-line programs that a person starts
#       [OTHER_PROGRAMS <path>...]          programs that other programs start, relative to bin, with no ".exe"
#       [DESCRIPTION <text>]                for the Linux packages
#       [ICON <file.ico>]                   the icon of the setup program
#       [SECTION <Debian section>]          default: electronics
#       [DEB_DEPENDS <package>...]          system packages in addition to those of Qt Quick (below)
#       [RPM_LIBRARIES <soname>...])        the same, as library names, for example libudev.so.1
#
# Call it once, last in the top-level CMakeLists.txt. The programs come from icl_install_qt_app and from
# install(TARGETS ... RUNTIME DESTINATION bin). It configures:
#
#   Windows   NSIS   one setup program, for all users, in %ProgramFiles%\<display name>. It has Start menu
#                    entries and an entry in Installed apps, and an upgrade removes the earlier version first.
#                    It stops, with exit code 5 for a silent run, when a program of the package runs.
#   Linux     DEB, RPM   the tree in /opt/<name> with its own Qt, links to the programs in /usr/bin, and the
#                    launcher entries and icons of the tree in /usr/share.
#   macOS     DragNDrop  a disk image with the bundles.
#
# These have the same shape as the installers of Virtual Serial Studio and ARINC Data Loader. An uninstall
# does not touch what the programs wrote in the folders of the person.
#
#   cpack --config build/<preset>/CPackConfig.cmake -B <output folder>
#
# actions/make-installers runs CPack, signs, and tests the results. Variables for cpack -D:
#
#   ICL_PACKAGE_STAGE         an installed tree to pack (absolute path), in place of the install rules. The
#                             release signs this tree. Not for macOS, where the copy loses the framework links
#   ICL_NSIS_PLUGINS          a copy of the Plugins folder of NSIS, with signed DLLs
#   ICL_UNINSTALLER_OUT       a file to write the uninstaller to, so that it can be signed
#   ICL_UNINSTALLER_SIGNED    the signed uninstaller, which goes in the installer
#
# NSIS makes the uninstaller while it makes the installer. To sign the two, cpack runs two times: the first
# run writes the uninstaller, and the second run packs the signed one.
#
# ICL_RELEASE_VERSION (cache) is the version in the names, for example 1.2.0-rc.1. The default is the
# project's. <binary dir>/icl-package.json describes the package for the tests.
# ---------------------------------------------------------------------------
include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/IclPackageWindows.cmake")

# The system libraries that Qt Quick and its X11 and Wayland plug-ins link to, and that a package does not
# hold. dpkg-shlibdeps cannot follow the private run path, so the list is written out. The test of the
# packages runs ldd in clean containers, so a missing entry fails the release.
set(ICL_PACKAGE_DEB_DEPENDS
    "libc6 (>= 2.39)" "libstdc++6 (>= 13.2)" "libgcc-s1 (>= 13)" libbrotli1 libdbus-1-3 libegl1 libfontconfig1
    libfreetype6 libgl1 "libglib2.0-0t64 | libglib2.0-0" libglx0 libgssapi-krb5-2 libopengl0 libwayland-client0
    libwayland-cursor0 libwayland-egl1 libx11-6 libx11-xcb1 libxcb-cursor0 libxcb-glx0 libxcb-icccm4 libxcb-image0
    libxcb-keysyms1 libxcb-randr0 libxcb-render-util0 libxcb-render0 libxcb-shape0 libxcb-shm0 libxcb-sync1
    libxcb-util1 libxcb-xfixes0 libxcb-xkb1 libxcb1 libxkbcommon-x11-0 libxkbcommon0 zlib1g libzstd1)
set(ICL_PACKAGE_RPM_LIBRARIES
    libbrotlidec.so.1 libdbus-1.so.3 libEGL.so.1 libfontconfig.so.1 libfreetype.so.6 libGL.so.1
    libglib-2.0.so.0 libgthread-2.0.so.0 libgssapi_krb5.so.2 libOpenGL.so.0 libwayland-client.so.0
    libwayland-cursor.so.0 libwayland-egl.so.1 libX11.so.6 libX11-xcb.so.1 libxcb-cursor.so.0 libxcb-glx.so.0 libxcb-icccm.so.4
    libxcb-image.so.0 libxcb-keysyms.so.1 libxcb-randr.so.0 libxcb-render-util.so.0 libxcb-render.so.0
    libxcb-shape.so.0 libxcb-shm.so.0 libxcb-sync.so.1 libxcb-util.so.1 libxcb-xfixes.so.0 libxcb-xkb.so.1
    libxcb.so.1 libxkbcommon-x11.so.0 libxkbcommon.so.0 libz.so.1 libzstd.so.1)

function(_icl_program_name target out)
    if(NOT TARGET ${target})
        message(FATAL_ERROR "icl_package: '${target}' is not a target")
    endif()
    get_target_property(name ${target} OUTPUT_NAME)
    if(NOT name)
        set(name "${target}")
    endif()
    set(${out} "${name}" PARENT_SCOPE)
endfunction()

# The settings of the .deb and the .rpm, and the files outside /opt. A macro: it sets variables of icl_package.
macro(_icl_package_linux)
    # The launcher entries and the icons are in the tree already. A desktop looks for them in /usr/share.
    set(copyright "${CMAKE_BINARY_DIR}/icl-package-copyright")
    string(TIMESTAMP year "%Y" UTC)
    file(CONFIGURE OUTPUT "${copyright}" @ONLY CONTENT
"Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: @ARG_DISPLAY_NAME@
Source: @PROJECT_HOMEPAGE_URL@
Comment:
 The package holds the Qt 6 libraries, plug-ins and QML modules that the
 programs use, in /opt/@ARG_NAME@. Qt is used under the GNU LGPL version 3.
 The third-party components and their licence texts are in
 /opt/@ARG_NAME@/share/doc.

Files: *
Copyright: @year@ Iain Chesworth Labs contributors
License: GPL-3+

License: GPL-3+
 This program is free software: you can redistribute it and/or modify it under
 the terms of the GNU General Public License as published by the Free Software
 Foundation, either version 3 of the License, or (at your option) any later
 version. On a Debian system, the full text is in
 /usr/share/common-licenses/GPL-3.
")
    # EXCLUDE_FROM_ALL: a usual `cmake --install` must not write to /usr.
    install(CODE "
        set(root \"\$ENV{DESTDIR}\")
        if(NOT root)
            message(FATAL_ERROR \"The component 'integration' is only for cpack\")
        endif()
        set(tree \"\${root}/opt/${ARG_NAME}\")
        file(MAKE_DIRECTORY \"\${root}/usr/bin\" \"\${root}/usr/share\")
        foreach(program IN ITEMS ${window_names} ${command_names})
            if(NOT EXISTS \"\${tree}/bin/\${program}\")
                message(FATAL_ERROR \"\${program} is not in \${tree}\")
            endif()
            file(CREATE_LINK \"/opt/${ARG_NAME}/bin/\${program}\" \"\${root}/usr/bin/\${program}\" SYMBOLIC)
        endforeach()
        foreach(program IN ITEMS ${window_names})
            if(NOT EXISTS \"\${tree}/share/applications/\${program}.desktop\")
                message(FATAL_ERROR \"\${program} has no launcher entry in share/applications\")
            endif()
        endforeach()
        file(COPY \"\${tree}/share/applications\" \"\${tree}/share/icons\" DESTINATION \"\${root}/usr/share\")
        # file(INSTALL) adds DESTDIR itself.
        file(INSTALL \"${copyright}\" DESTINATION \"/usr/share/doc/${ARG_NAME}\" RENAME copyright)
        " COMPONENT integration EXCLUDE_FROM_ALL)

    set(CPACK_GENERATOR DEB RPM)
    set(CPACK_PACKAGE_CONTACT "Iain Chesworth Labs <iainchesworth@users.noreply.github.com>")

    # 1.0.0-rc.1 is 1.0.0~rc.1-1 in the .deb and 1.0.0-0.rc.1 in the .rpm. The two sort before 1.0.0-1.
    set(CPACK_DEBIAN_PACKAGE_RELEASE 1)
    if(prerelease)
        set(CPACK_DEBIAN_PACKAGE_VERSION "${PROJECT_VERSION}~${prerelease}")
        set(CPACK_RPM_PACKAGE_RELEASE "0.${prerelease}")
    else()
        set(CPACK_DEBIAN_PACKAGE_VERSION "${PROJECT_VERSION}")
        set(CPACK_RPM_PACKAGE_RELEASE 1)
    endif()
    set(CPACK_RPM_PACKAGE_VERSION "${PROJECT_VERSION}")
    if(arch STREQUAL "arm64")
        set(CPACK_DEBIAN_PACKAGE_ARCHITECTURE arm64)
        set(CPACK_RPM_PACKAGE_ARCHITECTURE aarch64)
    else()
        set(CPACK_DEBIAN_PACKAGE_ARCHITECTURE amd64)
        set(CPACK_RPM_PACKAGE_ARCHITECTURE x86_64)
    endif()
    # GitHub changes a "~" in the name of a release file to a ".", and SHA512SUMS must name the file as it is.
    string(REPLACE "~" "." file_version "${CPACK_DEBIAN_PACKAGE_VERSION}")
    set(CPACK_DEBIAN_FILE_NAME "${ARG_NAME}_${file_version}-1_${CPACK_DEBIAN_PACKAGE_ARCHITECTURE}.deb")
    set(CPACK_DEBIAN_PACKAGE_SECTION "${ARG_SECTION}")
    set(CPACK_DEBIAN_PACKAGE_PRIORITY optional)
    set(CPACK_DEBIAN_PACKAGE_HOMEPAGE "${PROJECT_HOMEPAGE_URL}")
    set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS OFF)
    list(JOIN ICL_PACKAGE_DEB_DEPENDS ", " CPACK_DEBIAN_PACKAGE_DEPENDS)
    if(ARG_DEB_DEPENDS)
        list(JOIN ARG_DEB_DEPENDS ", " more)
        string(APPEND CPACK_DEBIAN_PACKAGE_DEPENDS ", ${more}")
    endif()

    set(CPACK_RPM_FILE_NAME RPM-DEFAULT)
    set(CPACK_RPM_PACKAGE_LICENSE "GPL-3.0-or-later")
    set(CPACK_RPM_PACKAGE_URL "${PROJECT_HOMEPAGE_URL}")
    set(CPACK_RPM_PACKAGE_DESCRIPTION "${ARG_DESCRIPTION}")
    set(CPACK_PACKAGE_RELOCATABLE OFF)
    set(CPACK_RPM_PACKAGE_AUTOREQ ON)
    set(libraries ${ICL_PACKAGE_RPM_LIBRARIES} ${ARG_RPM_LIBRARIES})
    list(TRANSFORM libraries APPEND "()(64bit)")
    list(JOIN libraries ", " CPACK_RPM_PACKAGE_REQUIRES)
    # These folders belong to the system.
    set(CPACK_RPM_EXCLUDE_FROM_AUTO_FILELIST_ADDITION
        /opt /usr /usr/bin /usr/share /usr/share/applications /usr/share/doc /usr/share/icons
        /usr/share/icons/hicolor /usr/share/icons/hicolor/scalable /usr/share/icons/hicolor/scalable/apps)
    foreach(size 16 22 24 32 48 64 128 256 512)
        list(APPEND CPACK_RPM_EXCLUDE_FROM_AUTO_FILELIST_ADDITION
            "/usr/share/icons/hicolor/${size}x${size}" "/usr/share/icons/hicolor/${size}x${size}/apps")
    endforeach()
    # rpmbuild finds what the programs need from the C and the C++ library. It must not offer the private Qt to
    # other programs, nor ask the system for it. It leaves each file as it was built and tested.
    set(CPACK_RPM_SPEC_MORE_DEFINE "
%global __provides_exclude_from ^/opt/${ARG_NAME}/.*$
%global __requires_exclude_from ^/opt/${ARG_NAME}/(lib|plugins|qml)/.*$
%global __requires_exclude ^lib(Qt6.*|icu.*)[.]so.*$
%global __os_install_post %{nil}
%global debug_package %{nil}
%global _build_id_links none")
endmacro()

function(icl_package)
    cmake_parse_arguments(PARSE_ARGV 0 ARG "" "NAME;DISPLAY_NAME;DESCRIPTION;ICON;SECTION"
        "WINDOW_PROGRAMS;COMMAND_PROGRAMS;OTHER_PROGRAMS;DEB_DEPENDS;RPM_LIBRARIES")
    foreach(required NAME DISPLAY_NAME WINDOW_PROGRAMS)
        if(NOT ARG_${required})
            message(FATAL_ERROR "icl_package: ${required} is required")
        endif()
    endforeach()
    if(NOT ARG_NAME MATCHES "^[a-z][a-z0-9-]+$")
        message(FATAL_ERROR "icl_package: NAME must have only a-z, 0-9 and '-': ${ARG_NAME}")
    endif()
    if(ARG_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "icl_package: unknown arguments: ${ARG_UNPARSED_ARGUMENTS}")
    endif()
    if(NOT ARG_DESCRIPTION)
        set(ARG_DESCRIPTION "${PROJECT_DESCRIPTION}")
    endif()
    if(NOT ARG_SECTION)
        set(ARG_SECTION electronics)
    endif()

    set(ICL_RELEASE_VERSION "${PROJECT_VERSION}" CACHE STRING
        "The version in the names of the packages, with the pre-release label")
    string(FIND "${ICL_RELEASE_VERSION}" "${PROJECT_VERSION}" at)
    if(NOT at EQUAL 0)
        message(FATAL_ERROR "ICL_RELEASE_VERSION (${ICL_RELEASE_VERSION}) must start with ${PROJECT_VERSION}")
    endif()
    string(REGEX REPLACE "^[0-9.]+-?" "" prerelease "${ICL_RELEASE_VERSION}")
    string(REGEX REPLACE "[^A-Za-z0-9.]" "." prerelease "${prerelease}")

    # CMAKE_SYSTEM_PROCESSOR is AMD64 on Windows, x86_64 on Linux and arm64 on a Mac.
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|ARM64|aarch64)$")
        set(arch arm64)
    else()
        set(arch x86_64)
    endif()

    set(window_names)
    set(CPACK_PACKAGE_EXECUTABLES)
    set(window_json "[]")
    foreach(target IN LISTS ARG_WINDOW_PROGRAMS)
        _icl_program_name(${target} name)
        get_target_property(title ${target} MACOSX_BUNDLE_BUNDLE_NAME) # DISPLAY_NAME of icl_install_qt_app
        if(NOT title)
            set(title "${name}")
        endif()
        list(APPEND window_names "${name}")
        list(APPEND CPACK_PACKAGE_EXECUTABLES "${name}" "${title}")
        string(JSON count LENGTH "${window_json}")
        string(JSON window_json SET "${window_json}" ${count} "{\"program\": \"${name}\", \"title\": \"${title}\"}")
    endforeach()
    set(command_names)
    foreach(target IN LISTS ARG_COMMAND_PROGRAMS)
        _icl_program_name(${target} name)
        list(APPEND command_names "${name}")
    endforeach()

    set(CPACK_PACKAGE_NAME "${ARG_NAME}")
    set(CPACK_PACKAGE_VENDOR "Iain Chesworth Labs")
    set(CPACK_PACKAGE_VERSION "${PROJECT_VERSION}")
    set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "${PROJECT_DESCRIPTION}")
    set(CPACK_PACKAGE_DESCRIPTION "${ARG_DESCRIPTION}")
    set(CPACK_PACKAGE_HOMEPAGE_URL "${PROJECT_HOMEPAGE_URL}")
    set(CPACK_PACKAGE_INSTALL_DIRECTORY "${ARG_DISPLAY_NAME}")
    set(CPACK_RESOURCE_FILE_LICENSE "${PROJECT_SOURCE_DIR}/LICENSE")
    set(CPACK_MONOLITHIC_INSTALL ON)
    set(CPACK_VERBATIM_VARIABLES ON)
    set(CPACK_SOURCE_GENERATOR "")
    if(WIN32)
        set(system windows)
    elseif(APPLE)
        set(system macos)
    else()
        set(system linux)
    endif()
    set(CPACK_PACKAGE_FILE_NAME "${ARG_NAME}-${ICL_RELEASE_VERSION}-${system}-${arch}")

    set(install_prefix /)
    set(components ALL)
    if(WIN32)
        _icl_package_windows()
    elseif(APPLE)
        set(CPACK_GENERATOR DragNDrop)
        set(CPACK_DMG_FORMAT UDZO)
        set(CPACK_DMG_VOLUME_NAME "${ARG_DISPLAY_NAME} ${ICL_RELEASE_VERSION}")
        # macdeployqt signs a bundle before the install rules add the licences and the data to it, and each new
        # file breaks the signature. A Mac with Apple silicon starts no program without a signature.
        foreach(program IN LISTS ARG_WINDOW_PROGRAMS)
            install(CODE "execute_process(COMMAND codesign --force --deep --sign -
                \"\$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/${program}.app\" COMMAND_ERROR_IS_FATAL ANY)")
        endforeach()
    else()
        _icl_package_linux()
        set(install_prefix "/opt/${ARG_NAME}")
        set(components ALL integration)
    endif()

    # CPack reads this file when it runs, for each generator.
    set(CPACK_PROJECT_CONFIG_FILE "${CMAKE_BINARY_DIR}/IclPackageOptions.cmake")
    file(CONFIGURE OUTPUT "${CPACK_PROJECT_CONFIG_FILE}" @ONLY CONTENT [==[# Written by IclPackage.cmake
set(CPACK_PACKAGING_INSTALL_PREFIX "@install_prefix@")
set(_icl_components "@components@")
if(ICL_PACKAGE_STAGE)
    if(NOT IS_ABSOLUTE "${ICL_PACKAGE_STAGE}" OR NOT IS_DIRECTORY "${ICL_PACKAGE_STAGE}/bin")
        message(FATAL_ERROR "ICL_PACKAGE_STAGE is not the absolute path of an installed tree: ${ICL_PACKAGE_STAGE}")
    endif()
    set(CPACK_INSTALLED_DIRECTORIES "${ICL_PACKAGE_STAGE}" "@install_prefix@")
    list(REMOVE_ITEM _icl_components ALL)
endif()
set(CPACK_INSTALL_CMAKE_PROJECTS "")
foreach(_icl_component IN LISTS _icl_components)
    list(APPEND CPACK_INSTALL_CMAKE_PROJECTS "@CMAKE_BINARY_DIR@" "@PROJECT_NAME@" "${_icl_component}" "/")
endforeach()
if(CPACK_GENERATOR STREQUAL "NSIS")
    # Installed apps shows this version. The Linux packages have a field for the pre-release label.
    set(CPACK_PACKAGE_VERSION "@ICL_RELEASE_VERSION@")
    include("@CMAKE_CURRENT_FUNCTION_LIST_DIR@/IclPackageWindows.cmake")
    _icl_package_signed_parts()
endif()
]==])

    set(json "{}")
    foreach(pair IN ITEMS "name=${ARG_NAME}" "display_name=${ARG_DISPLAY_NAME}" "version=${ICL_RELEASE_VERSION}"
                          "file_name=${CPACK_PACKAGE_FILE_NAME}")
        string(REGEX MATCH "^([a-z_]+)=(.*)$" matched "${pair}")
        string(JSON json SET "${json}" "${CMAKE_MATCH_1}" "\"${CMAKE_MATCH_2}\"")
    endforeach()
    string(JSON json SET "${json}" windows "${window_json}")
    foreach(pair IN ITEMS "commands=${command_names}" "others=${ARG_OTHER_PROGRAMS}")
        string(REGEX MATCH "^([a-z]+)=(.*)$" matched "${pair}")
        set(key "${CMAKE_MATCH_1}")
        set(items "${CMAKE_MATCH_2}")
        list(JOIN items "\", \"" items)
        if(items)
            set(items "\"${items}\"")
        endif()
        string(JSON json SET "${json}" "${key}" "[${items}]")
    endforeach()
    file(WRITE "${CMAKE_BINARY_DIR}/icl-package.json" "${json}\n")

    include(CPack)
endfunction()
