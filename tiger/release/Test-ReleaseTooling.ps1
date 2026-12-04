#Requires -Version 7.2
<#
    .SYNOPSIS
    Tests the release tooling against synthetic release sets and temporary Git
    repositories: no network, no GitHub, no build. Every check that refuses
    something is shown refusing it.

    .DESCRIPTION
    Covers the release version form, the release-only version and package
    guard, the release record writer and checker (closure, bytes, transfer
    hash, checksums), the package record cross-checks, the release notes gate,
    the workflow ref and default-version gates, the LGPL modification-notice
    gate, and the draft publisher's refusal outside the release action.

    Exit code 0 when every test passes, 1 otherwise.
#>
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcctRelease.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '../tools/TigerOcct.psm1') -Force

$failures = [Collections.Generic.List[string]]::new()
$passed = 0
function Test-Case([string] $Name, [scriptblock] $Body) {
    try { & $Body; Write-Host "PASS  $Name"; $script:passed++ }
    catch { Write-Host "FAIL  $Name - $($_.Exception.Message)"; $failures.Add($Name) }
}
function Assert-True([bool] $Condition, [string] $Message) { if (-not $Condition) { throw $Message } }
function Assert-Throws([scriptblock] $Body, [string] $Pattern) {
    $thrown = $null
    try { & $Body } catch { $thrown = $_.Exception.Message }
    if ($null -eq $thrown) { throw "expected a refusal matching '$Pattern', nothing was thrown" }
    if ($thrown -notmatch $Pattern) { throw "expected a refusal matching '$Pattern', got: $thrown" }
}
function New-Scratch { $d = Join-Path ([IO.Path]::GetTempPath()) "tigerocct-release-test-$([guid]::NewGuid().ToString('N'))"; $null = New-Item -ItemType Directory -Path $d; $d }
function Invoke-Git([string] $Root, [string[]] $Arguments) {
    $out = & git -C $Root -c user.name=test -c user.email=test@example.invalid -c core.autocrlf=false @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' '): $out" }
    ($out | Out-String).Trim()
}
$scratchRoots = [Collections.Generic.List[string]]::new()
$savedEnvironment = @{}
foreach ($name in 'GITHUB_ACTIONS', 'GITHUB_WORKFLOW', 'GITHUB_REF', 'GITHUB_SHA', 'GITHUB_SERVER_URL', 'GITHUB_REPOSITORY', 'GITHUB_RUN_ID', 'GITHUB_STEP_SUMMARY') {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
    [Environment]::SetEnvironmentVariable($name, $null)
}

# A synthetic release set of version $Version at commit $Commit: two packages whose inner and outer
# records agree, the source archive they name, and two licence files.
$tar = Get-TigerOcctTar
function New-SyntheticSet([string] $Directory, [string] $Version, [string] $Commit, [bool] $Release = $true) {
    $source = Join-Path $Directory "TigerOCCT-$Version-source.tar.gz"
    $stage = New-Scratch; $script:scratchRoots.Add($stage)
    Set-Content -LiteralPath (Join-Path $stage 'a.txt') -Value 'source'
    Push-Location $stage; try { & $script:tar -czf $source a.txt } finally { Pop-Location }
    $sourceSha = Get-TigerOcctFileSha256 $source
    foreach ($platform in 'windows-x64', 'linux-x64') {
        $base = "TigerOCCT-$Version-$platform"
        $record = [ordered]@{ product = 'TigerOCCT'; version = $Version; release = $Release; releaseRun = $(if ($Release) { 'https://github.com/x/y/actions/runs/1' } else { $null }); platform = $platform
            source = [ordered]@{ commit = $Commit; dirty = $false; archive = "TigerOCCT-$Version-source.tar.gz"; archiveSha256 = $sourceSha } }
        $json = Join-Path $Directory "tigerocct-package-$platform.json"
        $record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $json -Encoding utf8NoBOM
        $pkg = Join-Path $stage $base
        $null = New-Item -ItemType Directory -Force -Path $pkg
        Copy-Item -LiteralPath $json -Destination (Join-Path $pkg 'tigerocct-package.json')
        if ($platform -eq 'windows-x64') { Compress-Archive -Path $pkg -DestinationPath (Join-Path $Directory "$base.zip") }
        else { Push-Location $stage; try { & $script:tar -czf (Join-Path $Directory "$base.tar.gz") $base } finally { Pop-Location } }
    }
    Set-Content -LiteralPath (Join-Path $Directory 'LICENSE_LGPL_21.txt') -Value 'lgpl'
    Set-Content -LiteralPath (Join-Path $Directory 'OCCT_LGPL_EXCEPTION.txt') -Value 'exception'
}

