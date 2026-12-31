# SPDX-License-Identifier: GPL-3.0-or-later
# The Windows part of IclPackage.cmake: the CPack settings of the NSIS setup program, and what the setup
# program does in addition to CPack's template. Do not include it yourself.
#
# CPack's template (Modules/Internal/CPack/NSIS.template.in in CMake) uninstalls the earlier version before
# the first page. The package uses a copy with two changes, and each text must match exactly once, or the
# configure step stops:
#
#   1. before the uninstaller starts, the setup program checks that no program of the package runs, and
#      it remembers the folder;
#   2. the message "Uninstall failed" has an answer for a silent run. Without it, a silent run does not end.
include_guard(GLOBAL)

function(_icl_replace_once variable old new)
    string(FIND "${${variable}}" "${old}" first)
    string(FIND "${${variable}}" "${old}" last REVERSE)
    if(first EQUAL -1 OR NOT first EQUAL last)
        message(FATAL_ERROR
            "The NSIS template of CMake ${CMAKE_VERSION} does not hold this text exactly once:\n${old}\n"
            "IclPackageWindows.cmake must be updated for this CMake.")
    endif()
    string(REPLACE "${old}" "${new}" changed "${${variable}}")
    set(${variable} "${changed}" PARENT_SCOPE)
endfunction()

# A macro: it reads and sets variables of icl_package.
macro(_icl_package_windows)
    set(CPACK_GENERATOR NSIS)
    # No version in the folder or in the registry key, so that an upgrade finds the earlier version.
    set(CPACK_PACKAGE_INSTALL_REGISTRY_KEY "IainChesworthLabs.${ARG_NAME}")
    set(CPACK_NSIS_PACKAGE_NAME "${ARG_DISPLAY_NAME}")
    set(CPACK_NSIS_DISPLAY_NAME "${ARG_DISPLAY_NAME}")
    set(CPACK_NSIS_INSTALL_ROOT "$PROGRAMFILES64")
    set(CPACK_NSIS_ENABLE_UNINSTALL_BEFORE_INSTALL ON)
    set(CPACK_NSIS_MODIFY_PATH OFF)
    set(CPACK_NSIS_COMPRESSOR "/SOLID lzma")
    set(CPACK_NSIS_URL_INFO_ABOUT "${PROJECT_HOMEPAGE_URL}")
    set(CPACK_NSIS_HELP_LINK "${PROJECT_HOMEPAGE_URL}")
    set(CPACK_NSIS_CONTACT "Iain Chesworth Labs")
    list(GET window_names 0 first_program)
    set(CPACK_NSIS_INSTALLED_ICON_NAME "bin\\${first_program}.exe")
    if(ARG_ICON)
        file(TO_NATIVE_PATH "${ARG_ICON}" CPACK_NSIS_MUI_ICON)
        set(CPACK_NSIS_MUI_UNIICON "${CPACK_NSIS_MUI_ICON}")
    endif()

    file(READ "${CMAKE_ROOT}/Modules/Internal/CPack/NSIS.template.in" template)
    _icl_replace_once(template
        "  ExecWait '\"$0\" /S _?=$3' ;Do not copy the uninstaller to a temp file"
        "  Push $3\n  Call IclRequireClosed\n  StrCpy $IclUpgradeFolder $3\n  ExecWait '\"$0\" /S _?=$3' ;Do not copy the uninstaller to a temp file")
    _icl_replace_once(template
        "  MessageBox MB_OK|MB_ICONSTOP \"Uninstall failed.\""
        "  MessageBox MB_OK|MB_ICONSTOP \"Uninstall failed.\" /SD IDOK\n  SetErrorLevel 2")
    file(WRITE "${CMAKE_BINARY_DIR}/nsis-template/NSIS.template.in" "${template}")
    set(CPACK_MODULE_PATH "${CMAKE_BINARY_DIR}/nsis-template")

    set(check_programs "")
    foreach(program IN LISTS window_names command_names ARG_OTHER_PROGRAMS)
        string(REPLACE "/" "\\" program "${program}")
        string(APPEND check_programs "  !insertmacro IclCheckProgram \"bin\\${program}.exe\"\n")
    endforeach()
    set(script "${CMAKE_BINARY_DIR}/nsis-template/icl-package.nsh")
    file(CONFIGURE OUTPUT "${script}" @ONLY CONTENT [==[; Written by IclPackageWindows.cmake
!include "LogicLib.nsh"
!include "FileFunc.nsh"

Var IclUpgradeFolder  ; the folder of the version that this setup program uninstalled, or empty

; ---- a program that runs ----
; Windows cannot replace a program that runs. The setup program does not close it, because it can be in the
; middle of a flight or a test.

; Puts the name in $R8 when that program runs from the folder $R9: a program that runs cannot be opened for
; writing. Nothing is written.
!macro IclCheckProgram name
  ${If} ${FileExists} "$R9\${name}"
    ClearErrors
    FileOpen $R7 "$R9\${name}" a
    ${If} ${Errors}
      StrCpy $R8 "${name}"
    ${Else}
      FileClose $R7
    ${EndIf}
  ${EndIf}
!macroend

; The folder to check is on the stack.
!macro IclDefineRequireClosed un
Function ${un}IclRequireClosed
  Exch $R9
  Push $R8
  Push $R7
again:
  StrCpy $R8 ""
@check_programs@
  ${If} $R8 != ""
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$R9\$R8 is in use, so setup cannot change its files.$\r$\n$\r$\nClose the program, then select Retry." /SD IDCANCEL IDRETRY again
    SetErrorLevel 5
    Abort "$R9\$R8 is in use. Nothing was changed."
  ${EndIf}
  ClearErrors
  Pop $R7
  Pop $R8
  Pop $R9
FunctionEnd
!macroend
!insertmacro IclDefineRequireClosed ""
!insertmacro IclDefineRequireClosed "un."

; ---- the C++ runtime ----
; Exit code 0: installed or already there. 3010: installed, Windows wants a restart. 1638: a newer one is
; there. The uninstaller leaves the runtime, because other programs use it.
Function IclInstallRuntime
  Push $0
  ${If} ${FileExists} "$INSTDIR\bin\vc_redist.x64.exe"
    DetailPrint "Installing the Microsoft Visual C++ runtime."
    ExecWait '"$INSTDIR\bin\vc_redist.x64.exe" /install /quiet /norestart' $0
    DetailPrint "Microsoft Visual C++ runtime: exit code $0."
    ${If} $0 == 3010
      SetRebootFlag true
    ${ElseIf} $0 != 0
    ${AndIf} $0 != 1638
      MessageBox MB_OK|MB_ICONEXCLAMATION "@ARG_DISPLAY_NAME@ is installed, but the Microsoft Visual C++ runtime is not (code $0). The programs possibly do not start.$\r$\n$\r$\nTo try again, run $INSTDIR\bin\vc_redist.x64.exe" /SD IDOK
    ${EndIf}
  ${EndIf}
  ClearErrors
  Pop $0
FunctionEnd

; ---- the end of an upgrade ----
; An uninstaller that an upgrade started cannot delete itself. It stays only when the new version is in a
; different folder, or when the upgrade stops.
Function IclRemoveOldUninstaller
  ${If} $IclUpgradeFolder != ""
    Delete "$IclUpgradeFolder\Uninstall.exe"
    RMDir "$IclUpgradeFolder"
    StrCpy $IclUpgradeFolder ""
  ${EndIf}
FunctionEnd

Function IclInstallDone
  ${If} $IclUpgradeFolder != $INSTDIR
    Call IclRemoveOldUninstaller
  ${EndIf}
  StrCpy $IclUpgradeFolder ""
  ; Windows keeps the icon of a program in a cache.
  ${RefreshShellIcons}
FunctionEnd

Function IclOnUserAbort
  Call IclRemoveOldUninstaller
FunctionEnd

Function .onInstFailed
  Call IclRemoveOldUninstaller
FunctionEnd
]==])
    file(TO_NATIVE_PATH "${script}" script)
    set(CPACK_NSIS_DEFINES "!define MUI_CUSTOMFUNCTION_ABORT IclOnUserAbort\n!include '${script}'")
    set(CPACK_NSIS_EXTRA_PREINSTALL_COMMANDS "  Push $INSTDIR\n  Call IclRequireClosed")
    set(CPACK_NSIS_EXTRA_INSTALL_COMMANDS "  Call IclInstallRuntime\n  Call IclInstallDone")
    set(CPACK_NSIS_EXTRA_UNINSTALL_COMMANDS "  Push $INSTDIR\n  Call un.IclRequireClosed")
