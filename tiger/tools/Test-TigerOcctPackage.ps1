#Requires -Version 7.2
<#
.SYNOPSIS
    Verifies a TigerOCCT package from a consumer's side.

.DESCRIPTION
    Checks the archive against SHA256SUMS.txt, extracts it into a fresh folder, checks that the
    licence and notice files and every recorded file are present with their recorded SHA-256, then
    configures, builds and runs tiger/tests/package-consumer against the extracted package with
    find_package(OpenCASCADE CONFIG) - a fillet, an offset and a mesh with exact expected results.
    Builds and runs under the shared CPU limit on Windows.
#>
[CmdletBinding()]
param(
    [string] $WorkRoot,
    [string] $Version,
    # The folder holding the package, SHA256SUMS.txt and the source archive: by default the one
    # New-TigerOcctPackage.ps1 writes; release validation passes the retrieved release set's.
    [string] $PackageDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
$work = Get-TigerOcctWorkRoot $WorkRoot
$platform = Get-TigerOcctPlatform
if (-not $Version) { $Version = Get-TigerOcctBuildVersion }
$out = if ($PackageDirectory) { (Resolve-Path -LiteralPath $PackageDirectory).Path } else { Join-Path $work "packages/$Version" }
$baseName = "TigerOCCT-$Version-$platform"
$archive = Join-Path $out $(if ($IsWindows) { "$baseName.zip" } else { "$baseName.tar.gz" })
if (-not (Test-Path -LiteralPath $archive)) { throw "$archive is missing: run New-TigerOcctPackage.ps1 first." }
$failures = [Collections.Generic.List[string]]::new()
function Assert-That([bool] $Condition, [string] $What) {
    if ($Condition) { Write-Host "PASS  $What" } else { Write-Host "FAIL  $What"; $failures.Add($What) }
}

$sum = Get-Content -LiteralPath (Join-Path $out 'SHA256SUMS.txt') | Where-Object { $_ -match "  $([regex]::Escape((Split-Path $archive -Leaf)))$" }
Assert-That ($sum -and $sum.Substring(0, 64) -eq (Get-TigerOcctSha256 $archive)) 'archive matches SHA256SUMS.txt'

$test = Join-Path $work "package-test/$baseName"
if (Test-Path -LiteralPath $test) { Remove-Item -LiteralPath $test -Recurse -Force }
$null = New-Item -ItemType Directory -Force -Path $test
if ($IsWindows) { Expand-Archive -LiteralPath $archive -DestinationPath $test } else { & tar -C $test -xzf $archive; if ($LASTEXITCODE) { throw 'tar failed.' } }
$package = Join-Path $test $baseName
$record = Get-Content -LiteralPath (Join-Path $package 'tigerocct-package.json') -Raw | ConvertFrom-Json
Assert-That ($record.version -eq $Version) "package record names version $Version"
foreach ($file in 'LICENSE_LGPL_21.txt', 'OCCT_LGPL_EXCEPTION.txt', 'TIGEROCCT-NOTICE.txt', 'THIRD-PARTY-NOTICES.md') {
    Assert-That (Test-Path -LiteralPath (Join-Path $package $file)) "$file present"
}
$bad = @($record.files | Where-Object {
    $path = Join-Path $package $_.path
    if ($_.PSObject.Properties['link']) {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        -not $item -or $item.LinkType -ne 'SymbolicLink' -or $item.LinkTarget -ne $_.link -or -not (Test-Path -LiteralPath $path)
    } else {
        -not (Test-Path -LiteralPath $path) -or (Get-TigerOcctSha256 $path) -ne $_.sha256
    }
})
Assert-That ($bad.Count -eq 0) "all $(@($record.files).Count) recorded files present with their SHA-256$(if ($bad) { ': ' + (($bad | Select-Object -First 5 | ForEach-Object path) -join ', ') })"
if (-not $IsWindows) {
    # Each library is stored once: its unversioned and SONAME names are links to the versioned file.
    $copies = @(Get-ChildItem -LiteralPath (Join-Path $package 'lib') -File | Where-Object { $_.Name -match '^libTK.*\.so(\.\d+\.\d+)?$' -and $_.LinkType -ne 'SymbolicLink' } | ForEach-Object Name)
    Assert-That ($copies.Count -eq 0) "shared libraries stored once, their other names as links$(if ($copies) { ': copies ' + (($copies | Select-Object -First 5) -join ', ') })"
}
Assert-That (Test-Path -LiteralPath (Join-Path $out $record.source.archive)) "corresponding source archive $($record.source.archive) present"

# The consumer, configured against the extracted package only.
$consumerBuild = Join-Path $test 'consumer-build'
$configDir = Get-ChildItem -LiteralPath $package -Recurse -Filter OpenCASCADEConfig.cmake | Select-Object -First 1
Assert-That ([bool]$configDir) 'CMake package configuration present'
$configure = @('-S', (Join-Path $root 'tiger/tests/package-consumer'), '-B', $consumerBuild, "-DOpenCASCADE_DIR=$($configDir.DirectoryName)", '-DCMAKE_FIND_PACKAGE_NO_PACKAGE_REGISTRY=ON')
if ($IsWindows) { $configure += @('-G', 'Visual Studio 18 2026', '-A', 'x64', '-T', 'v145') } else { $configure += @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release') }
$code = Invoke-TigerOcctCommand -FilePath cmake -ArgumentList $configure -LogPath (Join-Path $test 'configure.log') -TimeoutSeconds 600 -WorkingDirectory $test
Assert-That ($code -eq 0) 'consumer configures with find_package(OpenCASCADE CONFIG)'
if ($code -eq 0) {
    $code = Invoke-TigerOcctCommand -FilePath cmake -ArgumentList @('--build', $consumerBuild, '--config', 'Release') -LogPath (Join-Path $test 'build.log') -TimeoutSeconds 1200 -WorkingDirectory $test
    Assert-That ($code -eq 0) 'consumer compiles and links against the package'
}
if ($code -eq 0) {
    $exe = Get-ChildItem -LiteralPath $consumerBuild -Recurse -Filter $(if ($IsWindows) { 'tigerocct-package-consumer.exe' } else { 'tigerocct-package-consumer' }) -File | Select-Object -First 1
    $runtime = Join-Path $package $(if ($IsWindows) { 'bin' } else { 'lib' })
    $environment = if ($IsWindows) { @{ PATH = "$runtime;$env:SystemRoot\System32;$env:SystemRoot" } } else { @{ LD_LIBRARY_PATH = $runtime } }
    $runLog = Join-Path $test 'run.log'
    $code = Invoke-TigerOcctCommand -FilePath $exe.FullName -LogPath $runLog -TimeoutSeconds 600 -WorkingDirectory $test -Environment $environment
    Get-Content -LiteralPath $runLog | ForEach-Object { Write-Host "      $_" }
    Assert-That ($code -eq 0) 'consumer runs against the package libraries only'
}
if ($failures.Count) { Write-Host "FAILED: $($failures -join '; ')"; exit 1 }
Write-Host "PASS  package $baseName verified"
exit 0
