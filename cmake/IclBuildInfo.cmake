# SPDX-License-Identifier: GPL-3.0-or-later
#
# What a program is made from, as data that the program can show in its About box (standard section 7.5).
#
#   icl_build_info(<new target>
#       OUTPUT <file> NAME <name>
#       [LICENCE <SPDX expression>]
#       [LICENCE_FILE <file>]
#       [QT_VERSION <version>]
#       [PACKAGES <vcpkg package>...]
#       [EXCLUDE <vcpkg package>...]
#       [MANIFEST <vcpkg.json>]
#       [INSTALLED_DIR <dir>])
#
# The new target writes <file> in each build, and only when its contents change, so a build with no new commit does
# not link the program again. Embed the file in the program, and make the program depend on the target.
# icl_install_qt_app(... BUILD_INFO <target>) does this for a Qt program.
#
# PACKAGES, EXCLUDE, MANIFEST and INSTALLED_DIR select the components, as in icl_generate_notices. The configure stops
# when vcpkg installed a library that is not in the list and not in EXCLUDE. Thus a new dependency, also one of a
# dependency, cannot be absent from the About box. LICENCE is GPL-3.0-or-later and LICENCE_FILE is the LICENSE of the
# project if you do not give them.
#
# The file is one JSON object. A reader must ignore a name that it does not know. "format" changes only when a name
# goes away or gets a different meaning.
#
#   format             1
#   name, version, homepage, licence, licence_text
#   commit             40 digits, or "unknown"
#   commit_date        the date of the commit (ISO 8601), or "". There is no build time: it would change each build
#   describe           the commit as git describes it from the tags, or ""
#   changed_files      true when the source had changes that are not in the commit, false, or null when unknown
#   build_number       the number of the GitHub Actions run, or "" for a build on a different computer
#   build_type, compiler, system, architecture, qt
#   components         a list of objects with name, version, licence (an SPDX expression), homepage and text
#
# The file has no path, no user name and no computer name.

include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/IclNotices.cmake")

# A JSON string, with its quotation marks.
function(_icl_json_string out text)
    string(REPLACE "\\" "\\\\" text "${text}")
    string(REPLACE "\"" "\\\"" text "${text}")
    string(REPLACE "\r\n" "\n" text "${text}")
    string(REPLACE "\n" "\\n" text "${text}")
    string(REPLACE "\t" "\\t" text "${text}")
    string(ASCII 1 first)
    string(ASCII 31 last)
    string(REGEX REPLACE "[${first}-${last}]" "" text "${text}") # Page breaks of old licence files
    set(${out} "\"${text}\"" PARENT_SCOPE)
endfunction()

# Sets each <name> <text> pair in the JSON object <var>.
function(_icl_json_set var)
    set(json "${${var}}")
    math(EXPR last "${ARGC} - 1")
    foreach(index RANGE 1 ${last} 2)
        math(EXPR value_index "${index} + 1")
        _icl_json_string(value "${ARGV${value_index}}")
        string(JSON json SET "${json}" "${ARGV${index}}" "${value}")
    endforeach()
    set(${var} "${json}" PARENT_SCOPE)
endfunction()

# Stops when vcpkg installed headers, libraries or programs of a package that is not in the arguments.
function(_icl_check_components installed_dir)
    cmake_path(GET installed_dir FILENAME triplet)
    cmake_path(GET installed_dir PARENT_PATH root)
    file(GLOB lists "${root}/vcpkg/info/*_${triplet}.list")
    set(absent "")
    foreach(list IN LISTS lists)
        file(STRINGS "${list}" files REGEX "^${triplet}/(debug/)?(include|lib|bin)/.+" LIMIT_COUNT 1)
        cmake_path(GET list FILENAME package)
        string(REGEX REPLACE "_.*" "" package "${package}") # The name of a vcpkg package has no "_"
        if(files AND NOT package IN_LIST ARGN)
            list(APPEND absent "${package}")
        endif()
    endforeach()
    if(absent)
        list(JOIN absent ", " absent)
        message(FATAL_ERROR
            "icl_build_info: vcpkg installed components that are not in the list: ${absent}.\n"
            "Add each one that the program contains to PACKAGES (NOTICE_PACKAGES of icl_install_qt_app), and each one "
            "that it does not contain (tests, tools) to EXCLUDE (NOTICE_EXCLUDE).")
    endif()
endfunction()

