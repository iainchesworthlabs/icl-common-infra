#!/usr/bin/env pwsh
# SPDX-License-Identifier: GPL-3.0-or-later
#requires -Version 7.0
#
# Installs, upgrades and removes the setup program silently, and checks the computer after each step. It changes
# the computer (Program Files, the Start menu), so it is for a runner or a test machine, as an administrator.
#
#   Test-Installer.ps1 -Installer <setup program> -Package <icl-package.json> [-Previous <setup program>]
#
#   install      the programs, the Start menu entries and the Installed apps entry are there, and each program
#                with a window has an icon and a description, and starts with no Qt on the path
#   in use       while a program runs from the folder, the setup program and the uninstaller stop with the
#                exit code 5 and change nothing
#   repeat       a second install gives the same result, and keeps a file that is not from the setup program
#   uninstall    nothing stays, except that file
#   upgrade      with -Previous, a setup program of an earlier version: after the upgrade, the folder has the
#                same files as after a new install

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$Package,
    [string]$Previous = '',
    [int]$Seconds = 300
)

$ErrorActionPreference = 'Stop'
$Installer = (Resolve-Path -LiteralPath $Installer).Path
if ($Previous) { $Previous = (Resolve-Path -LiteralPath $Previous).Path }
$about = Get-Content -Raw -LiteralPath $Package | ConvertFrom-Json
$folder = Join-Path $env:ProgramFiles $about.display_name
$uninstaller = Join-Path $folder 'Uninstall.exe'
# The setup program is a 32-bit program, so its registry entries are in the 32-bit view.
$key = "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\IainChesworthLabs.$($about.name)"
$startMenu = Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\$($about.display_name)"
$files = @($about.windows.program) + @($about.commands) + @($about.others) | Where-Object { $_ } |
    ForEach-Object { Join-Path $folder "bin\$($_ -replace '/', '\').exe" }

# A silent run that waits for an answer must end with a reason.
function Invoke-Bounded([string]$File, [string[]]$Arguments, [int]$Expected, [string]$What) {
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -PassThru
    if (-not $process.WaitForExit($Seconds * 1000)) {
        & taskkill.exe /T /F /PID $process.Id | Out-Null
        throw "$What did not finish in $Seconds seconds."
    }
    if ($process.ExitCode -ne $Expected) { throw "$What gave the exit code $($process.ExitCode), not $Expected." }
    Write-Host "  ok    $What (exit code $Expected)"
}

Add-Type -Namespace Icl -Name Shell -MemberDefinition @'
[DllImport("shell32.dll", CharSet = CharSet.Unicode)]
public static extern uint ExtractIconEx(string file, int index, IntPtr large, IntPtr small, uint count);
'@

# Without an icon of its own, a program gets the default icon of Windows in the Start menu and in Installed apps.
function Assert-Icon([string]$File) {
    if ([Icl.Shell]::ExtractIconEx($File, -1, [IntPtr]::Zero, [IntPtr]::Zero, 0) -eq 0) { throw "$File has no icon." }
}

function Assert-Installed([string]$When) {
    foreach ($file in $files + $uninstaller) {
        if (-not (Test-Path -LiteralPath $file)) { throw "$file is missing after the $When." }
    }
    foreach ($window in $about.windows) {
        $link = Join-Path $startMenu "$($window.title).lnk"
        if (-not (Test-Path -LiteralPath $link)) { throw "The Start menu has no '$($window.title)' after the $When." }
        $target = (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath
        if ($target -ne (Join-Path $folder "bin\$($window.program).exe")) { throw "'$($window.title)' starts $target." }
        Assert-Icon $target
        if (-not (Get-Item -LiteralPath $target).VersionInfo.FileDescription) { throw "$target has no description." }
    }
    $entry = Get-ItemProperty -LiteralPath $key
    if ($entry.DisplayName -ne $about.display_name -or $entry.DisplayVersion -ne $about.version) {
        throw "Installed apps shows '$($entry.DisplayName)' '$($entry.DisplayVersion)' after the $When."
    }
    $icon = $entry.DisplayIcon.Trim('"') -replace ',\d+$', ''
    if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) { throw "Installed apps has no icon after the $When ('$icon')." }
    Assert-Icon $icon
    Write-Host "  ok    the programs, the Start menu and Installed apps after the $When"
}