endmacro()

# Runs in cpack (IclPackageOptions.cmake). The variables are described in IclPackage.cmake.
macro(_icl_package_signed_parts)
    if(ICL_UNINSTALLER_OUT AND ICL_UNINSTALLER_SIGNED)
        message(FATAL_ERROR "Give ICL_UNINSTALLER_OUT or ICL_UNINSTALLER_SIGNED, not both.")
    endif()
    if(CMAKE_HOST_WIN32)
        set(_icl_copy "copy /b /y")
    else()
        set(_icl_copy "cp")
    endif()
    # In front of the script: NSIS selects the DLL where a call to it is compiled.
    if(ICL_NSIS_PLUGINS)
        foreach(_icl_kind x86-unicode x86-ansi)
            if(NOT EXISTS "${ICL_NSIS_PLUGINS}/${_icl_kind}/System.dll")
                message(FATAL_ERROR "ICL_NSIS_PLUGINS has no ${_icl_kind}/System.dll: ${ICL_NSIS_PLUGINS}")
            endif()
            file(TO_NATIVE_PATH "${ICL_NSIS_PLUGINS}/${_icl_kind}" _icl_path)
            string(PREPEND CPACK_NSIS_DEFINES "!addplugindir /${_icl_kind} '${_icl_path}'\n")
        endforeach()
    endif()
    # "= 0" stops the build when the copy fails.
    if(ICL_UNINSTALLER_OUT)
        file(TO_NATIVE_PATH "${ICL_UNINSTALLER_OUT}" _icl_path)
        string(APPEND CPACK_NSIS_DEFINES "\n!uninstfinalize '${_icl_copy} \"%1\" \"${_icl_path}\"' = 0")
    elseif(ICL_UNINSTALLER_SIGNED)
        if(NOT EXISTS "${ICL_UNINSTALLER_SIGNED}")
            message(FATAL_ERROR "ICL_UNINSTALLER_SIGNED is not there: ${ICL_UNINSTALLER_SIGNED}")
        endif()
        file(TO_NATIVE_PATH "${ICL_UNINSTALLER_SIGNED}" _icl_path)
        string(APPEND CPACK_NSIS_DEFINES "\n!uninstfinalize '${_icl_copy} \"${_icl_path}\" \"%1\"' = 0")
    endif()
endmacro()
