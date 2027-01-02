# SPDX-License-Identifier: GPL-3.0-or-later
#
#   icl_install_qt_app(<target>
#       BUNDLE_IDENTIFIER <reverse.domain.name>
#       [DISPLAY_NAME <name>]
#       [LOCAL_NETWORK_USAGE <sentence>]
#       [DOCUMENTS_USAGE <sentence>]
#       [NOTICE_EXCLUDE <vcpkg package>...]
#       [NOTICE_PACKAGES <vcpkg package>...]
#       [BUILD_INFO <target>])
#
# Everything a Qt application needs to be packaged, in one call from the application's directory,
# after qt_add_executable and qt_add_qml_module:
#
#   - macOS bundle properties (the identifier, the name, and the version taken from PROJECT_VERSION,
#     so the property list says 0.1.0 and not 0.1), and the install rules for the bundle or the program;
#   - the Qt deploy step, which copies the Qt libraries, plugins and QML modules next to the program so
#     the installed tree runs on a machine without Qt; the QML debugging plugins (qmltooling) are
#     removed from it, because a shipped program should not accept a debugger connection;
#   - the licence files: LICENSE, the LICENSES directory when there is one, THIRD-PARTY-NOTICES.txt
#     (see IclNotices.cmake) and SOURCE.txt naming the commit. They go to share/doc/<name> and, on
#     macOS, to <name>.app/Contents/Resources/doc, so the bundle carries them.
#
#   - a program with a window on Windows (WIN32_EXECUTABLE), so that no console opens with it. A target
#     that sets the property itself keeps its value.
#
# LOCAL_NETWORK_USAGE and DOCUMENTS_USAGE are the sentences that macOS shows when it asks the person for
# access to the local network (macOS 15 and later) or to the Documents folder. Give the first one to a
# program that connects to an address on the local network, and the second one to a program that writes
# to Documents without a file dialog. A sentence says what the program does with the access.
#
# BUILD_INFO puts the build information and the list of components (see IclBuildInfo.cmake) in a target, usually the
# library with the user interface, as the Qt resource :/icl/build-info.json. The components are those of
# THIRD-PARTY-NOTICES.txt, and SOURCE.txt names the same commit.
#
# In the scope of the caller, the function sets where to install the other files of the program:
#
#   ICL_APP_PROGRAM_DIR   helper programs: bin, or <name>.app/Contents/MacOS
#   ICL_APP_DATA_DIR      data files: bin, or <name>.app/Contents/Resources. Do not put data in
#                         Contents/MacOS, because codesign accepts only signed code there. The program
#                         finds it at applicationDirPath() on Windows and Linux, and at ../Resources on macOS
#   ICL_APP_BUILD_DATA_DIR  the same place in the build tree, for a target that copies the data there. The
#                         install rules copy the complete bundle, so data in Contents/MacOS of the build tree
#                         also comes into the package
#
# The target's OUTPUT_NAME is used as <name> when it is set. Call project() with VERSION and
# HOMEPAGE_URL first. There are no placeholders: BUNDLE_IDENTIFIER is required.

include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/IclNotices.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/IclBuildInfo.cmake")

