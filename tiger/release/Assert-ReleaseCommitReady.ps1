#Requires -Version 7.2
<#
    .SYNOPSIS
    The release action's first gate: may this commit be released as this
    version? Nothing is built until it passes.

    .DESCRIPTION
    Checks, in order, and reports every result:

      ref            the run was started on refs/heads/main (GITHUB_REF):
                     always checked inside GitHub Actions; NOT RUN on a
                     maintainer's checkout, unless -WorkflowRef simulates one
      version        the requested version is <upstream>-tiger.<revision> and is
                     exactly what tiger/Version.toml records at this commit
      workflow       the release workflow's version input defaults to it
      notes          .github/release-notes/<version>.md exists and is useful
      license        the commit holds LICENSE_LGPL_21.txt and
                     OCCT_LGPL_EXCEPTION.txt, the release's License
      notices        every OCCT file modified since the upstream release
                     carries a dated TigerOCCT modification notice (LGPL 2.1 2a)
      commit/on-main the commit is reachable from origin/main (the promotion
                     happened)
      tag/available  origin has no tag v<version>: a release is created once
                     and a tag is never moved

    It proves only what the authoritative build needs to start safely. The
    verification gates and the release acceptance ran before the promotion
    (tiger/docs/distribution.md, "Releases") and are not repeated here.

    Exit codes: 0 PASS, 2 BLOCKED (the promotion has not happened yet, or
    origin cannot be read), 1 FAIL. Run before the promotion, only
    commit/on-main is BLOCKED and ref is NOT RUN. It needs git and nothing else.

    .EXAMPLE
    pwsh -File tiger/release/Assert-ReleaseCommitReady.ps1 -Version 8.0.2-tiger.1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Version,
    # The commit to release; defaults to HEAD.
    [ValidatePattern('^([0-9a-fA-F]{40})?$')] [string] $CommitSha = '',
    # The ref a run was started on. Inside GitHub Actions it must agree with
    # GITHUB_REF; elsewhere it simulates a run (the tests).
    [string] $WorkflowRef = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force

$root = Get-TigerOcctReleaseRepositoryRoot
$facts = Get-TigerOcctReleaseFacts
if (-not $CommitSha) { $CommitSha = (Invoke-TigerOcctGit $root @('rev-parse', 'HEAD')).output }
$CommitSha = $CommitSha.ToLowerInvariant()
$checks = [Collections.Generic.List[object]]::new()

$checks.Add((Test-TigerOcctWorkflowRef -Ref $WorkflowRef))

# The version the commit records, read from the commit rather than the working tree.
$toml = (Invoke-TigerOcctGit $root @('show', "${CommitSha}:tiger/Version.toml")).output
$upstream = [regex]::Match($toml, '(?m)^upstream\s*=\s*"([^"]+)"').Groups[1].Value
$revision = [regex]::Match($toml, '(?m)^revision\s*=\s*(\d+)').Groups[1].Value
$upstreamCommit = [regex]::Match($toml, '(?m)^upstream_commit\s*=\s*"([0-9a-f]{40})"').Groups[1].Value
$recorded = "$upstream-tiger.$revision"
$checks.Add($(if ((Test-TigerOcctReleaseVersion $Version) -and $recorded -ceq $Version) {
            New-TigerOcctReleaseCheck -Id 'version' -Status PASS -Observed "tiger/Version.toml records $Version."
        } else {
            New-TigerOcctReleaseCheck -Id 'version' -Status FAIL -Observed "Requested '$Version'; tiger/Version.toml records '$recorded'." -Remediation 'Request the exact <upstream>-tiger.<revision> version the release commit records.'
        }))
$checks.Add((Test-TigerOcctWorkflowDefaultVersion -RepositoryRoot $root -Version $Version))
$checks.Add((Test-TigerOcctReleaseNotes -RepositoryRoot $root -Version $Version))

$missingLicense = @($facts.LicenseFiles | Where-Object { -not (Invoke-TigerOcctGit $root @('cat-file', '-e', "${CommitSha}:$_")).ok })
$checks.Add($(if ($missingLicense.Count) {
            New-TigerOcctReleaseCheck -Id 'license' -Status FAIL -Observed "The commit holds no $($missingLicense -join ', ')."
        } else {
            New-TigerOcctReleaseCheck -Id 'license' -Status PASS -Observed "The commit holds $($facts.LicenseFiles -join ' and ')."
        }))
$checks.Add($(if ($upstreamCommit) {
            Test-TigerOcctModificationNotices -RepositoryRoot $root -CommitSha $CommitSha -UpstreamCommit $upstreamCommit
        } else {
            New-TigerOcctReleaseCheck -Id 'notices' -Status FAIL -Observed 'tiger/Version.toml names no upstream_commit.'
        }))
$checks.Add((Test-TigerOcctCommitOnMain -RepositoryRoot $root -CommitSha $CommitSha))

$tag = Get-TigerOcctReleaseTag -Version $Version
$tagCommit = Get-TigerOcctRemoteTagCommit -RepositoryRoot $root -Tag $tag
$checks.Add($(if ($null -eq $tagCommit) {
            New-TigerOcctReleaseCheck -Id 'tag/available' -Status PASS -Observed "origin has no tag $tag."
        } else {
            New-TigerOcctReleaseCheck -Id 'tag/available' -Status FAIL -Observed "origin already has $tag at $tagCommit." -Remediation 'A version is released once. Release the next revision instead.'
        }))

$code = Write-TigerOcctReleaseReport -Title "Release prerequisites for TigerOCCT $Version at $CommitSha" -Checks $checks.ToArray() `
    -Next @("Start '$($facts.ReleaseWorkflowName)' for $Version on $($facts.DefaultBranch).")
exit $code
