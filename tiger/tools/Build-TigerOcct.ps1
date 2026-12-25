#Requires -Version 7.2
<#
.SYNOPSIS
    Configures, builds and installs TigerOCCT with upstream OCCT's own CMake, for one build profile.

.DESCRIPTION
    Profiles (tiger/docs/build.md, "Build profiles"):

    - package: the toolkits a TigerOCCT package ships - the closure of TKFillet TKPrim TKOffset
      TKMesh TKV3d TKOpenGl that Tiger3dForge links - as shared Release libraries;
    - verification: the whole OCCT source with the Draw harness and the GTest suite, for upstream's
      regression coverage. It compiles every toolkit with the same options as the package profile.

    Both use C++20, Release with exceptions enabled, no optional third-party product, and the Unix
    install layout. Windows builds with Visual Studio 2026 (v145, x64) under the shared CPU limit;
    Linux with Ninja and the system compiler, without Xlib for the package (TKOpenGl over EGL) and
    with Xlib for verification (the Draw harness's windows), and with run paths `$ORIGIN`.

    The build tree is <work>/build/<profile>-<platform> and is reused, so a second run is an
    incremental build; -Clean starts from an empty tree. The installation is
    <work>/install/<profile>-<platform>, replaced on every run. tigerocct-build.json in the build
    tree records the source revision, configuration, toolchain, dependencies and step results.
#>
[CmdletBinding()]
param(
    [ValidateSet('package', 'verification')] [string] $BuildProfile = 'package',
    [string] $WorkRoot,
    [ValidateRange(1, 64)] [int] $Jobs = 0,
    [ValidateRange(10, 1440)] [int] $TimeoutMinutes = 360,
    [switch] $Clean,
    # The release action's build of the release version (Get-TigerOcctBuildVersion -Release).
    [switch] $Release
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
$work = Get-TigerOcctWorkRoot $WorkRoot
$platform = Get-TigerOcctPlatform
$name = "$BuildProfile-$platform"
$build = Join-Path $work "build/$name"
$install = Join-Path $work "install/$name"
$logs = Join-Path $build 'tigerocct-logs'
if ($Jobs -eq 0) { $Jobs = if ($IsWindows) { 4 } else { [Environment]::ProcessorCount } }
$version = Get-TigerOcctVersion
$state = Get-TigerOcctSourceState
$buildVersion = Get-TigerOcctBuildVersion -Release:$Release

# The toolkits a package ships: Tiger3dForge's closure (tiger/docs/distribution.md, "Package contents").
$packageToolkits = 'TKFillet TKPrim TKOffset TKMesh TKV3d TKOpenGl'
$modules = 'FoundationClasses', 'ModelingData', 'ModelingAlgorithms', 'Visualization', 'ApplicationFramework', 'DataExchange', 'Draw'
$options = [ordered]@{
    BUILD_LIBRARY_TYPE = 'Shared'
    BUILD_CPP_STANDARD = 'C++20'
    BUILD_RELEASE_DISABLE_EXCEPTIONS = 'OFF'
    BUILD_USE_PCH = 'OFF'
    BUILD_USE_VCPKG = 'OFF'
    BUILD_DOC_Overview = 'OFF'
    USE_FREETYPE = 'OFF'; USE_TBB = 'OFF'; USE_FREEIMAGE = 'OFF'; USE_FFMPEG = 'OFF'; USE_RAPIDJSON = 'OFF'
    USE_DRACO = 'OFF'; USE_EIGEN = 'OFF'; USE_TK = 'OFF'; USE_OPENVR = 'OFF'; USE_VTK = 'OFF'
    INSTALL_DIR_LAYOUT = 'Unix'
    INSTALL_DIR = $install.Replace('\', '/')
    CMAKE_EXPORT_NO_PACKAGE_REGISTRY = 'ON'
}
$dependencyIds = @()
if ($BuildProfile -eq 'package') {
    foreach ($module in $modules) { $options["BUILD_MODULE_$module"] = 'OFF' }
    $options.BUILD_ADDITIONAL_TOOLKITS = $packageToolkits
    $options.BUILD_GTEST = 'OFF'
} else {
    foreach ($module in $modules) { $options["BUILD_MODULE_$module"] = 'ON' }
    $options.BUILD_ADDITIONAL_TOOLKITS = ''
    $options.BUILD_GTEST = 'ON'
    $options.INSTALL_GTEST = 'ON'   # the GTest runner is installed beside DRAWEXE, both run from the installation
    $dependencyIds += 'googletest'
    if ($IsWindows) { $dependencyIds += 'occt-3rdparty-vc14-64' }
}
if ($IsLinux) {
    $options.CMAKE_BUILD_TYPE = 'Release'
    $options.USE_XLIB = if ($BuildProfile -eq 'package') { 'OFF' } else { 'ON' }
    $options.CMAKE_INSTALL_RPATH = '$ORIGIN'
}

$dependencies = @()
if ($dependencyIds) {
    $paths = & (Join-Path $PSScriptRoot 'Initialize-TigerOcctDependencies.ps1') -Id $dependencyIds -WorkRoot $work -PassThru
    $manifest = Get-Content -LiteralPath (Join-Path $root 'tiger/dependencies.json') -Raw | ConvertFrom-Json
    foreach ($id in $dependencyIds) {
        $dep = $manifest.dependencies | Where-Object id -eq $id
        $dependencies += [ordered]@{ id = $dep.id; version = $dep.version; sha256 = $dep.sha256; license = $dep.license; purpose = $dep.purpose }
    }
    if ($paths.Contains('googletest')) {
        $options.FETCHCONTENT_SOURCE_DIR_GOOGLETEST = $paths['googletest'].Replace('\', '/')
        $options.FETCHCONTENT_FULLY_DISCONNECTED = 'ON'
        # The pinned source, never the package an earlier installation of this profile exported without headers.
        $options.CMAKE_DISABLE_FIND_PACKAGE_GTest = 'ON'
    }
    if ($paths.Contains('occt-3rdparty-vc14-64')) {
        $options['3RDPARTY_DIR'] = (Split-Path $paths['occt-3rdparty-vc14-64'] -Parent).Replace('\', '/')
        $options['3RDPARTY_TCL_DIR'] = $paths['occt-3rdparty-vc14-64'].Replace('\', '/')
    }
}

if ($Clean -and (Test-Path -LiteralPath $build)) { Remove-Item -LiteralPath $build -Recurse -Force }
$null = New-Item -ItemType Directory -Force -Path $build, $logs
$timeout = $TimeoutMinutes * 60
$steps = [ordered]@{}
function Invoke-Step([string] $Step, [string[]] $Arguments) {
    $log = Join-Path $logs "$Step.log"
    Write-Host "== $Step ($name)"
    $start = Get-Date
    $code = Invoke-TigerOcctCommand -FilePath cmake -ArgumentList $Arguments -LogPath $log -TimeoutSeconds $timeout -WorkingDirectory $root
    $limits = [IO.Path]::ChangeExtension($log, '.limits.json')
    $record = [ordered]@{ exitCode = $code; elapsedSeconds = [math]::Round(((Get-Date) - $start).TotalSeconds, 1); log = $log }
    if (Test-Path -LiteralPath $limits) {
        $l = Get-Content -LiteralPath $limits -Raw | ConvertFrom-Json
        $record.cpuSeconds = $l.cpuSeconds; $record.averageMachineShare = $l.averageMachineShare; $record.peakMachineShare = $l.peakMachineShare; $record.peakJobMemoryBytes = $l.peakJobMemoryBytes
    }
    $script:steps[$Step] = $record
    if ($code -ne 0) {
        Get-Content -LiteralPath $log -Tail 40 | Write-Host
        throw "$Step failed with exit code $code (log: $log)."
    }
}

$configure = @('-S', $root, '-B', $build)
if ($IsWindows) {
    $configure += @('-G', 'Visual Studio 18 2026', '-A', 'x64', '-T', 'v145')
} else {
    $configure += @('-G', 'Ninja')
}
foreach ($key in $options.Keys) { $configure += "-D$key=$($options[$key])" }
$failed = $null
try {
    Invoke-Step 'configure' $configure
    $native = if ($IsWindows) { @('--', '/nodeReuse:false', '/v:minimal') } else { @() }
    Invoke-Step 'build' (@('--build', $build, '--config', 'Release', '--parallel', "$Jobs") + $native)
    if (Test-Path -LiteralPath $install) { Remove-Item -LiteralPath $install -Recurse -Force }
    Invoke-Step 'install' @('--install', $build, '--config', 'Release')
    # OCCT's install rules install OpenCascadeGTest but not the shared Google Test libraries it loads
    # on Windows; without them the installed runner cannot start (STATUS_DLL_NOT_FOUND).
    $gtestExe = Join-Path $install 'bin/OpenCascadeGTest.exe'
    if ($IsWindows -and (Test-Path -LiteralPath $gtestExe)) {
        $gtestLibraries = @(Get-ChildItem -LiteralPath $build -Recurse -File -Include 'gtest.dll', 'gtest_main.dll' | Where-Object { $_.DirectoryName -like '*[\/]bin' } | Sort-Object Name -Unique)
        if ($gtestLibraries.Count -ne 2) { throw "Expected gtest.dll and gtest_main.dll in $build, found $($gtestLibraries.Count)." }
        Copy-Item -LiteralPath $gtestLibraries.FullName -Destination (Split-Path $gtestExe -Parent)
    }
} catch {
    $failed = $_.Exception.Message
}

# The record of what was built, from what, with what.
$cache = @{}
$cacheFile = Join-Path $build 'CMakeCache.txt'
if (Test-Path -LiteralPath $cacheFile) {
    foreach ($line in Get-Content -LiteralPath $cacheFile) { if ($line -match '^([A-Za-z0-9_]+):[A-Z]+=(.*)$') { $cache[$Matches[1]] = $Matches[2] } }
}
$compiler = [ordered]@{}
$compilerFile = Get-ChildItem -Path (Join-Path $build 'CMakeFiles') -Filter CMakeCXXCompiler.cmake -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if ($compilerFile) {
    foreach ($line in Get-Content -LiteralPath $compilerFile.FullName) {
        if ($line -match '^set\(CMAKE_CXX_COMPILER(_ID|_VERSION)? "(.*)"\)$') { $compiler["CMAKE_CXX_COMPILER$($Matches[1])"] = $Matches[2] }
    }
}
# The Visual Studio generator records the Windows SDK it selected in each project, not in the cache.
$windowsSdk = $null
if ($IsWindows) {
    $project = Get-ChildItem -LiteralPath $build -Filter 'TKernel.vcxproj' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($project) { $windowsSdk = (Select-String -LiteralPath $project.FullName -Pattern '<WindowsTargetPlatformVersion>([^<]+)<' | Select-Object -First 1).Matches[0].Groups[1].Value }
}
$buildLog = Join-Path $logs 'build.log'
$warnings = if (Test-Path -LiteralPath $buildLog) { @(Select-String -LiteralPath $buildLog -Pattern 'warning [A-Z]+\d+:|: warning:' | ForEach-Object { $_.Line.Trim() } | Sort-Object -Unique).Count } else { $null }
$record = [ordered]@{
    schemaVersion = 1
    product = 'TigerOCCT'
    version = $buildVersion
    upstream = [ordered]@{ version = $version.Upstream; tag = $version.UpstreamTag; commit = $version.UpstreamCommit }
    source = [ordered]@{ commit = $state.Commit; branch = $state.Branch; dirty = $state.Dirty; tree = $state.Tree }
    profile = $BuildProfile
    platform = $platform
    builtAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    host = [ordered]@{
        os = [Runtime.InteropServices.RuntimeInformation]::OSDescription
        processor = if ($IsWindows) { (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim() } else { ((Get-Content /proc/cpuinfo | Where-Object { $_ -like 'model name*' } | Select-Object -First 1) -replace '^.*:\s*', '') }
        logicalProcessors = [Environment]::ProcessorCount
    }
    toolchain = [ordered]@{
        cmake = ((& cmake --version | Select-Object -First 1) -replace '^cmake version ', '')
        generator = $cache['CMAKE_GENERATOR']
        toolset = $cache['CMAKE_GENERATOR_TOOLSET']
        windowsSdk = $windowsSdk
        compilerId = $compiler['CMAKE_CXX_COMPILER_ID']
        compilerVersion = $compiler['CMAKE_CXX_COMPILER_VERSION']
        compiler = $compiler['CMAKE_CXX_COMPILER']
        cxxFlagsRelease = $cache['CMAKE_CXX_FLAGS_RELEASE']
    }
    options = $options
    parallelJobs = $Jobs
    dependencies = $dependencies
    compilerWarnings = $warnings
    steps = $steps
    install = $install
    result = if ($failed) { 'FAIL' } else { 'PASS' }
    failure = $failed
}
Write-TigerOcctJson $record (Join-Path $build 'tigerocct-build.json')
if (-not $failed) { Copy-Item -LiteralPath (Join-Path $build 'tigerocct-build.json') -Destination (Join-Path $install 'tigerocct-build.json') }
if ($failed) { Write-Host "FAIL  $failed"; exit 1 }
Write-Host ("PASS  {0} {1}: build {2:n0} s, install at {3}; {4} distinct compiler warnings" -f $name, $buildVersion, $steps['build'].elapsedSeconds, $install, $warnings)
exit 0
