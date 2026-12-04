#Requires -Version 7.2
<#
    .SYNOPSIS
    Release validation's first step: retrieves a release's set from its GitHub
    Release, draft or published, and proves it before anything runs it - or
    runs the same proof over a release set on disk (a rehearsal).

    .DESCRIPTION
    The assets the release action attached are the release; nothing is
    rebuilt. This downloads them into <work>/release/<version> and proves the
    chain from the commit to these bytes:

      release     the GitHub Release for v<version> exists, is
                  'TigerOCCT <version>' and carries exactly the release set
      bytes       every file is the bytes GitHub recorded (asset digest)
      record      the set is closed and every file is the bytes
                  release-artifacts.json and SHA256SUMS.txt record
      provenance  origin's v<version> is the release action's annotated tag
                  (github-actions[bot]) at the record's commit, naming this
                  record's SHA-256
      run         the run the tag names is 'Release TigerOCCT', started on main
                  for that commit, and it succeeded
      packages    each package's record, inside and beside it, names this
                  version, release true, the commit, a clean source, the set's
                  SourcePackage and the release run
      license     the License files are the exact bytes the commit holds

    The next steps of release validation run the retrieved packages
    (tiger/docs/distribution.md, "Releases"): Test-TigerOcctPackage.ps1
    -PackageDirectory on Windows, Invoke-TigerOcctLinuxLab.ps1
    -TestPackageDirectory for Linux, and the Tiger3dForge workload.

    gh must be authenticated (gh auth login); a draft is visible only to an
    account with push access. -ArtifactDirectory proves a set on disk instead:
    release, bytes and run are NOT RUN, and provenance is NOT RUN until the
    tag exists. -Rehearsal accepts development packages (release false) for a
    local candidate's set, which is never a release whatever it passes.

    Exit codes: 0 PASS (NOT RUN checks named), 2 BLOCKED, 1 FAIL.

    .EXAMPLE
    pwsh -File tiger/release/Get-ReleaseArtifacts.ps1 -Version 8.0.2-tiger.1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Version,
    [string] $ArtifactDirectory,
    [string] $WorkRoot,
    [switch] $Rehearsal
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '../tools/TigerOcct.psm1') -Force

$root = Get-TigerOcctReleaseRepositoryRoot
$facts = Get-TigerOcctReleaseFacts
$tag = Get-TigerOcctReleaseTag -Version $Version
$checks = [Collections.Generic.List[object]]::new()
function Add-Check([string] $Id, [string] $Status, [string] $Observed, [string] $Remediation = '') {
    $checks.Add((New-TigerOcctReleaseCheck -Id $Id -Status $Status -Observed $Observed -Remediation $Remediation))
}
function Complete {
    exit (Write-TigerOcctReleaseReport -Title "Release set of TigerOCCT $Version" -Checks $checks.ToArray() -Next @(
            "Run the packages: Test-TigerOcctPackage.ps1 -PackageDirectory $directory -Version $Version (Windows), Invoke-TigerOcctLinuxLab.ps1 -TestPackageDirectory $directory (Linux), and the Tiger3dForge workload against the Windows package."))
}

