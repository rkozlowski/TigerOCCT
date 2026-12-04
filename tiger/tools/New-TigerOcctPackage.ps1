#Requires -Version 7.2
<#
.SYNOPSIS
    Packages the package-profile installation as a TigerOCCT binary package with its corresponding
    source, licence and notice files, a package record and SHA-256 checksums.

.DESCRIPTION
    tiger/docs/distribution.md owns the package contents and the obligations they meet. Output, in
    <work>/packages/<version>/:

    - TigerOCCT-<version>-<platform>.zip (Windows) or .tar.gz (Linux): headers, import and shared
      libraries, runtime resources, the CMake package configuration, OCCT's licence and exception,
      TigerOCCT's modification and source notice, third-party notices and the package record;
    - TigerOCCT-<version>-source.tar.gz: the complete corresponding source of the commit the package
      was built from (git archive), so the binaries can always be rebuilt, modified and relinked;
    - tigerocct-package-<platform>.json: the package record (version, upstream, source, build
      configuration, toolchain, dependencies, every file with its SHA-256);
    - SHA256SUMS.txt: one line per archive, in sha256sum format.

    Only the release action (-Release) packages the release version. Every other package is a
    development build: its version carries "+g<commit>" (and ".dirty" for a modified working tree),
    its record says "release": false, and its notice says it is not a release. A dirty package's
    version also names its working tree ("+g<commit>.dirty.t<tree>"), and its source archive is that
    working tree (Export-TigerOcctSource.ps1), marked dirty; such a package is for local testing only
    and is never distributed, so it replaces the earlier working-tree packages in <work>/packages.
