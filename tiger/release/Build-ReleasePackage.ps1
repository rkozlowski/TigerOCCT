#Requires -Version 7.2
<#
    .SYNOPSIS
    Builds, packages and verifies this platform's TigerOCCT library package
    from the release's source archive, and hands the package and its record
    to the next job.

    .DESCRIPTION
    The release action's build job for one platform. It runs from the source
    archive the release action exported from the release commit
    (Export-TigerOcctSource.ps1), extracted, so the binaries are built from
    exactly the bytes of the release set's SourcePackage and from nothing
    else: no Git checkout is involved. In order:

    - the extracted tree is that archive's, of the release commit and clean
      (its SOURCE_COMMIT), and this script is the tree's own;
    - Build-TigerOcct.ps1 -BuildProfile package -Clean (-Release);
    - New-TigerOcctPackage.ps1 (-Release) with the archive as its corresponding
      source, so the package record names the archive's SHA-256;
    - Test-TigerOcctPackage.ps1: the archive against its checksum, every
      recorded file, the licence and notice files, and a consumer built and run
      against the extracted package;
    - the package and its record (PackageMetadata) are copied to
      -OutputDirectory, with the build and test logs under logs/.

    -Rehearsal runs the same steps outside the release action for a local
    release candidate: the version is then the development version the archive
    carries (<version>+g<commit>), never the release version.

    .EXAMPLE
    pwsh -File $src/tiger/release/Build-ReleasePackage.ps1 -SourceArchive TigerOCCT-8.0.2-tiger.1-source.tar.gz -Version 8.0.2-tiger.1 -CommitSha <sha> -OutputDirectory out
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $SourceArchive,
    [Parameter(Mandatory)] [string] $Version,
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha,
    [Parameter(Mandatory)] [string] $OutputDirectory,
    # Where the build, installation and package go; defaults to <tree>/work.
    [string] $WorkRoot,
    [switch] $Rehearsal
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../tools/TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
# Git must not find a repository around the extracted tree: its state is its SOURCE_COMMIT.
$env:GIT_CEILING_DIRECTORIES = Split-Path $root -Parent
$platform = Get-TigerOcctPlatform
$CommitSha = $CommitSha.ToLowerInvariant()
$SourceArchive = (Resolve-Path -LiteralPath $SourceArchive).Path
$work = Get-TigerOcctWorkRoot $WorkRoot

# The tree is the archive's, of the release commit, clean, and has no Git of its own.
if (Test-Path -LiteralPath (Join-Path $root '.git')) { throw "$root is a Git checkout; the release builds from the extracted source archive." }
$state = Get-TigerOcctSourceState
if ($state.Commit -cne $CommitSha -or $state.Dirty) { throw "The extracted source is $($state.Commit)$(if ($state.Dirty) { ' (dirty)' }), not the clean release commit $CommitSha." }
$first = (& (Get-TigerOcctTar) -tzf $SourceArchive | Select-Object -First 1)
if ($first -cne "TigerOCCT-$Version-source/") { throw "$SourceArchive is not the source archive of $Version (its root is '$first')." }
if ((Split-Path $root -Leaf) -cne "TigerOCCT-$Version-source") { throw "This script runs from $root, not from the extracted TigerOCCT-$Version-source." }
$expected = if ($Rehearsal) { Get-TigerOcctBuildVersion } else { Get-TigerOcctBuildVersion -Release }
if ($expected -cne $Version) { throw "This tree builds $expected, not $Version." }

$tools = Join-Path $root 'tiger/tools'
$release = @{}
if (-not $Rehearsal) { $release.Release = $true }
& (Join-Path $tools 'Build-TigerOcct.ps1') -BuildProfile package -Clean -WorkRoot $work @release
if ($LASTEXITCODE -ne 0) { throw 'The package build failed.' }
& (Join-Path $tools 'New-TigerOcctPackage.ps1') -WorkRoot $work -SourceArchivePath $SourceArchive @release
if ($LASTEXITCODE -ne 0) { throw 'Packaging failed.' }
& (Join-Path $tools 'Test-TigerOcctPackage.ps1') -WorkRoot $work -Version $Version
if ($LASTEXITCODE -ne 0) { throw 'The package failed its verification.' }

$packages = Join-Path $work "packages/$Version"
$archive = Join-Path $packages $(if ($IsWindows) { "TigerOCCT-$Version-$platform.zip" } else { "TigerOCCT-$Version-$platform.tar.gz" })
$metadata = Join-Path $packages "tigerocct-package-$platform.json"
$copied = Join-Path $packages "TigerOCCT-$Version-source.tar.gz"
if ((Get-TigerOcctSha256 $copied) -cne (Get-TigerOcctSha256 $SourceArchive)) { throw 'The package names a source archive other than the one it was built from.' }
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory, (Join-Path $OutputDirectory 'logs')
Copy-Item -LiteralPath $archive, $metadata -Destination $OutputDirectory
$buildLogs = Join-Path $work "build/package-$platform/tigerocct-logs"
if (Test-Path -LiteralPath $buildLogs) { Copy-Item -Path (Join-Path $buildLogs '*') -Destination (Join-Path $OutputDirectory 'logs') }
Copy-Item -LiteralPath (Join-Path $work "build/package-$platform/tigerocct-build.json") -Destination (Join-Path $OutputDirectory 'logs')
Write-Host "PASS  $(Split-Path $archive -Leaf) ($((Get-Item $archive).Length) bytes, sha256 $(Get-TigerOcctSha256 $archive)) and its record, from $(Split-Path $SourceArchive -Leaf) at $CommitSha"
exit 0