$expected = @(Get-TigerOcctReleaseAssetName -Version $Version)
if ($ArtifactDirectory) {
    $directory = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
    Add-Check 'release' 'NOT RUN' 'A set on disk; the GitHub Release is checked when the set is retrieved.'
    Add-Check 'bytes' 'NOT RUN' 'A set on disk; GitHub''s digests are checked when the set is retrieved.'
} else {
    $work = Get-TigerOcctWorkRoot $WorkRoot
    $directory = Join-Path $work "release/$Version"
    if (Test-Path -LiteralPath $directory) { Remove-Item -LiteralPath $directory -Recurse -Force }
    $null = New-Item -ItemType Directory -Force -Path $directory
    $release = $null
    try { $release = Get-TigerOcctGitHubRelease -Tag $tag } catch { Add-Check 'release' BLOCKED $_.Exception.Message 'Authenticate gh (gh auth login) and rerun.'; Complete }
    if ($null -eq $release) { Add-Check 'release' BLOCKED "There is no GitHub Release for $tag." "Start '$($facts.ReleaseWorkflowName)' first."; Complete }
    $names = @($release.assets | ForEach-Object { [string] $_.name } | Sort-Object)
    if ([string] $release.name -cne "TigerOCCT $Version" -or ($names -join ';') -cne ((@($expected) | Sort-Object) -join ';')) {
        Add-Check 'release' FAIL "The release '$($release.name)' carries [$($names -join ', ')], not the release set."
        Complete
    }
    Add-Check 'release' PASS "$(if ($release.draft) { 'Draft' } else { 'Published release' }) '$($release.name)' with the $($names.Count) files of the set: $($release.html_url)"
    $token = (Invoke-TigerOcctGitHubCli @('auth', 'token')).output.Trim()
    if (-not $token) { Add-Check 'bytes' BLOCKED 'gh has no token to download with.' 'Authenticate gh (gh auth login) and rerun.'; Complete }
    foreach ($asset in $release.assets) {
        $path = Join-Path $directory ([string] $asset.name)
        Invoke-WebRequest -Uri ([string] $asset.url) -OutFile $path -UseBasicParsing -Headers @{ Authorization = "Bearer $token"; Accept = 'application/octet-stream' }
        $digest = if ($null -ne $asset.PSObject.Properties['digest']) { [string] $asset.digest } else { '' }
        if ($digest -cne "sha256:$(Get-TigerOcctFileSha256 $path)") { Add-Check "bytes/$($asset.name)" FAIL "The download does not match GitHub's recorded digest '$digest'."; Complete }
    }
    Add-Check 'bytes' PASS "The $($names.Count) downloads match GitHub's recorded digests."
}

try { $record = Assert-TigerOcctReleaseRecord -Directory $directory -Version $Version } catch { Add-Check 'record' FAIL $_.Exception.Message; Complete }
Add-Check 'record' PASS "The set is closed and is the bytes release-artifacts.json records, commit $($record.sourceCommit)."

$tagCommit = Get-TigerOcctRemoteTagCommit -RepositoryRoot $root -Tag $tag
if ($null -eq $tagCommit) {
    Add-Check 'provenance' $(if ($ArtifactDirectory) { 'NOT RUN' } else { 'FAIL' }) "origin has no tag $tag."
    Add-Check 'run' 'NOT RUN' 'No release tag names a run.'
} else {
    try {
        $null = Assert-TigerOcctReleaseProvenance -RepositoryRoot $root -Directory $directory -Version $Version
        Add-Check 'provenance' PASS "origin's $tag is the release action's tag at $($record.sourceCommit) for this record."
        $tagInfo = Get-TigerOcctRemoteTag -RepositoryRoot $root -Tag $tag
        $runUrl = [regex]::Match($tagInfo.message, '(?m)^built by (\S+)$').Groups[1].Value
        $runId = [regex]::Match($runUrl, '/actions/runs/(\d+)$').Groups[1].Value
        if (-not $runId) { Add-Check 'run' FAIL "The tag names no run ('$runUrl')." }
        else {
            $run = (Invoke-TigerOcctGitHubCli @('api', "repos/$($facts.Repository)/actions/runs/$runId")).output | ConvertFrom-Json
            $ok = [string] $run.name -ceq $facts.ReleaseWorkflowName -and [string] $run.event -ceq 'workflow_dispatch' -and [string] $run.head_branch -ceq $facts.DefaultBranch -and
                [string] $run.head_sha -ceq [string] $record.sourceCommit -and [string] $run.conclusion -ceq 'success'
            Add-Check 'run' $(if ($ok) { 'PASS' } else { 'FAIL' }) "Run $runId '$($run.name)' ($($run.event) on $($run.head_branch) at $($run.head_sha)): $($run.conclusion)."
        }
    } catch { Add-Check 'provenance' FAIL $_.Exception.Message }
}

try {
    $records = Assert-TigerOcctReleasePackages -Directory $directory -Version $Version -CommitSha ([string] $record.sourceCommit) -Rehearsal:$Rehearsal
    Add-Check 'packages' PASS "Both package records name $Version, release $(-not $Rehearsal), commit $($record.sourceCommit), the set's source archive$(if (-not $Rehearsal) { ' and the release run' })."
} catch { Add-Check 'packages' FAIL $_.Exception.Message }
try {
    Assert-TigerOcctReleaseLicense -RepositoryRoot $root -Directory $directory -CommitSha ([string] $record.sourceCommit)
    Add-Check 'license' PASS "$($facts.LicenseFiles -join ' and ') are the bytes commit $($record.sourceCommit) holds."
} catch { Add-Check 'license' FAIL $_.Exception.Message }
Complete
