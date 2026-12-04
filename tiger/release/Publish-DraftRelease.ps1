#Requires -Version 7.2
<#
    .SYNOPSIS
    Tags the release commit and creates the draft GitHub Release carrying the
    exact release set. Nothing here publishes.

    .DESCRIPTION
    The release action's last step, and only that: outside the
    'Release TigerOCCT' workflow run for this commit, started on
    refs/heads/main, it refuses to change anything (-PlanOnly still reports),
    so a set built anywhere else cannot become the release. It proves the set
    it received is the one the record job recorded (-ExpectedRecordSha256), for
    this version and this commit, that its License files are the bytes that
    commit holds, and that HEAD is that commit; then:

      tag    creates the annotated tag v<version> at the commit as
             github-actions[bot], its message naming the record's SHA-256 and
             the run, and pushes it; an existing tag is accepted only when it is
             that tag for this record - a tag is never moved or reused
      draft  creates the draft release 'TigerOCCT <version>' from
             .github/release-notes/<version>.md with the release set, or accepts
             an existing draft only when it is that release and every asset it
             already carries is byte-identical (GitHub's recorded digest);
             missing assets are uploaded, nothing is replaced

    A rerun of the failed job therefore completes the same release and changes
    nothing that exists. A published release, a foreign asset or a different
    byte is refused. Its mechanics are TigerSetup's proven Publish-DraftRelease.ps1.

    .EXAMPLE
    pwsh -File tiger/release/Publish-DraftRelease.ps1 -Version 8.0.2-tiger.1 -ArtifactDirectory release -CommitSha <sha> -ExpectedRecordSha256 <sha256> -PlanOnly
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Version,
    [Parameter(Mandatory)] [string] $ArtifactDirectory,
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha,
    [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{64}$')] [string] $ExpectedRecordSha256,
    [string] $RunUrl,
    [switch] $PlanOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force

$root = Get-TigerOcctReleaseRepositoryRoot
$facts = Get-TigerOcctReleaseFacts
$CommitSha = $CommitSha.ToLowerInvariant()
$ExpectedRecordSha256 = $ExpectedRecordSha256.ToLowerInvariant()
$ArtifactDirectory = [IO.Path]::GetFullPath($ArtifactDirectory)
$tag = Get-TigerOcctReleaseTag -Version $Version
$title = "$($facts.Product) $Version"

$inWorkflow = $env:GITHUB_ACTIONS -ceq 'true' -and $env:GITHUB_WORKFLOW -ceq $facts.ReleaseWorkflowName -and "$env:GITHUB_SHA".ToLowerInvariant() -ceq $CommitSha
if (-not $PlanOnly -and -not $inWorkflow) {
    throw "Only the '$($facts.ReleaseWorkflowName)' workflow run for $CommitSha creates the tag and the draft; use -PlanOnly to see what it would do."
}
$ref = Test-TigerOcctWorkflowRef
if (-not $PlanOnly -and $ref.status -cne 'PASS') { throw "Nothing is tagged or drafted: $($ref.observed)" }

$notes = Test-TigerOcctReleaseNotes -RepositoryRoot $root -Version $Version
if ($notes.status -cne 'PASS') { throw "Release notes: $($notes.observed)" }
$notesFile = Join-Path $root "$($facts.ReleaseNotesDirectory)/$Version.md"
$null = Assert-TigerOcctReleaseRecord -Directory $ArtifactDirectory -Version $Version -CommitSha $CommitSha -ExpectedRecordSha256 $ExpectedRecordSha256
$head = (Invoke-TigerOcctGit $root @('rev-parse', 'HEAD')).output.ToLowerInvariant()
if ($head -cne $CommitSha) { throw "HEAD is $head, not the release commit $CommitSha." }
Assert-TigerOcctReleaseLicense -RepositoryRoot $root -Directory $ArtifactDirectory -CommitSha $CommitSha
$assetNames = @(Get-TigerOcctReleaseAssetName -Version $Version)
$assets = @($assetNames | ForEach-Object { Get-Item -LiteralPath (Join-Path $ArtifactDirectory $_) })

$existingTag = Get-TigerOcctRemoteTag -RepositoryRoot $root -Tag $tag
if ($null -ne $existingTag) {
    if ($existingTag.commit -cne $CommitSha) { throw "origin's $tag names $($existingTag.commit), not $CommitSha; a tag is never moved." }
    if (-not $existingTag.annotated -or $existingTag.tagger -cne 'github-actions[bot]' -or
        $existingTag.message -notmatch "(?m)^release-artifacts\.json sha256 $ExpectedRecordSha256$") {
        throw "origin's $tag is not the release action's tag for this release record; it is not reused."
    }
}

$release = Get-TigerOcctGitHubRelease -Tag $tag
$missing = $assets
if ($null -ne $release) {
    if (-not $release.draft -or [string] $release.name -cne $title) {
        throw "A release for $tag already exists and is not the draft '$title' (draft: $($release.draft), name: '$($release.name)')."
    }
    $remote = @($release.assets)
    $remoteNames = @($remote | ForEach-Object { [string] $_.name })
    $foreign = @($remoteNames | Where-Object { $_ -cnotin $assetNames })
    if ($foreign.Count) { throw "The draft carries assets that are not this release's: $($foreign -join ', ')." }
    foreach ($asset in $assets) {
        $match = @($remote | Where-Object { [string] $_.name -ceq $asset.Name })
        if ($match.Count -eq 0) { continue }
        $digest = if ($null -ne $match[0].PSObject.Properties['digest']) { [string] $match[0].digest } else { '' }
        if ([long] $match[0].size -ne $asset.Length -or $digest -cne "sha256:$(Get-TigerOcctFileSha256 $asset.FullName)") {
            throw "The draft's $($asset.Name) is not byte-identical to the built set (size $($match[0].size), digest '$digest')."
        }
    }
    $missing = @($assets | Where-Object { $_.Name -cnotin $remoteNames })
}
$missingNames = @($missing | ForEach-Object Name)

Write-Host "Release plan for $tag at $CommitSha"
Write-Host "  tag:   $(if ($null -eq $existingTag) { 'create the annotated tag and push it' } else { 'exists for this record' })"
Write-Host "  draft: $(if ($null -eq $release) { "create '$title'" } else { 'exists and is compatible' })"
foreach ($asset in $assets) { Write-Host "  asset: $($asset.Name) $(if ($asset.Name -cin $missingNames) { 'upload' } else { 'already identical' })" }
if ($PlanOnly) { Write-Host 'PLAN ONLY: nothing was changed.'; exit 0 }

if ($null -eq $existingTag) {
    $message = Get-TigerOcctTagMessage -Version $Version -RecordSha256 $ExpectedRecordSha256 -RunUrl $RunUrl
    $identity = @{ GIT_COMMITTER_NAME = 'github-actions[bot]'; GIT_COMMITTER_EMAIL = '41898282+github-actions[bot]@users.noreply.github.com' }
    $saved = @{}
    foreach ($name in $identity.Keys) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $identity[$name]) }
    try {
        $local = Invoke-TigerOcctGit $root @('rev-parse', '--verify', '--quiet', "refs/tags/$tag")
        if ($local.ok) { throw "A local tag $tag exists in the checkout; it is not reused." }
        $created = Invoke-TigerOcctGit $root @('tag', '-a', $tag, $CommitSha, '-m', $message)
        if (-not $created.ok) { throw "Could not create $tag`: $($created.output)" }
    }
    finally { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
    $pushed = Invoke-TigerOcctGit $root @('push', 'origin', "refs/tags/$tag")
    if (-not $pushed.ok) { throw "Could not push $tag`: $($pushed.output)" }
}

if ($null -eq $release) {
    $created = Invoke-TigerOcctGitHubCli (@('release', 'create', $tag, '--repo', $facts.Repository, '--draft', '--verify-tag', '--title', $title, '--notes-file', $notesFile) + @($assets.FullName))
    if (-not $created.ok) { throw "Could not create the draft release: $($created.output)" }
} else {
    foreach ($asset in $missing) {
        $uploaded = Invoke-TigerOcctGitHubCli @('release', 'upload', $tag, $asset.FullName, '--repo', $facts.Repository)
        if (-not $uploaded.ok) { throw "Could not upload $($asset.Name): $($uploaded.output)" }
    }
}

$release = Get-TigerOcctGitHubRelease -Tag $tag
$checks = @(
    New-TigerOcctReleaseCheck -Id 'tag' -Status PASS -Observed "$tag names $CommitSha and release record $ExpectedRecordSha256."
    New-TigerOcctReleaseCheck -Id 'draft' -Status $(if ($null -ne $release -and $release.draft) { 'PASS' } else { 'FAIL' }) -Observed "Draft '$title': $(if ($release) { $release.html_url } else { 'not found after creation' })"
) + @($assets | ForEach-Object { New-TigerOcctReleaseCheck -Id "asset/$($_.Name)" -Status PASS -Observed "$($_.Length) bytes, sha256 $(Get-TigerOcctFileSha256 $_.FullName)" })
if ($RunUrl) { $checks += New-TigerOcctReleaseCheck -Id 'run' -Status PASS -Observed $RunUrl }
exit (Write-TigerOcctReleaseReport -Title "Draft release TigerOCCT $Version" -Checks $checks -Next @(
        'The draft is not published. Release validation retrieves these exact assets, proves them and runs them (tiger/docs/distribution.md).'
    ))
