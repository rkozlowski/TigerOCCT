#Requires -Version 7.2
<#
    .SYNOPSIS
    The runner has what this platform's package build needs: checked in
    seconds, before the build's hour, so a changed hosted image fails here with
    a name rather than deep in a build log.

    .DESCRIPTION
    Windows: Visual Studio 2026 with the v145 C++ toolset (MSVC 14.5x) and a
    Windows SDK, a CMake that knows the 'Visual Studio 18 2026' generator, and
    Windows' own tar. Linux: GCC 13 or newer, CMake, Ninja, the EGL and OpenGL
    headers TKOpenGl compiles against, and tar. Both: PowerShell 7.2 or newer.
    It records what it found in the job summary. A maintainer can run it on a
    development machine too.

    Exit codes: 0 PASS, 1 FAIL.
#>
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force

$checks = [Collections.Generic.List[object]]::new()
function Add-Check([string] $Id, [bool] $Ok, [string] $Observed, [string] $Remediation = '') {
    $checks.Add((New-TigerOcctReleaseCheck -Id $Id -Status $(if ($Ok) { 'PASS' } else { 'FAIL' }) -Observed $Observed -Remediation $Remediation))
}
function Get-FirstLine([string] $Command, [string[]] $Arguments) {
    # The whole output first: stopping the pipeline early would lose the exit code.
    try { $text = @(& $Command @Arguments 2>&1); if ($LASTEXITCODE -eq 0 -and $text.Count) { "$($text[0])".Trim() } else { $null } } catch { $null }
}

Add-Check 'pwsh' ($PSVersionTable.PSVersion -ge [version]'7.2') "PowerShell $($PSVersionTable.PSVersion)"
$cmake = Get-FirstLine 'cmake' @('--version')
Add-Check 'cmake' ([bool]$cmake) $(if ($cmake) { $cmake } else { 'cmake is not on PATH.' })

if ($IsWindows) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs = if (Test-Path -LiteralPath $vswhere) { & $vswhere -version '[18.0,19.0)' -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -latest -format json | ConvertFrom-Json } else { @() }
    $vs = @($vs)
    Add-Check 'visual-studio' ($vs.Count -eq 1) $(if ($vs.Count) { "$($vs[0].displayName) $($vs[0].installationVersion) at $($vs[0].installationPath)" } else { 'No Visual Studio 2026 (18.x) with the x64 C++ tools.' }) 'The build uses the Visual Studio 18 2026 generator with the v145 toolset (Build-TigerOcct.ps1).'
    if ($vs.Count -eq 1) {
        $msvc = @(Get-ChildItem -LiteralPath (Join-Path $vs[0].installationPath 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object)
        $v145 = @($msvc | Where-Object { $_ -match '^14\.5\d\.' })
        Add-Check 'toolset/v145' ($v145.Count -gt 0) "MSVC $($msvc -join ', ')" 'v145 is MSVC 14.50 and later.'
    }
    $generators = (& cmake --help 2>$null) -join "`n"
    Add-Check 'cmake/generator' ($generators -match 'Visual Studio 18 2026') "CMake $(if ($generators -match 'Visual Studio 18 2026') { 'knows' } else { 'does not know' }) 'Visual Studio 18 2026'."
    $sdk = @(Get-ChildItem -LiteralPath (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Include') -Directory -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object)
    Add-Check 'windows-sdk' ($sdk.Count -gt 0) "Windows SDK $($sdk -join ', ')"
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    Add-Check 'tar' (Test-Path -LiteralPath $tar) $tar
} else {
    $gcc = Get-FirstLine 'g++' @('-dumpfullversion')
    Add-Check 'g++' ($gcc -and [version]$gcc -ge [version]'13.0') "g++ $gcc"
    $ninja = Get-FirstLine 'ninja' @('--version')
    Add-Check 'ninja' ([bool]$ninja) "ninja $ninja"
    foreach ($header in '/usr/include/EGL/egl.h', '/usr/include/GL/gl.h') {
        Add-Check "header/$(Split-Path $header -Leaf)" (Test-Path -LiteralPath $header) $header 'Install libegl-dev and libgl-dev.'
    }
    $tar = Get-FirstLine 'tar' @('--version')
    Add-Check 'tar' ([bool]$tar) "$tar"
}
exit (Write-TigerOcctReleaseReport -Title "Release runner for $(if ($IsWindows) { 'windows-x64' } else { 'linux-x64' })" -Checks $checks.ToArray())