function Get-Installed {
    Get-ChildItem -LiteralPath $folder -Recurse -Force -File |
        ForEach-Object { [IO.Path]::GetRelativePath($folder, $_.FullName) } | Sort-Object
}

function Remove-Installed {
    # The uninstaller copies itself to a temporary folder and returns at once.
    Invoke-Bounded $uninstaller @('/S') 0 'uninstall'
    $deadline = (Get-Date).AddSeconds($Seconds)
    while (((Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath $startMenu)) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    Start-Sleep -Seconds 2
    if (Test-Path -LiteralPath $key) { throw 'Installed apps still has an entry.' }
    if (Test-Path -LiteralPath $startMenu) { throw 'The Start menu still has a folder.' }
    $left = @(Get-ChildItem -LiteralPath $folder -Recurse -Force)
    if ($left.Count -ne 1 -or $left[0].Name -ne 'my-file.txt') {
        throw "The uninstall left, or removed, the incorrect files: $($left.FullName | Select-Object -First 20)"
    }
    Remove-Item -LiteralPath $folder -Recurse
    Write-Host '  ok    the uninstall left only the file of the person'
}

# Starts a program without the path of the runner, which has Qt.
function Start-Clean([string]$Program) {
    $path = $env:PATH
    try {
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
        return Start-Process -FilePath $Program -WorkingDirectory $env:TEMP -PassThru
    } finally { $env:PATH = $path }
}

$held = $null
try {
    if (Test-Path -LiteralPath $folder) { throw "$folder is there already." }

    Invoke-Bounded $Installer @('/S') 0 'install'
    Assert-Installed 'install'
    $new = @(Get-Installed)
    foreach ($window in $about.windows) {
        $held = Start-Clean (Join-Path $folder "bin\$($window.program).exe")
        Start-Sleep -Seconds 8
        if ($held.HasExited) { throw "$($window.program) stopped by itself with the code $($held.ExitCode)." }
        Write-Host "  ok    $($window.program) starts"
        if ($window -ne $about.windows[-1]) { $held.Kill($true); $held.WaitForExit() }
    }

    Invoke-Bounded $Installer @('/S') 5 'install while a program runs'
    # _?= keeps the uninstaller in the folder, so that its exit code can be seen. NSIS wants no quotes.
    Invoke-Bounded $uninstaller @('/S', "_?=$folder") 5 'uninstall while a program runs'
    if ($held.HasExited) { throw 'The setup program closed a program that ran.' }
    Assert-Installed 'refusals'
    $held.Kill($true)
    $held.WaitForExit()

    $own = Join-Path $folder 'my-file.txt'
    Set-Content -LiteralPath $own -Value 'kept'
    Invoke-Bounded $Installer @('/S') 0 'second install'
    Assert-Installed 'second install'
    Remove-Installed

    if ($Previous) {
        Invoke-Bounded $Previous @('/S') 0 'install of the earlier version'
        $earlier = (Get-ItemProperty -LiteralPath $key).DisplayVersion
        if ($earlier -eq $about.version) { throw "The earlier setup program is also version $earlier." }
        Set-Content -LiteralPath $own -Value 'kept'
        Invoke-Bounded $Installer @('/S') 0 "upgrade from $earlier to $($about.version)"
        Assert-Installed 'upgrade'
        $difference = Compare-Object ($new + 'my-file.txt' | Sort-Object) @(Get-Installed)
        if ($difference) { throw "The upgrade and a new install have different files: $($difference | Select-Object -First 20 | Out-String)" }
        Write-Host '  ok    the upgrade has the same files as a new install, and kept the file of the person'
        Remove-Installed
    }
} catch {
    Write-Host "  FAIL  $($_.Exception.Message)" -ForegroundColor Red
    if ($held -and -not $held.HasExited) { $held.Kill($true) }
    exit 1
}
