#Requires -Version 7.2
# Shared helpers of TigerOCCT's build, test and packaging scripts (tiger/docs/build.md).
Set-StrictMode -Version Latest

$script:RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path

function Get-TigerOcctRoot { $script:RepositoryRoot }

function Get-TigerOcctPlatform {
    if ($IsWindows) { 'windows-x64' } elseif ($IsLinux) { 'linux-x64' } else { throw 'TigerOCCT builds on Windows x64 and Linux x64 only.' }
}

function Get-TigerOcctWorkRoot {
    param([string] $WorkRoot)
    $path = if ($WorkRoot) { $WorkRoot } elseif ($env:TIGEROCCT_WORK) { $env:TIGEROCCT_WORK } else { Join-Path $script:RepositoryRoot 'work' }
    $null = New-Item -ItemType Directory -Force -Path $path
    (Resolve-Path -LiteralPath $path).Path
}

function Get-TigerOcctVersion {
    # tiger/Version.toml holds flat `key = value` lines; this reads exactly those keys.
    $file = Join-Path $script:RepositoryRoot 'tiger/Version.toml'
    $values = @{}
    foreach ($line in Get-Content -LiteralPath $file -Encoding utf8) {
        if ($line -match '^\s*(#|$)') { continue }
        if ($line -notmatch '^\s*([a-z_]+)\s*=\s*(?:"([^"]*)"|(\d+))\s*$') { throw "Unreadable line in tiger/Version.toml: $line" }
        $values[$Matches[1]] = if ($Matches.ContainsKey(2)) { $Matches[2] } else { [int]$Matches[3] }
    }
    foreach ($key in 'upstream', 'upstream_tag', 'upstream_commit', 'revision') {
        if (-not $values.ContainsKey($key)) { throw "tiger/Version.toml does not declare '$key'." }
    }
    if ($values.upstream -notmatch '^\d+\.\d+\.\d+$') { throw "tiger/Version.toml: upstream '$($values.upstream)' is not MAJOR.MINOR.PATCH." }
    if ($values.upstream_commit -notmatch '^[0-9a-f]{40}$') { throw 'tiger/Version.toml: upstream_commit is not a 40-character commit.' }
    if ($values.revision -isnot [int] -or $values.revision -lt 1) { throw 'tiger/Version.toml: revision must be a positive integer.' }
    [pscustomobject]@{
        Upstream = $values.upstream
        UpstreamTag = $values.upstream_tag
        UpstreamCommit = $values.upstream_commit
        Revision = $values.revision
        Version = "$($values.upstream)-tiger.$($values.revision)"
    }
}

function Get-TigerOcctSourceState {
    $root = $script:RepositoryRoot
    $commit = (git -C $root rev-parse HEAD 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $commit) {
        # A source tree without Git (a TigerOCCT source archive) records the commit it was exported from.
        $file = Join-Path $root 'SOURCE_COMMIT'
        # Its first line is the commit; a second line "dirty" marks a working tree with uncommitted changes.
        if (Test-Path -LiteralPath $file) {
            $lines = @(Get-Content -LiteralPath $file | ForEach-Object Trim | Where-Object { $_ })
            return [pscustomobject]@{ Commit = $lines[0]; Dirty = ($lines -contains 'dirty'); Branch = $null }
        }
        return [pscustomobject]@{ Commit = $null; Dirty = $true; Branch = $null }
    }
    $status = git -C $root status --porcelain --untracked-files=normal 2>$null
    $branch = (git -C $root rev-parse --abbrev-ref HEAD 2>$null)
    [pscustomobject]@{ Commit = $commit.Trim(); Dirty = [bool]$status; Branch = $branch }
}

function Get-TigerOcctReleaseRun {
    # The release action's run, when this process runs in it: the workflow 'Release TigerOCCT'
    # started on main (tiger/docs/distribution.md, "Releases"). $null anywhere else.
    if ($env:GITHUB_ACTIONS -cne 'true' -or $env:GITHUB_WORKFLOW -cne 'Release TigerOCCT' -or $env:GITHUB_REF -cne 'refs/heads/main') { return $null }
    [pscustomobject]@{
        Url = "$env:GITHUB_SERVER_URL/$env:GITHUB_REPOSITORY/actions/runs/$env:GITHUB_RUN_ID"
        Commit = "$env:GITHUB_SHA".ToLowerInvariant()
        Attempt = "$env:GITHUB_RUN_ATTEMPT"
    }
}

function Get-TigerOcctBuildVersion {
    # The version a build from this tree identifies itself with: the release version only for the
    # release action's build of a clean tree of the commit it releases; every other build - a local
    # candidate from a clean tree included - carries the development form, so it can never pass for
    # a release.
    param([switch] $Release)
    $version = Get-TigerOcctVersion
    $state = Get-TigerOcctSourceState
    if ($Release) {
        if ($state.Dirty -or -not $state.Commit) { throw 'A release build needs a clean source tree.' }
        $run = Get-TigerOcctReleaseRun
        if (-not $run) { throw "Only the release action builds a release (tiger/docs/distribution.md); a local build is a development build ($($version.Version)+g<commit>)." }
        if ($run.Commit -cne $state.Commit.ToLowerInvariant()) { throw "The release action releases $($run.Commit), but this tree is $($state.Commit)." }
        return $version.Version
    }
    $suffix = if ($state.Commit) { 'g' + $state.Commit.Substring(0, 12) } else { 'gunknown' }
    if ($state.Dirty) { $suffix += '.dirty' }
    "$($version.Version)+$suffix"
}

