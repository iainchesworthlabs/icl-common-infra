#!/usr/bin/env pwsh
# SPDX-License-Identifier: GPL-3.0-or-later
#requires -Version 7.0
#
# Checks that every program and library in the Windows installer has an Authenticode signature: ours, Qt's,
# Microsoft's, the uninstaller, and the DLLs of NSIS. It unpacks the installer with 7-Zip and does not run it.
#
#   Test-InstallerSignatures.ps1 -Installer <setup program>
#
# The test certificate has a root that a computer does not trust, so the check is that the signature is there and
# that the file is the one that was signed, not that Windows trusts it.
#
# Exit: 0 = good, 1 = not (the files are printed), 2 = bad invocation.

[CmdletBinding()]
param([Parameter(Mandatory)][string]$Installer)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Installer -PathType Leaf)) {
    [Console]::Error.WriteLine("no such installer: $Installer")
    exit 2
}
$sevenZip = (Get-Command 7z -ErrorAction SilentlyContinue)?.Source ?? (Join-Path $env:ProgramFiles '7-Zip\7z.exe')
if (-not (Test-Path -LiteralPath $sevenZip)) {
    [Console]::Error.WriteLine('7-Zip is not on this computer')
    exit 2
}

$folder = Join-Path ([IO.Path]::GetTempPath()) "icl-installer-$([Guid]::NewGuid().ToString('N'))"
try {
    & $sevenZip x -y "-o$folder" $Installer | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7-Zip could not unpack the installer ($LASTEXITCODE)." }
    # The uninstaller has DLLs of its own.
    $uninstaller = Join-Path $folder 'Uninstall.exe'
    if (Test-Path -LiteralPath $uninstaller) {
        & $sevenZip x -y "-o$(Join-Path $folder 'uninstaller')" $uninstaller | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7-Zip could not unpack the uninstaller ($LASTEXITCODE)." }
    }
    $files = @(Get-ChildItem -LiteralPath $folder -Recurse -File | Where-Object Extension -In '.exe', '.dll')
    # 7-Zip shows the uninstaller only when the installer holds a finished one.
    foreach ($name in 'Uninstall.exe', 'System.dll') {
        if ($files.Name -notcontains $name) { throw "7-Zip found no $name in the installer." }
    }
    $bad = @($files | ForEach-Object {
            $signature = Get-AuthenticodeSignature -LiteralPath $_.FullName
            if (-not $signature.SignerCertificate -or $signature.Status -eq 'HashMismatch') {
                "$([IO.Path]::GetRelativePath($folder, $_.FullName)): $($signature.Status)"
            }
        })
    if ($bad) { throw "not signed:`n    $($bad -join "`n    ")" }
    Write-Host "$(Split-Path $Installer -Leaf): the $($files.Count) programs and libraries in it are signed"
} catch {
    Write-Host "  FAIL  $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
}