#>
[CmdletBinding()]
param(
    [string] $WorkRoot,
    [string] $InstallDir,
    # The corresponding source archive, when this tree is not a Git checkout (a Lab guest): the host
    # makes it with Export-TigerOcctSource.ps1 from the same commit.
    [string] $SourceArchivePath,
    [switch] $Release
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
$work = Get-TigerOcctWorkRoot $WorkRoot
$platform = Get-TigerOcctPlatform
if (-not $InstallDir) { $InstallDir = Join-Path $work "install/package-$platform" }
$buildRecordPath = Join-Path $InstallDir 'tigerocct-build.json'
if (-not (Test-Path -LiteralPath $buildRecordPath)) { throw "$buildRecordPath is missing: build the package profile first (Build-TigerOcct.ps1 -BuildProfile package)." }
$build = Get-Content -LiteralPath $buildRecordPath -Raw | ConvertFrom-Json
if ($build.profile -ne 'package' -or $build.result -ne 'PASS') { throw "$InstallDir is not a successful package-profile installation." }
$version = Get-TigerOcctBuildVersion -Release:$Release
$upstream = Get-TigerOcctVersion
$state = Get-TigerOcctSourceState
if ($build.source.commit -ne $state.Commit -or [bool]$build.source.dirty -ne [bool]$state.Dirty -or $build.version -ne $version) {
    throw "The installation was built from $($build.version) ($($build.source.commit)), but the tree is now $version ($($state.Commit)): rebuild the package profile."
}

$baseName = "TigerOCCT-$version-$platform"
$out = Join-Path $work "packages/$version"
$stage = Join-Path $out $baseName
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
$null = New-Item -ItemType Directory -Force -Path $stage

# The installation as upstream's CMake installs it: include, lib (with cmake), bin, share.
if ($IsWindows) {
    Copy-Item -Path (Join-Path $InstallDir '*') -Destination $stage -Recurse -Force
} else {
    # cp -a keeps the shared libraries' symbolic links (libTKx.so -> .so.8.0 -> .so.8.0.2); Copy-Item
    # would copy each link's target, tripling the libraries.
    & cp -a -- "$InstallDir/." $stage
    if ($LASTEXITCODE -ne 0) { throw 'cp failed.' }
}
Remove-Item -LiteralPath (Join-Path $stage 'tigerocct-build.json') -Force

# Licence, modification and source notices, at the package root where a recipient finds them.
Copy-Item -LiteralPath (Join-Path $root 'LICENSE_LGPL_21.txt'), (Join-Path $root 'OCCT_LGPL_EXCEPTION.txt') -Destination $stage
$sourceArchiveName = "TigerOCCT-$version-source.tar.gz"
$commit = $state.Commit
$title = "TigerOCCT $version"
$run = if ($Release) { Get-TigerOcctReleaseRun } else { $null }
$status = if ($Release) {
    "This is the TigerOCCT $version release, built by the release action`n($($run.Url))."
} elseif ($state.Dirty) {
    "This is a development build, not a TigerOCCT release: a local test build of a`nworking tree with uncommitted changes, never to be distributed."
} else {
    "This is a development build, not a TigerOCCT release."
}
$sourceLocation = if ($state.Dirty) {
    "The complete corresponding source of these binaries is $sourceArchiveName,`nthe working tree they were built from (TigerOCCT commit $commit with`nuncommitted changes, which the repository does not hold)."
} else {
    "The complete corresponding source of these binaries is $sourceArchiveName,`ndistributed alongside this package, and the TigerOCCT repository at`nhttps://github.com/rkozlowski/TigerOCCT, commit $commit."
}
$notice = @"
$title
$('=' * $title.Length)

$status

This package is TigerOCCT, a modified version of Open CASCADE Technology (OCCT)
$($upstream.Upstream). Open Cascade Technology is Copyright (c) OPEN CASCADE SAS, Matra
Datavision and the other contributors its source files name, and is distributed
under the GNU Lesser General Public License
version 2.1 (LICENSE_LGPL_21.txt) with the Open CASCADE exception
(OCCT_LGPL_EXCEPTION.txt). TigerOCCT is distributed under the same terms.

Modification notice
-------------------
TigerOCCT was modified from the official OCCT release $($upstream.UpstreamTag)
(commit $($upstream.UpstreamCommit)). Every modification is a commit in the
TigerOCCT repository after that upstream commit; this package was built from
TigerOCCT commit $commit$(if ($state.Dirty) { " with uncommitted local changes`n(the working tree $($state.Tree))" }).
`git log $($upstream.UpstreamCommit)..$commit` lists the modifications, each
modified OCCT source file carries a dated "Modified by TigerOCCT" notice, and
tiger/docs/changes.md in the source describes every change.

Corresponding source
--------------------
$sourceLocation
tiger/docs/build.md in it describes how to rebuild these libraries exactly.

Relinking and replacement
-------------------------
The OCCT libraries in this package are shared libraries (bin/*.dll on Windows,
lib/*.so on Linux). An application using them may be relinked with, or run
against, a modified build of the same source with the same build options,
which replaces these libraries without rebuilding the application.

Third-party material
--------------------
THIRD-PARTY-NOTICES.md lists the third-party notices of material included in
these libraries.
"@
Set-Content -LiteralPath (Join-Path $stage 'TIGEROCCT-NOTICE.txt') -Value $notice -Encoding utf8NoBOM

# Notices of third-party material compiled into the shipped toolkits (tiger/docs/licensing.md).
$utf = Join-Path $root 'src/FoundationClasses/TKernel/NCollection/NCollection_UtfIterator.lxx'
$utfLines = @(Get-Content -LiteralPath $utf)
$first = [Array]::FindIndex($utfLines, [Predicate[string]] { $args[0] -match '^// UNICODE LICENSE V3\s*$' })
$last = [Array]::FindIndex($utfLines, [Predicate[string]] { $args[0] -match '^// authorization of the copyright holder\.\s*$' })
if ($first -lt 0 -or $last -le $first) { throw "The Unicode notice in $utf has changed: review it (tiger/docs/licensing.md) before packaging." }
$unicode = ($utfLines[$first..$last] | ForEach-Object { $_ -replace '^// ?', '' }) -join "`n"
$delabellaFile = Join-Path $root 'src/ModelingAlgorithms/TKMesh/BRepMesh/delabella.pxx'
$delabellaText = Get-Content -LiteralPath $delabellaFile -Raw
$delabellaEnd = $delabellaText.IndexOf('*/')
if (-not $delabellaText.StartsWith('/*') -or $delabellaEnd -lt 0 -or $delabellaText.IndexOf('MIT License') -lt 0) { throw "The DelaBella notice in $delabellaFile has changed: review it (tiger/docs/licensing.md) before packaging." }
$delabella = $delabellaText.Substring(2, $delabellaEnd - 2).Trim()
$thirdParty = @"
# Third-party notices

TigerOCCT's libraries are Open Cascade Technology, distributed under the GNU
Lesser General Public License version 2.1 with the Open CASCADE exception
(LICENSE_LGPL_21.txt, OCCT_LGPL_EXCEPTION.txt, TIGEROCCT-NOTICE.txt). Parts of
them come from third parties under their own terms, reproduced here.

## Unicode, Inc. ConvertUTF code (TKernel: NCollection_UtfIterator)

``````text
$unicode
``````

## DelaBella - Delaunay triangulation library (TKMesh: BRepMesh)

``````text
$delabella
``````
"@
Set-Content -LiteralPath (Join-Path $stage 'THIRD-PARTY-NOTICES.md') -Value $thirdParty -Encoding utf8NoBOM

# Source archive of the commit.
$sourceArchive = Join-Path $out $sourceArchiveName
if ($SourceArchivePath) {
    Copy-Item -LiteralPath $SourceArchivePath -Destination $sourceArchive -Force
} else {
    & (Join-Path $PSScriptRoot 'Export-TigerOcctSource.ps1') -Destination $sourceArchive -Version $version
    if ($LASTEXITCODE -ne 0) { throw 'Exporting the corresponding source failed.' }
}

# The record, written into the package and beside it.
# A symbolic link is recorded as its target, not hashed as the file it points to.
$files = Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName | ForEach-Object {
    $relative = [IO.Path]::GetRelativePath($stage, $_.FullName).Replace('\', '/')
    if ($_.LinkType -eq 'SymbolicLink') { [ordered]@{ path = $relative; link = $_.LinkTarget } }
    else { [ordered]@{ path = $relative; bytes = $_.Length; sha256 = Get-TigerOcctSha256 $_.FullName } }
}
$record = [ordered]@{
    schemaVersion = 1
    product = 'TigerOCCT'
    version = $version
    release = [bool]$Release
    releaseRun = if ($run) { $run.Url } else { $null }
    platform = $platform
    upstream = [ordered]@{ project = 'Open CASCADE Technology'; version = $upstream.Upstream; tag = $upstream.UpstreamTag; commit = $upstream.UpstreamCommit }
    source = [ordered]@{ repository = 'https://github.com/rkozlowski/TigerOCCT'; commit = $commit; dirty = $state.Dirty; tree = $state.Tree; archive = $sourceArchiveName; archiveSha256 = Get-TigerOcctSha256 $sourceArchive }
    license = 'LGPL-2.1-only WITH OCCT-exception-1.0'
    packagedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    build = [ordered]@{ builtAtUtc = $build.builtAtUtc; options = $build.options; toolchain = $build.toolchain; host = $build.host; dependencies = $build.dependencies; compilerWarnings = $build.compilerWarnings }
    toolkits = @(Get-ChildItem -Path (Join-Path $stage $(if ($IsWindows) { 'bin' } else { 'lib' })) -Filter $(if ($IsWindows) { 'TK*.dll' } else { 'libTK*.so' }) | ForEach-Object { $_.BaseName -replace '^lib', '' } | Sort-Object)
    files = @($files)
}
Write-TigerOcctJson $record (Join-Path $stage 'tigerocct-package.json')
Write-TigerOcctJson $record (Join-Path $out "tigerocct-package-$platform.json")

if ($IsWindows) {
    $archive = Join-Path $out "$baseName.zip"
    if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive }
    Compress-Archive -Path $stage -DestinationPath $archive -CompressionLevel Optimal
} else {
    $archive = Join-Path $out "$baseName.tar.gz"
    & tar -C $out -czf $archive $baseName
    if ($LASTEXITCODE -ne 0) { throw 'tar failed.' }
}

# SHA256SUMS.txt covers every archive in the version folder (both platforms once both are packaged).
$sums = Get-ChildItem -LiteralPath $out -File | Where-Object { $_.Name -match '\.(zip|tar\.gz)$' } | Sort-Object Name | ForEach-Object { "$(Get-TigerOcctSha256 $_.FullName)  $($_.Name)" }
Set-Content -LiteralPath (Join-Path $out 'SHA256SUMS.txt') -Value $sums -Encoding ascii
# A working-tree package is a local test build: the earlier ones are superseded by it, never kept.
if ($state.Dirty) {
    Get-ChildItem -LiteralPath (Join-Path $work 'packages') -Directory | Where-Object { $_.Name -like '*.dirty*' -and $_.Name -cne $version } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }
}
Write-Host "PASS  $archive ($([math]::Round((Get-Item $archive).Length / 1MB, 1)) MB, $(@($files).Count) files, toolkits: $($record.toolkits -join ' '))"
Write-Host "      $sourceArchive"
# The exit code is this script's own, never that of the last native command it ran (Git outside a
# checkout fails before the tree's SOURCE_COMMIT is read).
exit 0
