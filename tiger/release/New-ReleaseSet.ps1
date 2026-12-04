#Requires -Version 7.2
<#
    .SYNOPSIS
    Assembles the release set from the release action's jobs, proves it
    describes one release of one commit, and records it.

    .DESCRIPTION
    Takes the source archive the release action exported and the package and
    package record each platform's build job produced
    (Build-ReleasePackage.ps1), adds the release-bound licence as the exact
    bytes the release commit holds (git cat-file), and then:

    - proves every package record - beside the package and inside it - names
      this version, the release commit, a clean source, the set's
      SourcePackage by name and SHA-256, and (for a release) the release run
      (Assert-TigerOcctReleasePackages);
    - writes release-artifacts.json and SHA256SUMS.txt over exactly that set
      (Write-TigerOcctReleaseRecord) and proves the directory against them;
    - prints the record's SHA-256 and, in the workflow, hands it to the next
      job through GITHUB_OUTPUT (record_sha256).

    -Rehearsal assembles a local release candidate's set from development
    packages (release false), to prove the release tooling before the first
    real run; it is evidence, never a release.

    .EXAMPLE
    ./tiger/release/New-ReleaseSet.ps1 -Version 8.0.2-tiger.1 -CommitSha <sha> -SourceArchive src/TigerOCCT-8.0.2-tiger.1-source.tar.gz -PackageDirectory win, linux -OutputDirectory release

    From PowerShell, as the release action runs it: -PackageDirectory is a list, which pwsh -File would pass as
    the one path 'win,linux'.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Version,
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha,
    [Parameter(Mandatory)] [string] $SourceArchive,
    # The output directories of the platform builds (Build-ReleasePackage.ps1 -OutputDirectory).
    [Parameter(Mandatory)] [string[]] $PackageDirectory,
    [Parameter(Mandatory)] [string] $OutputDirectory,
    [string] $GitHubOutput = $env:GITHUB_OUTPUT,
    [switch] $Rehearsal
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force

$root = Get-TigerOcctReleaseRepositoryRoot
$CommitSha = $CommitSha.ToLowerInvariant()
if (-not $Rehearsal -and -not (Test-TigerOcctReleaseVersion $Version)) { throw "$Version is not a release version." }
if (Test-Path -LiteralPath $OutputDirectory) {
    if (@(Get-ChildItem -LiteralPath $OutputDirectory -Force).Count) { throw "$OutputDirectory is not empty." }
} else { $null = New-Item -ItemType Directory -Path $OutputDirectory }
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path

$assets = @(Get-TigerOcctReleaseAsset -Version $Version)
Copy-Item -LiteralPath $SourceArchive -Destination (Join-Path $OutputDirectory "TigerOCCT-$Version-source.tar.gz")
foreach ($asset in $assets | Where-Object { $_.kind -in 'LibraryPackage', 'PackageMetadata' }) {
    $found = @(foreach ($directory in $PackageDirectory) { $candidate = Join-Path $directory $asset.name; if (Test-Path -LiteralPath $candidate -PathType Leaf) { $candidate } })
    if ($found.Count -ne 1) { throw "$($asset.name) is in $($found.Count) of the package directories, not exactly one." }
    Copy-Item -LiteralPath $found[0] -Destination $OutputDirectory
}
$null = Copy-TigerOcctReleaseLicense -RepositoryRoot $root -Directory $OutputDirectory -CommitSha $CommitSha

$records = Assert-TigerOcctReleasePackages -Directory $OutputDirectory -Version $Version -CommitSha $CommitSha -Rehearsal:$Rehearsal
$recordSha256 = Write-TigerOcctReleaseRecord -Directory $OutputDirectory -Version $Version -CommitSha $CommitSha
$null = Assert-TigerOcctReleaseRecord -Directory $OutputDirectory -Version $Version -CommitSha $CommitSha -ExpectedRecordSha256 $recordSha256
Assert-TigerOcctReleaseLicense -RepositoryRoot $root -Directory $OutputDirectory -CommitSha $CommitSha

$checks = @(foreach ($asset in $assets) {
        $path = Join-Path $OutputDirectory $asset.name
        New-TigerOcctReleaseCheck -Id "$($asset.kind)/$($asset.name)" -Status PASS -Observed "$((Get-Item -LiteralPath $path).Length) bytes, sha256 $(Get-TigerOcctFileSha256 $path)"
    })
foreach ($platform in $records.Keys | Sort-Object) {
    $r = $records[$platform]
    $checks += New-TigerOcctReleaseCheck -Id "package/$platform" -Status PASS -Observed "$($r.version), release $($r.release), source $($r.source.commit), $(@($r.files).Count) files, toolkits $(@($r.toolkits).Count), $($r.build.toolchain.compilerId) $($r.build.toolchain.compilerVersion)"
}
$checks += New-TigerOcctReleaseCheck -Id 'record' -Status PASS -Observed "release-artifacts.json sha256 $recordSha256"
if ($GitHubOutput) { "record_sha256=$recordSha256" | Out-File -LiteralPath $GitHubOutput -Encoding utf8 -Append }
$title = if ($Rehearsal) { "Release set rehearsal of TigerOCCT $Version" } else { "Release set of TigerOCCT $Version" }
exit (Write-TigerOcctReleaseReport -Title "$title at $CommitSha" -Checks $checks)