function(icl_build_info target)
    cmake_parse_arguments(ARG "" "OUTPUT;NAME;LICENCE;LICENCE_FILE;QT_VERSION;MANIFEST;INSTALLED_DIR" "PACKAGES;EXCLUDE"
        ${ARGN})
    if(NOT ARG_OUTPUT OR NOT ARG_NAME)
        message(FATAL_ERROR "icl_build_info: OUTPUT and NAME are required")
    endif()
    if(NOT ARG_LICENCE)
        set(ARG_LICENCE "GPL-3.0-or-later")
    endif()
    if(NOT ARG_LICENCE_FILE)
        set(ARG_LICENCE_FILE "${PROJECT_SOURCE_DIR}/LICENSE")
    endif()
    _icl_notice_packages(packages installed_dir MANIFEST "${ARG_MANIFEST}" INSTALLED_DIR "${ARG_INSTALLED_DIR}"
        PACKAGES ${ARG_PACKAGES} EXCLUDE ${ARG_EXCLUDE})

    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${ARG_LICENCE_FILE}")
    file(READ "${ARG_LICENCE_FILE}" licence_text)
    set(architecture "${CMAKE_SYSTEM_PROCESSOR}")
    if(APPLE AND CMAKE_OSX_ARCHITECTURES)
        set(architecture "${CMAKE_OSX_ARCHITECTURES}")
    endif()
    set(json "{\"format\": 1, \"components\": []}")
    _icl_json_set(json
        name "${ARG_NAME}"
        version "${PROJECT_VERSION}"
        homepage "${PROJECT_HOMEPAGE_URL}"
        licence "${ARG_LICENCE}"
        licence_text "${licence_text}"
        compiler "${CMAKE_CXX_COMPILER_ID} ${CMAKE_CXX_COMPILER_VERSION}"
        system "${CMAKE_SYSTEM_NAME}"
        architecture "${architecture}"
        qt "${ARG_QT_VERSION}")

    set(count 0)
    if(ARG_QT_VERSION)
        _icl_qt_notice(text "${ARG_QT_VERSION}")
        set(component "{}")
        _icl_json_set(component name Qt version "${ARG_QT_VERSION}"
            licence "LGPL-3.0-only OR GPL-2.0-only OR GPL-3.0-only" homepage "https://www.qt.io" text "${text}")
        string(JSON json SET "${json}" components ${count} "${component}")
        math(EXPR count "${count} + 1")
    endif()
    foreach(package IN LISTS packages)
        set(share "${installed_dir}/share/${package}")
        if(NOT EXISTS "${share}/copyright")
            message(FATAL_ERROR "icl_build_info: no licence file in '${installed_dir}' for: ${package}")
        endif()
        file(READ "${share}/copyright" text)
        set(version "")
        set(licence "")
        set(homepage "")
        if(EXISTS "${share}/vcpkg.spdx.json")
            file(READ "${share}/vcpkg.spdx.json" spdx) # The first package is the port
            string(JSON version ERROR_VARIABLE no_version GET "${spdx}" packages 0 versionInfo)
            string(JSON licence ERROR_VARIABLE no_licence GET "${spdx}" packages 0 licenseConcluded)
            string(JSON homepage ERROR_VARIABLE no_homepage GET "${spdx}" packages 0 homepage)
            string(REGEX REPLACE "#.*" "" version "${version}") # The number of the port, not of the component
        endif()
        foreach(field IN ITEMS version licence homepage)
            if("${${field}}" MATCHES "NOTFOUND$|^NOASSERTION$")
                set(${field} "")
            endif()
        endforeach()
        set(component "{}")
        _icl_json_set(component name "${package}" version "${version}" licence "${licence}" homepage "${homepage}"
            text "${text}")
        string(JSON json SET "${json}" components ${count} "${component}")
        math(EXPR count "${count} + 1")
    endforeach()
    if(installed_dir)
        _icl_check_components("${installed_dir}" ${packages} ${ARG_EXCLUDE})
    endif()

    set(configured "${CMAKE_CURRENT_BINARY_DIR}/${target}.configured.json")
    file(WRITE "${configured}" "${json}\n")
    add_custom_target(${target}
        COMMAND "${CMAKE_COMMAND}" "-DINPUT=${configured}" "-DOUTPUT=${ARG_OUTPUT}" "-DSOURCE_DIR=${PROJECT_SOURCE_DIR}"
            "-DBUILD_TYPE=$<CONFIG>" -P "${CMAKE_CURRENT_FUNCTION_LIST_FILE}"
        BYPRODUCTS "${ARG_OUTPUT}"
        COMMENT "Writing the build information of ${ARG_NAME}"
        VERBATIM)
endfunction()

# The step of the build: it adds what can change without a new configure.
function(_icl_write_build_info)
    file(READ "${INPUT}" json)
    _icl_source_commit("${SOURCE_DIR}" commit describe)
    set(date "")
    set(changed null)
    find_program(git_program git)
    if(git_program AND describe)
        execute_process(COMMAND "${git_program}" -C "${SOURCE_DIR}" show --no-patch --format=%cI HEAD
            OUTPUT_VARIABLE date OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
        execute_process(COMMAND "${git_program}" -C "${SOURCE_DIR}" status --porcelain --untracked-files=no
            OUTPUT_VARIABLE changes OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET RESULT_VARIABLE status)
        if(status EQUAL 0 AND changes)
            set(changed true)
        elseif(status EQUAL 0)
            set(changed false)
        endif()
    endif()
    _icl_json_set(json
        commit "${commit}"
        commit_date "${date}"
        describe "${describe}"
        build_number "$ENV{GITHUB_RUN_NUMBER}"
        build_type "${BUILD_TYPE}")
    string(JSON json SET "${json}" changed_files ${changed})
    set(previous "")
    if(EXISTS "${OUTPUT}")
        file(READ "${OUTPUT}" previous)
    endif()
    if(NOT previous STREQUAL "${json}\n")
        file(WRITE "${OUTPUT}" "${json}\n")
    endif()
endfunction()

if(CMAKE_SCRIPT_MODE_FILE STREQUAL CMAKE_CURRENT_LIST_FILE)
    _icl_write_build_info()
endif()