function Get-TigerOcctTar {
    # Windows' own bsdtar (System32): a Git for Windows tar earlier on PATH reads "C:\..." as a remote
    # host. Elsewhere the system tar.
    if ($IsWindows) { Join-Path $env:SystemRoot 'System32/tar.exe' } else { 'tar' }
}

function Write-TigerOcctJson {
    param([Parameter(Mandatory)] $InputObject, [Parameter(Mandatory)] [string] $Path)
    $null = New-Item -ItemType Directory -Force -Path (Split-Path ([IO.Path]::GetFullPath($Path)) -Parent)
    $InputObject | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $Path -Encoding utf8NoBOM
}

function Get-TigerOcctSha256 {
    param([Parameter(Mandatory)] [string] $Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-TigerOcctProcess {
    <#
    .SYNOPSIS
        Runs a program with an exact argument vector - each argument passed as is, never re-split or
        re-quoted - and returns its exit code. With -LogPath, standard output and then standard error
        go to that file; otherwise to the console. With -TimeoutMinutes, the process tree is ended after
        it and 124 is returned. It applies no CPU limit: on Windows use Invoke-TigerOcctCommand.
    #>
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [string] $WorkingDirectory,
        [string] $LogPath,
        [double] $TimeoutMinutes = 0
    )
    $info = [Diagnostics.ProcessStartInfo]::new($FilePath)
    foreach ($argument in $ArgumentList) { if ($null -ne $argument) { $info.ArgumentList.Add([string]$argument) } }
    if ($WorkingDirectory) { $info.WorkingDirectory = $WorkingDirectory }
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = [bool]$LogPath
    $info.RedirectStandardError = [bool]$LogPath
    $process = [Diagnostics.Process]::Start($info)
    $streams = @()
    try {
        $copies = @()
        if ($LogPath) {
            $streams = @([IO.File]::Create($LogPath), [IO.File]::Create("$LogPath.stderr"))
            $copies = @($process.StandardOutput.BaseStream.CopyToAsync($streams[0]), $process.StandardError.BaseStream.CopyToAsync($streams[1]))
        }
        $limit = if ($TimeoutMinutes -gt 0) { [int][TimeSpan]::FromMinutes($TimeoutMinutes).TotalMilliseconds } else { -1 }
        if (-not $process.WaitForExit($limit)) {
            try { $process.Kill($true) } catch { }
            $process.WaitForExit()
            $code = 124
        } else {
            $process.WaitForExit()
            $code = $process.ExitCode
        }
        if ($copies) { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$copies) }
    } finally {
        foreach ($stream in $streams) { $stream.Dispose() }
        $process.Dispose()
    }
    if ($LogPath) {
        $errors = [IO.File]::ReadAllBytes("$LogPath.stderr")
        if ($errors.Length) { $log = [IO.File]::Open($LogPath, 'Append'); try { $log.Write($errors, 0, $errors.Length) } finally { $log.Dispose() } }
        Remove-Item -LiteralPath "$LogPath.stderr"
    }
    $code
}

function Invoke-TigerOcctCommand {
    <#
        Runs one external command to completion and returns its exit code. On Windows it runs under the
        shared CPU limit (Invoke-TigerOcctLimited.ps1) and its limiter result is written beside the
        log; on Linux it runs in the TigerLinuxLab guest, whose fixed processor count is the limit, with
        the same timeout. Output goes to -LogPath.
    #>
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string[]] $ArgumentList = @(),
        [Parameter(Mandatory)] [string] $LogPath,
        [Parameter(Mandatory)] [int] $TimeoutSeconds,
        [string] $WorkingDirectory = (Get-Location).Path,
        [hashtable] $Environment = @{}
    )
    $null = New-Item -ItemType Directory -Force -Path (Split-Path ([IO.Path]::GetFullPath($LogPath)) -Parent)
    $saved = @{}
    foreach ($key in $Environment.Keys) { $saved[$key] = [Environment]::GetEnvironmentVariable($key); [Environment]::SetEnvironmentVariable($key, $Environment[$key]) }
    try {
        if ($IsWindows) {
            $limiter = Join-Path $PSScriptRoot 'Invoke-TigerOcctLimited.ps1'
            $resultPath = [IO.Path]::ChangeExtension($LogPath, '.limits.json')
            & $limiter -FilePath $FilePath -ArgumentList $ArgumentList -WorkingDirectory $WorkingDirectory -TimeoutSeconds $TimeoutSeconds -LogPath $LogPath -ResultPath $resultPath
            return $LASTEXITCODE
        }
        # Linux: the guest's processors are the limit; coreutils `timeout` bounds the run.
        $timeout = (Get-Command timeout -CommandType Application | Select-Object -First 1).Source
        return Invoke-TigerOcctProcess -FilePath $timeout -ArgumentList (@('--kill-after=30', "$TimeoutSeconds", $FilePath) + @($ArgumentList)) `
            -WorkingDirectory $WorkingDirectory -LogPath $LogPath
    } finally {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
    }
}

Export-ModuleMember -Function Get-TigerOcctRoot, Get-TigerOcctPlatform, Get-TigerOcctWorkRoot, Get-TigerOcctVersion, Get-TigerOcctSourceState, Get-TigerOcctReleaseRun, Get-TigerOcctBuildVersion, Get-TigerOcctTar, Write-TigerOcctJson, Get-TigerOcctSha256, Invoke-TigerOcctProcess, Invoke-TigerOcctCommand