# Writes the property list template with the sentences that macOS shows. CMake fills in the MACOSX_BUNDLE names.
# Reads ARG_LOCAL_NETWORK_USAGE and ARG_DOCUMENTS_USAGE of icl_install_qt_app.
function(_icl_write_info_plist target)
    set(usage "")
    foreach(pair IN ITEMS LOCAL_NETWORK_USAGE:NSLocalNetworkUsageDescription
                          DOCUMENTS_USAGE:NSDocumentsFolderUsageDescription)
        string(REPLACE ":" ";" pair "${pair}")
        list(GET pair 0 argument)
        list(GET pair 1 key)
        if(ARG_${argument})
            string(REPLACE "&" "&amp;" text "${ARG_${argument}}")
            string(REPLACE "<" "&lt;" text "${text}")
            string(APPEND usage "  <key>${key}</key>\n  <string>${text}</string>\n")
        endif()
    endforeach()
    if(NOT usage)
        return() # CMake's own template is sufficient
    endif()
    set(head [[<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>English</string>
  <key>CFBundleExecutable</key>
  <string>${MACOSX_BUNDLE_EXECUTABLE_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>${MACOSX_BUNDLE_ICON_FILE}</string>
  <key>CFBundleIdentifier</key>
  <string>${MACOSX_BUNDLE_GUI_IDENTIFIER}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${MACOSX_BUNDLE_BUNDLE_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${MACOSX_BUNDLE_SHORT_VERSION_STRING}</string>
  <key>CFBundleVersion</key>
  <string>${MACOSX_BUNDLE_BUNDLE_VERSION}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>${MACOSX_BUNDLE_COPYRIGHT}</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
]])
    set(plist "${CMAKE_CURRENT_BINARY_DIR}/${target}-Info.plist.in")
    file(WRITE "${plist}" "${head}${usage}</dict>\n</plist>\n")
    set_target_properties(${target} PROPERTIES MACOSX_BUNDLE_INFO_PLIST "${plist}")
endfunction()

function(icl_install_qt_app target)
    cmake_parse_arguments(ARG "" "BUNDLE_IDENTIFIER;DISPLAY_NAME;LOCAL_NETWORK_USAGE;DOCUMENTS_USAGE;BUILD_INFO" "NOTICE_EXCLUDE;NOTICE_PACKAGES" ${ARGN})
    if(NOT TARGET ${target})
        message(FATAL_ERROR "icl_install_qt_app: '${target}' is not a target")
    endif()
    if(NOT ARG_BUNDLE_IDENTIFIER)
        message(FATAL_ERROR "icl_install_qt_app: BUNDLE_IDENTIFIER is required (for example io.github.owner.name)")
    endif()
    if(NOT PROJECT_VERSION)
        message(FATAL_ERROR "icl_install_qt_app: call project() with VERSION first")
    endif()

    get_target_property(name ${target} OUTPUT_NAME)
    if(NOT name)
        set(name ${target})
    endif()
    if(NOT ARG_DISPLAY_NAME)
        set(ARG_DISPLAY_NAME "${name}")
    endif()

    # The bundle properties are read when Info.plist is generated and mean nothing elsewhere.
    set_target_properties(${target} PROPERTIES
        MACOSX_BUNDLE ON
        MACOSX_BUNDLE_GUI_IDENTIFIER "${ARG_BUNDLE_IDENTIFIER}"
        MACOSX_BUNDLE_BUNDLE_NAME "${ARG_DISPLAY_NAME}"
        MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
        MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}")

    _icl_write_info_plist(${target})

    get_target_property(is_window_program ${target} WIN32_EXECUTABLE)
    if(is_window_program MATCHES "NOTFOUND$")
        set_target_properties(${target} PROPERTIES WIN32_EXECUTABLE ON)
    endif()

    if(APPLE)
        set(ICL_APP_PROGRAM_DIR "${name}.app/Contents/MacOS" PARENT_SCOPE)
        set(ICL_APP_DATA_DIR "${name}.app/Contents/Resources" PARENT_SCOPE)
        set(ICL_APP_BUILD_DATA_DIR "$<TARGET_BUNDLE_CONTENT_DIR:${target}>/Resources" PARENT_SCOPE)
    else()
        set(ICL_APP_PROGRAM_DIR bin PARENT_SCOPE)
        set(ICL_APP_DATA_DIR bin PARENT_SCOPE)
        set(ICL_APP_BUILD_DATA_DIR "$<TARGET_FILE_DIR:${target}>" PARENT_SCOPE)
    endif()

    install(TARGETS ${target}
        BUNDLE DESTINATION .
        RUNTIME DESTINATION bin)

    qt_generate_deploy_qml_app_script(
        TARGET ${target}
        OUTPUT_SCRIPT deploy_script
        NO_UNSUPPORTED_PLATFORM_ERROR
        NO_TRANSLATIONS)
    install(SCRIPT "${deploy_script}")

    if(APPLE)
        set(doc_dir "${name}.app/Contents/Resources/doc")
        set(plugin_dirs "${name}.app/Contents/PlugIns/qmltooling")
    else()
        set(doc_dir "share/doc/${name}")
        set(plugin_dirs "plugins/qmltooling" "bin/plugins/qmltooling")
    endif()

    # Runs after the deploy script, which installs the plugin directory.
    install(CODE "
        foreach(dir IN ITEMS ${plugin_dirs})
            file(REMOVE_RECURSE \"\$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/\${dir}\")
        endforeach()")

    set(notices "${CMAKE_CURRENT_BINARY_DIR}/${name}-THIRD-PARTY-NOTICES.txt")
    icl_generate_notices(
        OUTPUT "${notices}"
        NAME "${ARG_DISPLAY_NAME}"
        QT_VERSION "${Qt6_VERSION}"
        PACKAGES ${ARG_NOTICE_PACKAGES}
        EXCLUDE ${ARG_NOTICE_EXCLUDE})
    install(FILES "${notices}" DESTINATION "${doc_dir}" RENAME THIRD-PARTY-NOTICES.txt)
    install(FILES "${PROJECT_SOURCE_DIR}/LICENSE" DESTINATION "${doc_dir}")
    if(IS_DIRECTORY "${PROJECT_SOURCE_DIR}/LICENSES")
        install(DIRECTORY "${PROJECT_SOURCE_DIR}/LICENSES" DESTINATION "${doc_dir}")
    endif()

    set(build_info "")
    if(ARG_BUILD_INFO)
        set(build_info "${CMAKE_CURRENT_BINARY_DIR}/${name}-build-info.json")
        icl_build_info(${target}_build_info
            OUTPUT "${build_info}"
            NAME "${ARG_DISPLAY_NAME}"
            QT_VERSION "${Qt6_VERSION}"
            PACKAGES ${ARG_NOTICE_PACKAGES}
            EXCLUDE ${ARG_NOTICE_EXCLUDE})
        set_source_files_properties("${build_info}" PROPERTIES GENERATED ON QT_RESOURCE_ALIAS build-info.json)
        qt_add_resources(${ARG_BUILD_INFO} ${target}_build_info PREFIX "/icl" FILES "${build_info}")
        add_dependencies(${ARG_BUILD_INFO} ${target}_build_info)
    endif()

    install(CODE "
        include([[${CMAKE_CURRENT_FUNCTION_LIST_DIR}/IclNotices.cmake]])
        icl_write_source_info(
            OUTPUT \"\$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/${doc_dir}/SOURCE.txt\"
            NAME [[${ARG_DISPLAY_NAME}]]
            VERSION [[${PROJECT_VERSION}]]
            SOURCE_DIR [[${PROJECT_SOURCE_DIR}]]
            URL [[${PROJECT_HOMEPAGE_URL}]]
            QT_VERSION [[${Qt6_VERSION}]]
            BUILD_INFO [[${build_info}]])")
endfunction()
