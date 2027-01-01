# SPDX-License-Identifier: GPL-3.0-or-later
# ---------------------------------------------------------------------------
# IclTracy.cmake
#
# Defines the INTERFACE target icl::tracy. With ICL_ENABLE_TRACY on it links
# Tracy's client (from vcpkg) and defines TRACY_ENABLE. With it off the target
# is empty and Tracy need not be installed.
#
# An application has Tracy in every build (docs/standard.md, section 8). On
# means "built in", not "running": the program starts the client in a Debug
# build, and in a release build only when the person asks for it. The default
# follows vcpkg's manifest feature "profiling", so a preset that selects the
# feature has Tracy. It stays off for sanitizer, coverage and fuzz builds
# (a sanitizer with Tracy stops the configure; see IclSanitizers.cmake), and on
# Android, iOS and WebAssembly, where a project turns it on itself if it can.
#
# An application whose releases must not contain Tracy says why, before the
# include. Tracy is then off by default in a build that is not Debug. Turning it
# on there, to profile optimised code, gives a warning not to distribute it:
#
#   set(ICL_TRACY_RELEASE_OPT_OUT "a loader on an aircraft network opens no port")
#
# The client's own options (TRACY_ON_DEMAND, TRACY_MANUAL_LIFETIME, ...) belong
# to the Tracy port, which exports them. Defining them here would reach only the
# code that uses the client, and the two halves would not agree. This file reads
# them and reports a client that does not follow the standard.
#
# Platforms without a socket-based Tracy client (WebAssembly) use the in-process
# recorder instead: set ICL_TRACY_IN_PROCESS=ON and provide the recorder through
# the project's own ProfileRecorder module.
# ---------------------------------------------------------------------------

include_guard(GLOBAL)

set(_icl_tracy_possible ON)
if(ICL_SANITIZERS OR ICL_ENABLE_COVERAGE OR ICL_ENABLE_FUZZING OR ANDROID OR EMSCRIPTEN OR IOS)
    set(_icl_tracy_possible OFF)
endif()
set(_icl_tracy_release OFF)
if(CMAKE_BUILD_TYPE AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
    set(_icl_tracy_release ON)
endif()

set(_icl_tracy_default OFF)
if("profiling" IN_LIST VCPKG_MANIFEST_FEATURES AND _icl_tracy_possible
   AND NOT (_icl_tracy_release AND ICL_TRACY_RELEASE_OPT_OUT))
    set(_icl_tracy_default ON)
endif()

option(ICL_ENABLE_TRACY "Build the Tracy profiler client in" ${_icl_tracy_default})
option(ICL_TRACY_IN_PROCESS "Use the in-process recorder instead of the Tracy client" OFF)

add_library(icl_tracy INTERFACE)
add_library(icl::tracy ALIAS icl_tracy)

if(ICL_ENABLE_TRACY AND _icl_tracy_release AND ICL_TRACY_RELEASE_OPT_OUT)
    message(WARNING
        "ICL_ENABLE_TRACY is on in this ${CMAKE_BUILD_TYPE} build. Do not distribute it: this project keeps Tracy "
        "out of its releases (${ICL_TRACY_RELEASE_OPT_OUT}).")
endif()

if(_icl_tracy_release AND _icl_tracy_possible AND NOT ICL_ENABLE_TRACY AND NOT ICL_TRACY_IN_PROCESS
   AND NOT ICL_TRACY_RELEASE_OPT_OUT)
    # Also seen in an old build directory, whose cache keeps the OFF of an earlier default.
    message(WARNING
        "This ${CMAKE_BUILD_TYPE} build has no Tracy profiler in it. An application has one in every build, "
        "off until the person turns it on (icl-common-infra, docs/standard.md, section 8). Select the vcpkg "
        "feature \"profiling\" and set ICL_ENABLE_TRACY=ON, or set ICL_TRACY_RELEASE_OPT_OUT to the reason "
        "for leaving it out.")
endif()

if(ICL_ENABLE_TRACY AND NOT ICL_TRACY_IN_PROCESS)
    find_package(Tracy CONFIG REQUIRED)
    target_link_libraries(icl_tracy INTERFACE Tracy::TracyClient)
    target_compile_definitions(icl_tracy INTERFACE TRACY_ENABLE)

    get_target_property(_icl_tracy_options Tracy::TracyClient INTERFACE_COMPILE_DEFINITIONS)
    # Without one of these a release build listens, or records, without being asked.
    set(_icl_tracy_missing "")
    foreach(_icl_tracy_option IN ITEMS TRACY_MANUAL_LIFETIME TRACY_ON_DEMAND)
        if(NOT _icl_tracy_option IN_LIST _icl_tracy_options)
            list(APPEND _icl_tracy_missing ${_icl_tracy_option})
        endif()
    endforeach()
    if(_icl_tracy_missing AND _icl_tracy_release)
        list(JOIN _icl_tracy_missing ", " _icl_tracy_missing)
        message(FATAL_ERROR
            "The Tracy client in '${Tracy_DIR}' was built without ${_icl_tracy_missing}. A release build needs "
            "them, so that the profiler is off until the person turns it on. Use an overlay port that sets them, "
            "such as cmake/ports/tracy of icl-cpp-template.")
    endif()

    # Without one of these the client works, but is not fit for a person's computer.
    if(NOT "TRACY_NO_CODE_TRANSFER" IN_LIST _icl_tracy_options)
        list(APPEND _icl_tracy_missing
            "TRACY_NO_CODE_TRANSFER (a connected profiler can read the person's files)")
    endif()
    if(NOT "TRACY_TIMER_FALLBACK" IN_LIST _icl_tracy_options)
        list(APPEND _icl_tracy_missing
            "TRACY_TIMER_FALLBACK (the client ends the program on a processor without an invariant TSC)")
    endif()
    if(NOT IOS AND NOT "TRACY_NO_BROADCAST" IN_LIST _icl_tracy_options
       AND NOT "TRACY_ONLY_LOCALHOST" IN_LIST _icl_tracy_options)
        list(APPEND _icl_tracy_missing
            "TRACY_NO_BROADCAST or TRACY_ONLY_LOCALHOST (the client announces itself on the network)")
    endif()
    if(_icl_tracy_missing)
        list(JOIN _icl_tracy_missing "\n  " _icl_tracy_missing)
        message(WARNING
            "The Tracy client in '${Tracy_DIR}' was built without:\n  ${_icl_tracy_missing}\n"
            "Set them in the project's Tracy port (docs/standard.md, section 8).")
    endif()
    unset(_icl_tracy_options)
    unset(_icl_tracy_missing)
endif()

unset(_icl_tracy_possible)
unset(_icl_tracy_release)
unset(_icl_tracy_default)