try {
    $commit = 'a' * 40
    $version = '8.0.2-tiger.1'

    Test-Case 'release version form' {
        Assert-True (Test-TigerOcctReleaseVersion '8.0.2-tiger.1') 'accepts 8.0.2-tiger.1'
        Assert-True (Test-TigerOcctReleaseVersion '8.0.3-tiger.12') 'accepts 8.0.3-tiger.12'
        foreach ($bad in '8.0.2-tiger.1+g83f9abe9477a', '8.0.2-tiger.1+g83f9abe9477a.dirty', '8.0.2', '8.0.2-tiger.0', 'v8.0.2-tiger.1', '') {
            Assert-True (-not (Test-TigerOcctReleaseVersion $bad)) "refuses '$bad'"
        }
    }

    Test-Case 'only the release action builds the release version' {
        Assert-Throws { Get-TigerOcctBuildVersion -Release } 'Only the release action|clean source tree'
        $env:GITHUB_ACTIONS = 'true'; $env:GITHUB_WORKFLOW = 'Release TigerOCCT'; $env:GITHUB_REF = 'refs/heads/dev'; $env:GITHUB_SHA = $commit
        Assert-True ($null -eq (Get-TigerOcctReleaseRun)) 'a run on dev is not the release action'
        $env:GITHUB_REF = 'refs/heads/main'; $env:GITHUB_SERVER_URL = 'https://github.com'; $env:GITHUB_REPOSITORY = 'rkozlowski/TigerOCCT'; $env:GITHUB_RUN_ID = '42'
        Assert-True ((Get-TigerOcctReleaseRun).Url -ceq 'https://github.com/rkozlowski/TigerOCCT/actions/runs/42') 'the release action names its run'
        $state = Get-TigerOcctSourceState
        if (-not $state.Dirty) { Assert-Throws { Get-TigerOcctBuildVersion -Release } 'releases a{40}, but this tree is' }
        foreach ($name in 'GITHUB_ACTIONS', 'GITHUB_WORKFLOW', 'GITHUB_REF', 'GITHUB_SHA', 'GITHUB_SERVER_URL', 'GITHUB_REPOSITORY', 'GITHUB_RUN_ID') { [Environment]::SetEnvironmentVariable($name, $null) }
        Assert-True ((Get-TigerOcctBuildVersion) -cmatch '^\d+\.\d+\.\d+-tiger\.\d+\+g[0-9a-f]{12}(\.dirty\.t[0-9a-f]{12})?$') 'a development build carries +g<commit>, and .dirty.t<tree> for a modified working tree'
    }

    Test-Case 'record: written over the closed set and proved' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit
        $sha = Write-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit
        $record = Assert-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit -ExpectedRecordSha256 $sha
        Assert-True (@($record.artifacts).Count -eq 7) 'seven artifacts'
        $kinds = (@($record.artifacts) | ForEach-Object kind) -join ','
        Assert-True ($kinds -ceq 'LibraryPackage,LibraryPackage,SourcePackage,PackageMetadata,PackageMetadata,License,License') "kinds $kinds"
        $sums = @(Get-Content -LiteralPath (Join-Path $d 'SHA256SUMS.txt'))
        Assert-True ($sums.Count -eq 7 -and $sums[0] -cmatch '^[0-9a-f]{64}  TigerOCCT-8\.0\.2-tiger\.1-windows-x64\.zip$') 'SHA256SUMS.txt in record order'
    }

    Test-Case 'record: refuses an open set' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit
        Set-Content -LiteralPath (Join-Path $d 'stray.txt') -Value 'x'
        Assert-Throws { Write-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit } 'unexpected: stray\.txt'
        Remove-Item -LiteralPath (Join-Path $d 'stray.txt'), (Join-Path $d 'OCCT_LGPL_EXCEPTION.txt')
        Assert-Throws { Write-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit } 'Missing: OCCT_LGPL_EXCEPTION\.txt'
    }

    Test-Case 'record: a changed byte, record or checksum file is refused' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit
        $sha = Write-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit
        Assert-Throws { Assert-TigerOcctReleaseRecord -Directory $d -Version $version -ExpectedRecordSha256 ('0' * 64) } 'changed in transit'
        Assert-Throws { Assert-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha ('b' * 40) } 'names commit'
        Assert-Throws { Assert-TigerOcctReleaseRecord -Directory $d -Version '8.0.2-tiger.2' } 'not schema 1, version 8\.0\.2-tiger\.2'
        Add-Content -LiteralPath (Join-Path $d 'LICENSE_LGPL_21.txt') -Value 'tampered'
        Assert-Throws { Assert-TigerOcctReleaseRecord -Directory $d -Version $version -ExpectedRecordSha256 $sha } 'LICENSE_LGPL_21\.txt is not the bytes'
        $e = New-Scratch; $scratchRoots.Add($e)
        New-SyntheticSet $e $version $commit
        $null = Write-TigerOcctReleaseRecord -Directory $e -Version $version -CommitSha $commit
        Add-Content -LiteralPath (Join-Path $e 'SHA256SUMS.txt') -Value ('0' * 64 + '  extra')
        Assert-Throws { Assert-TigerOcctReleaseRecord -Directory $e -Version $version } 'SHA256SUMS\.txt does not match'
    }

    Test-Case 'packages: records agree with the set, inside and beside each package' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit
        $records = Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit
        Assert-True ($records.Count -eq 2) 'two records'
        Assert-Throws { Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha ('b' * 40) } 'source commit'
        Assert-Throws { Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit -Rehearsal } 'release True'
        # A record beside the package that is not the one inside it.
        $json = Join-Path $d 'tigerocct-package-linux-x64.json'
        Add-Content -LiteralPath $json -Value ' '
        Assert-Throws { Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit } 'is not the record inside'
    }

    Test-Case 'packages: a development package is not a release, and another source archive is refused' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit -Release $false
        Assert-Throws { Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit } 'release False.*no release run|release False'
        $null = Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit -Rehearsal
        Set-Content -LiteralPath (Join-Path $d "TigerOCCT-$version-source.tar.gz") -Value 'another source'
        Assert-Throws { Assert-TigerOcctReleasePackages -Directory $d -Version $version -CommitSha $commit -Rehearsal } "not the release set's"
    }

    Test-Case 'notes: missing, mistitled, placeholder and leaking notes fail; real notes pass' {
        $r = New-Scratch; $scratchRoots.Add($r)
        $dir = Join-Path $r '.github/release-notes'; $null = New-Item -ItemType Directory -Force -Path $dir
        Assert-True ((Test-TigerOcctReleaseNotes -RepositoryRoot $r -Version $version).status -ceq 'FAIL') 'missing fails'
        $body = "`n## Changes`n`n" + ('The fillet corrections make rolling-ball fillets reliable on imported outlines. ' * 3) + "`n`n## Known limitations`n`n" + ('Some outlines still fail, and their failures are named. ' * 2) + "`n"
        Set-Content -LiteralPath (Join-Path $dir "$version.md") -Value ("# TigerOCCT 8.0.2-tiger.0`n" + $body) -NoNewline
        Assert-True ((Test-TigerOcctReleaseNotes -RepositoryRoot $r -Version $version).status -ceq 'FAIL') 'wrong title fails'
        Set-Content -LiteralPath (Join-Path $dir "$version.md") -Value ("# TigerOCCT $version`n" + $body + "TODO`n") -NoNewline
        Assert-True ((Test-TigerOcctReleaseNotes -RepositoryRoot $r -Version $version).status -ceq 'FAIL') 'placeholder fails'
        Set-Content -LiteralPath (Join-Path $dir "$version.md") -Value ("# TigerOCCT $version`n" + $body + "C:\Users\someone\file`n") -NoNewline
        Assert-True ((Test-TigerOcctReleaseNotes -RepositoryRoot $r -Version $version).status -ceq 'FAIL') 'local path fails'
        Set-Content -LiteralPath (Join-Path $dir "$version.md") -Value ("# TigerOCCT $version`n" + $body) -NoNewline
        Assert-True ((Test-TigerOcctReleaseNotes -RepositoryRoot $r -Version $version).status -ceq 'PASS') 'real notes pass'
    }

    Test-Case 'workflow ref: only main, only checked in a run' {
        Assert-True ((Test-TigerOcctWorkflowRef).status -ceq 'NOT RUN') 'NOT RUN outside a run'
        Assert-True ((Test-TigerOcctWorkflowRef -Ref 'refs/heads/dev').status -ceq 'FAIL') 'dev fails'
        Assert-True ((Test-TigerOcctWorkflowRef -Ref 'refs/tags/v8.0.2-tiger.1').status -ceq 'FAIL') 'a tag fails'
        Assert-True ((Test-TigerOcctWorkflowRef -Ref 'refs/heads/main').status -ceq 'PASS') 'main passes'
        $env:GITHUB_ACTIONS = 'true'; $env:GITHUB_REF = ''
        try { Assert-True ((Test-TigerOcctWorkflowRef).status -ceq 'FAIL') 'a run without a ref fails' }
        finally { $env:GITHUB_ACTIONS = $null; $env:GITHUB_REF = $null }
    }

    Test-Case 'workflow default version: this repository''s workflow defaults to the version source' {
        $root = Get-TigerOcctReleaseRepositoryRoot
        Assert-True ((Test-TigerOcctWorkflowDefaultVersion -RepositoryRoot $root -Version (Get-TigerOcctVersion).Version).status -ceq 'PASS') 'defaults to tiger/Version.toml'
        Assert-True ((Test-TigerOcctWorkflowDefaultVersion -RepositoryRoot $root -Version '8.0.2-tiger.99').status -ceq 'FAIL') 'another version fails'
    }

    Test-Case 'notices: a modified OCCT file needs a dated notice; TigerOCCT''s own and added files do not' {
        $r = New-Scratch; $scratchRoots.Add($r)
        $null = Invoke-Git $r @('init', '--quiet')
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $r 'src'), (Join-Path $r 'tiger')
        Set-Content -LiteralPath (Join-Path $r 'src/a.cxx') -Value "// Copyright`nint a;"
        Set-Content -LiteralPath (Join-Path $r 'tiger/t.md') -Value 'tiger'
        $null = Invoke-Git $r @('add', '-A'); $null = Invoke-Git $r @('commit', '--quiet', '-m', 'upstream')
        $upstream = Invoke-Git $r @('rev-parse', 'HEAD')
        Set-Content -LiteralPath (Join-Path $r 'src/a.cxx') -Value "// Copyright`nint a = 1;"
        Set-Content -LiteralPath (Join-Path $r 'src/new.cxx') -Value 'int n;'
        Set-Content -LiteralPath (Join-Path $r 'tiger/t.md') -Value 'tiger, changed'
        $null = Invoke-Git $r @('add', '-A'); $null = Invoke-Git $r @('commit', '--quiet', '-m', 'change', '--date', '2026-12-03T12:00:00Z')
        $head = Invoke-Git $r @('rev-parse', 'HEAD')
        $check = Test-TigerOcctModificationNotices -RepositoryRoot $r -CommitSha $head -UpstreamCommit $upstream
        Assert-True ($check.status -ceq 'FAIL' -and $check.observed -match '1 of 1 .*src/a\.cxx') "an unnoted change fails: $($check.observed)"
        Set-Content -LiteralPath (Join-Path $r 'src/a.cxx') -Value "// Copyright`n// Modified by TigerOCCT on 2026-11-30: something.`nint a = 1;"
        $null = Invoke-Git $r @('add', '-A'); $null = Invoke-Git $r @('commit', '--quiet', '-m', 'wrong date', '--date', '2026-12-04T12:00:00Z')
        $head = Invoke-Git $r @('rev-parse', 'HEAD')
        Assert-True ((Test-TigerOcctModificationNotices -RepositoryRoot $r -CommitSha $head -UpstreamCommit $upstream).status -ceq 'FAIL') 'a notice dated when nothing changed the file fails'
        Set-Content -LiteralPath (Join-Path $r 'src/a.cxx') -Value "// Copyright`n// Modified by TigerOCCT on 2026-12-03: a = 1.`nint a = 1;"
        $null = Invoke-Git $r @('add', '-A'); $null = Invoke-Git $r @('commit', '--quiet', '-m', 'notice', '--date', '2026-12-04T13:00:00Z')
        $head = Invoke-Git $r @('rev-parse', 'HEAD')
        $check = Test-TigerOcctModificationNotices -RepositoryRoot $r -CommitSha $head -UpstreamCommit $upstream
        Assert-True ($check.status -ceq 'PASS') "a dated notice passes: $($check.observed)"
    }

    Test-Case 'draft: nothing is tagged or drafted outside the release action' {
        $d = New-Scratch; $scratchRoots.Add($d)
        New-SyntheticSet $d $version $commit
        $sha = Write-TigerOcctReleaseRecord -Directory $d -Version $version -CommitSha $commit
        $script = Join-Path $PSScriptRoot 'Publish-DraftRelease.ps1'
        $out = & pwsh -NoProfile -File $script -Version $version -ArtifactDirectory $d -CommitSha $commit -ExpectedRecordSha256 $sha 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0 -and $out -match 'Only the .Release TigerOCCT. workflow run') "refused: $out"
    }
}
finally {
    foreach ($d in $scratchRoots) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
    foreach ($name in $savedEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name]) }
}
Write-Host "$passed passed, $($failures.Count) failed"
if ($failures.Count) { exit 1 }
exit 0
