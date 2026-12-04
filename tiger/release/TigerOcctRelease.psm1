#Requires -Version 7.2
<#
    .SYNOPSIS
    TigerOCCT's release facts and the checks every release stage shares.

    .DESCRIPTION
    TigerAiCore's release model (docs/release-model.md) defines the lifecycle;
    tiger/docs/distribution.md ("Releases") describes it as TigerOCCT runs it.
    This module holds what TigerOCCT releases and how its stages prove each
    other: the version source (tiger/Version.toml), the release set and the
    kind of each file, the release-bound licence, the release notes, the
    closed release record (release-artifacts.json schema 1 and SHA256SUMS.txt,
    the schema TigerSetup, TigerMarkView and TigerQuery publish), the commit,
    ref and tag gates, the modification notices LGPL 2.1 section 2a requires,
    and the GitHub Release lookup.

    Its mechanics are TigerSetup's (eng/release/TigerSetupRelease.psm1), whose
    release workflow has run successfully; what differs is TigerOCCT's data.
    Every function runs the same way on a developer machine and on a GitHub
    Actions runner. GitHub is reached only through gh (GH_TOKEN in the
    workflow) and git; the tests replace gh with Set-TigerOcctReleaseGitHubCli.
#>

Set-StrictMode -Version Latest

$script:RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
Import-Module (Join-Path $script:RepositoryRoot 'tiger/tools/TigerOcct.psm1') -Force -Scope Local

$script:Facts = [pscustomobject][ordered]@{
    Product = 'TigerOCCT'
    Repository = 'rkozlowski/TigerOCCT'
    DefaultBranch = 'main'
    ReleaseWorkflowName = 'Release TigerOCCT'
    ReleaseWorkflowPath = '.github/workflows/release.yml'
    ReleaseEnvironment = 'release'
    TagPrefix = 'v'
    ReleaseNotesDirectory = '.github/release-notes'
    Platforms = @('windows-x64', 'linux-x64')
    # The release-bound licence: OCCT's licence and exception, as the release commit holds them.
    LicenseFiles = @('LICENSE_LGPL_21.txt', 'OCCT_LGPL_EXCEPTION.txt')
    # TigerOCCT's own files: not OCCT source, so they carry no modification notice.
    OwnPaths = @('tiger/', '.github/', 'AGENTS.md', 'CLAUDE.md', 'LESSONS_LEARNED.md', 'LicensingPolicy.toml')
}

$script:GitHubCli = $null

function Get-TigerOcctReleaseFacts { $script:Facts }

function Get-TigerOcctReleaseRepositoryRoot { $script:RepositoryRoot }

function Get-TigerOcctReleaseTag {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Version)
    "$($script:Facts.TagPrefix)$Version"
}

function Get-TigerOcctReleaseAsset {
    <#
        .SYNOPSIS
        The release set of a version, in record order: each file's name and
        kind (TigerAiCore release model, "The release record").
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Version)
    @(
        [pscustomobject]@{ name = "TigerOCCT-$Version-windows-x64.zip"; kind = 'LibraryPackage'; platform = 'windows-x64' }
        [pscustomobject]@{ name = "TigerOCCT-$Version-linux-x64.tar.gz"; kind = 'LibraryPackage'; platform = 'linux-x64' }
        [pscustomobject]@{ name = "TigerOCCT-$Version-source.tar.gz"; kind = 'SourcePackage'; platform = $null }
        [pscustomobject]@{ name = 'tigerocct-package-windows-x64.json'; kind = 'PackageMetadata'; platform = 'windows-x64' }
        [pscustomobject]@{ name = 'tigerocct-package-linux-x64.json'; kind = 'PackageMetadata'; platform = 'linux-x64' }
        [pscustomobject]@{ name = 'LICENSE_LGPL_21.txt'; kind = 'License'; platform = $null }
        [pscustomobject]@{ name = 'OCCT_LGPL_EXCEPTION.txt'; kind = 'License'; platform = $null }
    )
}

function Get-TigerOcctReleaseAssetName {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Version)
    @(Get-TigerOcctReleaseAsset -Version $Version | ForEach-Object name) + @('release-artifacts.json', 'SHA256SUMS.txt')
}

function Test-TigerOcctReleaseVersion {
    # A release version is <upstream MAJOR.MINOR.PATCH>-tiger.<revision>, without build metadata.
    [CmdletBinding()]
    param([AllowEmptyString()] [string] $Version)
    $Version -cmatch '^\d+\.\d+\.\d+-tiger\.[1-9]\d*$'
}

function New-TigerOcctReleaseCheck {
    <#
        .SYNOPSIS
        One gate result. PASS proceeds; BLOCKED means a human or external step
        has not happened yet (wait, then rerun); FAIL means the data is wrong;
        NOT RUN means the check could not run here, and its observation says
        where it runs instead. NOT RUN is never counted as PASS.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Id,
        [Parameter(Mandatory)] [ValidateSet('PASS', 'BLOCKED', 'FAIL', 'NOT RUN')] [string] $Status,
        [Parameter(Mandatory)] [string] $Observed,
        [string] $Remediation = ''
    )
    [pscustomobject][ordered]@{ id = $Id; status = $Status; observed = $Observed; remediation = $Remediation }
}

function Write-TigerOcctReleaseReport {
    <#
        .SYNOPSIS
        Prints a gate's checks, appends them to the workflow summary when there
        is one, and returns the exit code: 0 PASS, 2 BLOCKED, 1 FAIL. A gate
        whose other checks passed but which has NOT RUN checks reports
        "PASS, n NOT RUN" and exits 0: what did not run is named, not hidden.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Title,
        [Parameter(Mandatory)] [object[]] $Checks,
        [string[]] $Next = @(),
        [string] $StepSummaryPath = $env:GITHUB_STEP_SUMMARY
    )
    $status = if (@($Checks | Where-Object status -CEQ 'FAIL').Count) { 'FAIL' }
    elseif (@($Checks | Where-Object status -CEQ 'BLOCKED').Count) { 'BLOCKED' }
    else { 'PASS' }
    $notRun = @($Checks | Where-Object status -CEQ 'NOT RUN').Count
    $verdict = if ($status -ceq 'PASS' -and $notRun) { "PASS, $notRun NOT RUN" } else { $status }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("$Title - $verdict")
    foreach ($check in $Checks) {
        $lines.Add(('  {0,-8} {1}: {2}' -f $check.status, $check.id, $check.observed))
        if ($check.status -cne 'PASS' -and $check.remediation) { $lines.Add("           -> $($check.remediation)") }
    }
    if ($status -ceq 'PASS') { foreach ($line in $Next) { $lines.Add("  NEXT     $line") } }
    foreach ($line in $lines) { Write-Host $line }
    if (-not [string]::IsNullOrWhiteSpace($StepSummaryPath)) {
        $markdown = @("### $Title - $verdict", '', '```text') + $lines.ToArray() + @('```', '')
        $markdown | Out-File -LiteralPath $StepSummaryPath -Encoding utf8 -Append
    }
    switch ($status) { 'PASS' { 0 } 'BLOCKED' { 2 } default { 1 } }
}

function Get-TigerOcctFileSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-TigerOcctGit {
    <#
        .SYNOPSIS
        Runs git in the repository; returns ok, exitCode and trimmed output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string[]] $Arguments
    )
    $previous = $PSNativeCommandUseErrorActionPreference
    try {
        $PSNativeCommandUseErrorActionPreference = $false
        $output = & git -C $RepositoryRoot @Arguments 2>&1
        $code = $global:LASTEXITCODE
        $text = (@($output | ForEach-Object { "$_" }) -join "`n").Trim()
        [pscustomobject]@{ ok = ($code -eq 0); exitCode = $code; output = $text }
    }
    finally {
        $PSNativeCommandUseErrorActionPreference = $previous
        $global:LASTEXITCODE = 0
    }
}

function Set-TigerOcctReleaseGitHubCli {
    <#
        .SYNOPSIS
        Replaces gh for this session: a script block taking gh's arguments and
        returning its standard output, with $global:LASTEXITCODE set. Tests use
        it; $null restores the real gh.
    #>
    [CmdletBinding()]
    param([AllowNull()] [scriptblock] $Command)
    $script:GitHubCli = $Command
}

function Invoke-TigerOcctGitHubCli {
    <#
        .SYNOPSIS
        Runs gh with the given arguments. Returns ok, exitCode and output:
        standard output, with standard error added when gh failed.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string[]] $Arguments)
    $previous = $PSNativeCommandUseErrorActionPreference
    try {
        $PSNativeCommandUseErrorActionPreference = $false
        if ($null -ne $script:GitHubCli) {
            $output = & $script:GitHubCli @Arguments
        }
        else {
            if ($null -eq (Get-Command gh -CommandType Application -ErrorAction SilentlyContinue)) {
                return [pscustomobject]@{ ok = $false; exitCode = -1; output = 'gh is not installed.' }
            }
            $output = & gh @Arguments 2>&1
        }
        $code = $global:LASTEXITCODE
        [pscustomobject]@{ ok = ($code -eq 0); exitCode = $code; output = (@($output | ForEach-Object { "$_" }) -join "`n") }
    }
    finally {
        $PSNativeCommandUseErrorActionPreference = $previous
        $global:LASTEXITCODE = 0
    }
}

function Export-TigerOcctGitBlob {
    <#
        .SYNOPSIS
        Writes a Git blob's exact bytes to a file: git cat-file blob, with no
        text conversion on the way (a PowerShell pipeline, core.autocrlf or a
        checkout's line endings would apply one).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Object,
        [Parameter(Mandatory)] [string] $Destination
    )
    $start = [Diagnostics.ProcessStartInfo]::new('git')
    foreach ($argument in @('-C', $RepositoryRoot, 'cat-file', 'blob', $Object)) { $start.ArgumentList.Add($argument) }
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.UseShellExecute = $false
    if (Test-Path -LiteralPath $Destination) { throw "$Destination already exists." }
    $process = [Diagnostics.Process]::Start($start)
    $written = $false
    try {
        $errorText = $process.StandardError.ReadToEndAsync()
        $file = [IO.File]::Open($Destination, [IO.FileMode]::CreateNew)
        try { $process.StandardOutput.BaseStream.CopyTo($file) } finally { $file.Dispose() }
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) { throw "git cat-file blob $Object failed ($($process.ExitCode)): $($errorText.Result.Trim())" }
        $written = $true
    }
    finally {
        if (-not $written) {
            if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
            Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
        }
        $process.Dispose()
    }
}

function Copy-TigerOcctReleaseLicense {
    <#
        .SYNOPSIS
        Writes the release-bound licence files into a directory as the exact
        bytes the commit holds for them, and returns each with its SHA-256.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha
    )
    foreach ($name in $script:Facts.LicenseFiles) {
        $path = Join-Path $Directory $name
        Export-TigerOcctGitBlob -RepositoryRoot $RepositoryRoot -Object "$($CommitSha.ToLowerInvariant()):$name" -Destination $path
        [pscustomobject]@{ name = $name; kind = 'License'; sha256 = (Get-TigerOcctFileSha256 $path) }
    }
}

function Assert-TigerOcctReleaseLicense {
    <#
        .SYNOPSIS
        Proves a release directory's License files are the exact bytes the
        commit holds for them: the terms accepted with the release commit,
        unchanged by the pipeline.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha
    )
    $scratch = Join-Path ([IO.Path]::GetTempPath()) "tigerocct-license-$([guid]::NewGuid().ToString('N'))"
    $null = New-Item -ItemType Directory -Path $scratch
    try {
        foreach ($term in @(Copy-TigerOcctReleaseLicense -RepositoryRoot $RepositoryRoot -Directory $scratch -CommitSha $CommitSha)) {
            $path = Join-Path $Directory $term.name
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "The release set has no $($term.name), its License." }
            $actual = Get-TigerOcctFileSha256 $path
            if ($actual -cne $term.sha256) { throw "$($term.name) hashes to $actual, not $($term.sha256), the bytes commit $CommitSha holds." }
        }
    }
    finally { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}

function Write-TigerOcctReleaseRecord {
    <#
        .SYNOPSIS
        Closes a release directory: writes release-artifacts.json and
        SHA256SUMS.txt over exactly the release set, and returns the SHA-256 of
        release-artifacts.json. A directory holding anything else, or missing a
        file of the set, is refused, so the record always describes a closed set.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha
    )
    $assets = @(Get-TigerOcctReleaseAsset -Version $Version)
    $present = @(Get-ChildItem -LiteralPath $Directory -File | ForEach-Object Name)
    $missing = @($assets.name | Where-Object { $_ -cnotin $present })
    $extra = @($present | Where-Object { $_ -cnotin $assets.name })
    if ($missing.Count -or $extra.Count) {
        throw "The release directory is not the closed release set. Missing: $($missing -join ', '); unexpected: $($extra -join ', ')."
    }
    $artifacts = @(foreach ($asset in $assets) {
            $path = Join-Path $Directory $asset.name
            [ordered]@{ name = $asset.name; kind = $asset.kind; length = (Get-Item -LiteralPath $path).Length; sha256 = Get-TigerOcctFileSha256 $path }
        })
    $recordPath = Join-Path $Directory 'release-artifacts.json'
    [ordered]@{
        schemaVersion = 1
        releaseVersion = $Version
        sourceCommit = $CommitSha.ToLowerInvariant()
        generatedAtUtc = [DateTime]::UtcNow.ToString('o')
        artifacts = $artifacts
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $recordPath -Encoding utf8NoBOM
    @($artifacts | ForEach-Object { "$($_.sha256)  $($_.name)" }) | Set-Content -LiteralPath (Join-Path $Directory 'SHA256SUMS.txt') -Encoding utf8NoBOM
    Get-TigerOcctFileSha256 $recordPath
}

function Assert-TigerOcctReleaseRecord {
    <#
        .SYNOPSIS
        Proves a directory holds exactly the bytes its release record names, for
        the expected version and commit, and returns the record.

        .DESCRIPTION
        -ExpectedRecordSha256 is the transfer check: the job that writes the
        record carries its hash to every later stage, which repeats it, so a
        record changed in transit cannot vouch for itself.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Version,
        [ValidatePattern('^([0-9a-fA-F]{40})?$')] [string] $CommitSha = '',
        [ValidatePattern('^([0-9a-fA-F]{64})?$')] [string] $ExpectedRecordSha256 = ''
    )
    $recordPath = Join-Path $Directory 'release-artifacts.json'
    if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) { throw "$recordPath does not exist." }
    if ($ExpectedRecordSha256) {
        $actual = Get-TigerOcctFileSha256 $recordPath
        if ($actual -cne $ExpectedRecordSha256.ToLowerInvariant()) {
            throw "release-artifacts.json hashes to $actual, not the recorded $($ExpectedRecordSha256.ToLowerInvariant()); it changed in transit."
        }
    }
    $record = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json
    if ($record.schemaVersion -ne 1 -or [string] $record.releaseVersion -cne $Version) {
        throw "release-artifacts.json describes schema $($record.schemaVersion), version '$($record.releaseVersion)', not schema 1, version $Version."
    }
    if ([string] $record.sourceCommit -notmatch '^[0-9a-f]{40}$') { throw 'release-artifacts.json names no source commit.' }
    if ($CommitSha -and [string] $record.sourceCommit -cne $CommitSha.ToLowerInvariant()) {
        throw "release-artifacts.json names commit $($record.sourceCommit), not $($CommitSha.ToLowerInvariant())."
    }
    $entries = @($record.artifacts)
    $recorded = @($entries | ForEach-Object { "$($_.name)|$($_.kind)" })
    $expected = @(Get-TigerOcctReleaseAsset -Version $Version | ForEach-Object { "$($_.name)|$($_.kind)" })
    if (($recorded -join ';') -cne ($expected -join ';')) {
        throw "release-artifacts.json records [$($recorded -join ', ')], not the release set [$($expected -join ', ')]."
    }
    $present = @(Get-ChildItem -LiteralPath $Directory -File | ForEach-Object Name)
    $allowed = @(Get-TigerOcctReleaseAssetName -Version $Version)
    $missing = @($allowed | Where-Object { $_ -cnotin $present })
    $extra = @($present | Where-Object { $_ -cnotin $allowed })
    if ($missing.Count -or $extra.Count) {
        throw "The release directory is not the closed set. Missing: $($missing -join ', '); unexpected: $($extra -join ', ')."
    }
    foreach ($entry in $entries) {
        $path = Join-Path $Directory $entry.name
        if ((Get-Item -LiteralPath $path).Length -ne [long] $entry.length -or (Get-TigerOcctFileSha256 $path) -cne [string] $entry.sha256) {
            throw "$($entry.name) is not the bytes release-artifacts.json records."
        }
    }
    $sums = @($entries | ForEach-Object { "$($_.sha256)  $($_.name)" }) -join "`n"
    $actualSums = ((Get-Content -LiteralPath (Join-Path $Directory 'SHA256SUMS.txt') -Raw) -replace "`r`n", "`n").TrimEnd("`n")
    if ($actualSums -cne $sums) { throw 'SHA256SUMS.txt does not match release-artifacts.json.' }
    $record
}

function Assert-TigerOcctReleasePackages {
    <#
        .SYNOPSIS
        Proves the packages of a release set describe this release: each
        package's record, inside the archive and beside it (PackageMetadata),
        names the release version, release true, the release commit, a clean
        source and the release set's SourcePackage by name and SHA-256, and the
        platform it is for; and the records beside the packages are the bytes
        inside them. Returns the two records.

        .DESCRIPTION
        The record inside a Windows package is read from the zip; inside a Linux
        package from the tar.gz (tar is on every supported runner).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha,
        # A local rehearsal of development packages: release false and the development version.
        [switch] $Rehearsal
    )
    $sourceName = "TigerOCCT-$Version-source.tar.gz"
    $sourceSha256 = Get-TigerOcctFileSha256 (Join-Path $Directory $sourceName)
    $records = @{}
    foreach ($platform in $script:Facts.Platforms) {
        $metadataPath = Join-Path $Directory "tigerocct-package-$platform.json"
        $record = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
        $problems = @()
        if ([string] $record.product -cne 'TigerOCCT') { $problems += "product '$($record.product)'" }
        if ([string] $record.version -cne $Version) { $problems += "version '$($record.version)'" }
        if ([string] $record.platform -cne $platform) { $problems += "platform '$($record.platform)'" }
        if ([bool] $record.release -ne (-not $Rehearsal)) { $problems += "release $($record.release)" }
        if ([string] $record.source.commit -cne $CommitSha.ToLowerInvariant()) { $problems += "source commit '$($record.source.commit)'" }
        if ([bool] $record.source.dirty) { $problems += 'a dirty source' }
        if ([string] $record.source.archive -cne $sourceName) { $problems += "source archive '$($record.source.archive)'" }
        if ([string] $record.source.archiveSha256 -cne $sourceSha256) { $problems += "source archive SHA-256 $($record.source.archiveSha256), not the release set's $sourceSha256" }
        if (-not $Rehearsal -and -not ([string] $record.releaseRun)) { $problems += 'no release run' }
        if ($problems.Count) { throw "tigerocct-package-$platform.json does not describe this release: $($problems -join '; ')." }

        # The record inside the package is the same bytes as the one beside it.
        $baseName = "TigerOCCT-$Version-$platform"
        $archive = Join-Path $Directory $(if ($platform -eq 'windows-x64') { "$baseName.zip" } else { "$baseName.tar.gz" })
        $inner = "$baseName/tigerocct-package.json"
        $scratch = Join-Path ([IO.Path]::GetTempPath()) "tigerocct-record-$([guid]::NewGuid().ToString('N'))"
        $null = New-Item -ItemType Directory -Path $scratch
        try {
            if ($platform -eq 'windows-x64') {
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $zip = [IO.Compression.ZipFile]::OpenRead($archive)
                try {
                    $entry = $zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ceq $inner } | Select-Object -First 1
                    if (-not $entry) { throw "$archive holds no $inner." }
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $scratch 'inner.json'))
                }
                finally { $zip.Dispose() }
            }
            else {
                & (Get-TigerOcctTar) -xzf $archive -C $scratch $inner
                if ($LASTEXITCODE -ne 0) { throw "$archive holds no $inner." }
                Move-Item -LiteralPath (Join-Path $scratch $inner) -Destination (Join-Path $scratch 'inner.json')
            }
            if ((Get-TigerOcctFileSha256 (Join-Path $scratch 'inner.json')) -cne (Get-TigerOcctFileSha256 $metadataPath)) {
                throw "tigerocct-package-$platform.json is not the record inside $(Split-Path $archive -Leaf)."
            }
        }
        finally { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
        $records[$platform] = $record
    }
    $records
}

function Test-TigerOcctReleaseNotes {
    <#
        .SYNOPSIS
        Checks .github/release-notes/<version>.md, the release's checked-in
        notes. Returns a check. The notes' first heading names the product and
        the version, so a copied file cannot carry the previous release's title.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Version
    )
    $relative = "$($script:Facts.ReleaseNotesDirectory)/$Version.md"
    $path = Join-Path $RepositoryRoot $relative
    $repair = "Write ${relative}: a '# TigerOCCT $Version' heading and at least two '##' sections of real content."
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative does not exist." -Remediation $repair
    }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative starts with a byte-order mark." -Remediation 'Save it as UTF-8 without a BOM.'
    }
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    $firstHeading = [regex]::Match($text, '(?m)^#\s+(?<title>.+?)\s*$')
    if (-not $firstHeading.Success -or $firstHeading.Groups['title'].Value -cne "TigerOCCT $Version") {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative does not open with '# TigerOCCT $Version'." -Remediation $repair
    }
    $sections = [regex]::Matches($text, '(?m)^##\s+\S').Count
    $prose = ($text -replace '(?m)^\s*#.*$', '' -replace '\[([^\]]*)\]\([^)]*\)', '$1' -replace '\s+', ' ').Trim()
    if ($sections -lt 2 -or $prose.Length -lt 200) {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative has $sections sections and $($prose.Length) characters of prose." -Remediation $repair
    }
    $placeholder = [regex]::Match($text, '(?i)\b(TODO|TBD|FIXME|lorem ipsum)\b|<(describe|summari[sz]e|fill|add)[^>]*>|xxx+')
    if ($placeholder.Success) {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative still has placeholder text '$($placeholder.Value)'." -Remediation $repair
    }
    $leak = [regex]::Match($text, '(?i)[A-Z]:\\(Users|Projects)\\|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----')
    if ($leak.Success) {
        return New-TigerOcctReleaseCheck -Id 'notes' -Status FAIL -Observed "$relative contains a local path or a secret: '$($leak.Value)'." -Remediation 'Remove it.'
    }
    New-TigerOcctReleaseCheck -Id 'notes' -Status PASS -Observed "${relative}: $sections sections, $($prose.Length) characters."
}

function Test-TigerOcctWorkflowDefaultVersion {
    <#
        .SYNOPSIS
        The release workflow's version input defaults to the version the commit
        records, so its form opens prefilled with it. Returns a check.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Version
    )
    $path = Join-Path $RepositoryRoot $script:Facts.ReleaseWorkflowPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return New-TigerOcctReleaseCheck -Id 'workflow' -Status FAIL -Observed "$($script:Facts.ReleaseWorkflowPath) does not exist."
    }
    $match = [regex]::Match((Get-Content -LiteralPath $path -Raw), "(?m)^\s+default:\s*'(?<v>[^']*)'\s*$")
    if (-not $match.Success -or $match.Groups['v'].Value -cne $Version) {
        $found = if ($match.Success) { $match.Groups['v'].Value } else { 'none' }
        return New-TigerOcctReleaseCheck -Id 'workflow' -Status FAIL -Observed "The release workflow's version input defaults to '$found', not $Version." -Remediation "Set its default to '$Version'."
    }
    New-TigerOcctReleaseCheck -Id 'workflow' -Status PASS -Observed "The release workflow's version input defaults to $Version."
}

function Test-TigerOcctWorkflowRef {
    <#
        .SYNOPSIS
        The release workflow's branch check: a release runs only when the
        workflow was started on refs/heads/main. Returns a check.

        .DESCRIPTION
        Inside GitHub Actions the check always runs on GITHUB_REF, and a missing
        ref fails. Elsewhere it runs on -Ref when a caller simulates a run, and
        is otherwise NOT RUN: a maintainer's checkout has no invocation ref. The
        release environment's branch policy is the other, independent safeguard.
    #>
    [CmdletBinding()]
    param([AllowEmptyString()] [string] $Ref = '')
    $wanted = "refs/heads/$($script:Facts.DefaultBranch)"
    if ($env:GITHUB_ACTIONS -ceq 'true') {
        $actual = "$env:GITHUB_REF"
        if ($Ref -and $Ref -cne $actual) {
            return New-TigerOcctReleaseCheck -Id 'ref' -Status FAIL -Observed "The run names '$Ref', but GITHUB_REF is '$actual'."
        }
    }
    elseif ($Ref) { $actual = $Ref }
    else {
        return New-TigerOcctReleaseCheck -Id 'ref' -Status 'NOT RUN' -Observed "No workflow run here; the release workflow refuses any ref but $wanted."
    }
    if ([string]::IsNullOrWhiteSpace($actual)) {
        return New-TigerOcctReleaseCheck -Id 'ref' -Status FAIL -Observed 'The run names no ref (GITHUB_REF is empty).' -Remediation "Start the release workflow on $($script:Facts.DefaultBranch)."
    }
    if ($actual -cne $wanted) {
        return New-TigerOcctReleaseCheck -Id 'ref' -Status FAIL -Observed "The release workflow was started on $actual; a release runs only on $wanted." `
            -Remediation "Start '$($script:Facts.ReleaseWorkflowName)' on $($script:Facts.DefaultBranch), after the promotion."
    }
    New-TigerOcctReleaseCheck -Id 'ref' -Status PASS -Observed "The release workflow was started on $actual."
}

function Test-TigerOcctCommitOnMain {
    <#
        .SYNOPSIS
        Proves the commit is reachable from origin/main, after fetching it. The
        release follows the Architect's promotion; it is never inferred from a
        nearby commit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha
    )
    $branch = $script:Facts.DefaultBranch
    $null = Invoke-TigerOcctGit $RepositoryRoot @('fetch', '--quiet', 'origin', "+refs/heads/${branch}:refs/remotes/origin/${branch}")
    $tip = Invoke-TigerOcctGit $RepositoryRoot @('rev-parse', '--verify', '--quiet', "refs/remotes/origin/$branch")
    if (-not $tip.ok) {
        return New-TigerOcctReleaseCheck -Id 'commit/on-main' -Status BLOCKED -Observed "origin/$branch is unknown here." -Remediation "Fetch origin/$branch and rerun."
    }
    $ancestor = Invoke-TigerOcctGit $RepositoryRoot @('merge-base', '--is-ancestor', $CommitSha, $tip.output)
    if ($ancestor.ok) {
        return New-TigerOcctReleaseCheck -Id 'commit/on-main' -Status PASS -Observed "$CommitSha is reachable from origin/$branch ($($tip.output))."
    }
    New-TigerOcctReleaseCheck -Id 'commit/on-main' -Status BLOCKED -Observed "$CommitSha is not reachable from origin/$branch ($($tip.output))." -Remediation "Promote dev to $branch first."
}

function Test-TigerOcctModificationNotices {
    <#
        .SYNOPSIS
        LGPL 2.1 section 2a: every OCCT file the commit holds modified from the
        upstream release carries a prominent notice that TigerOCCT changed it,
        with a date. Returns a check.

        .DESCRIPTION
        Compares the commit with the upstream commit tiger/Version.toml names.
        TigerOCCT's own files (OwnPaths) and files TigerOCCT added are not OCCT
        files; a deleted file has nothing to carry a notice. Each modified file
        must hold a line "Modified by TigerOCCT on YYYY-MM-DD" whose date is the
        author date of a commit that changed the file since the upstream commit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{40}$')] [string] $CommitSha,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-f]{40}$')] [string] $UpstreamCommit
    )
    $diff = Invoke-TigerOcctGit $RepositoryRoot @('diff', '--name-status', '--no-renames', $UpstreamCommit, $CommitSha)
    if (-not $diff.ok) {
        return New-TigerOcctReleaseCheck -Id 'notices' -Status FAIL -Observed "Cannot compare with upstream $UpstreamCommit`: $($diff.output)" -Remediation 'Fetch the full history.'
    }
    $modified = @(foreach ($line in ($diff.output -split "`n" | Where-Object { $_ })) {
            $status, $path = $line -split "`t", 2
            if ($status -cne 'M') { continue }
            $own = $false
            foreach ($prefix in $script:Facts.OwnPaths) { if ($path -ceq $prefix -or ($prefix.EndsWith('/') -and $path.StartsWith($prefix))) { $own = $true } }
            if (-not $own) { $path }
        })
    $missing = [Collections.Generic.List[string]]::new()
    foreach ($path in $modified) {
        $blob = Invoke-TigerOcctGit $RepositoryRoot @('show', "${CommitSha}:$path")
        $dates = @([regex]::Matches($blob.output, 'Modified by TigerOCCT on (\d{4}-\d{2}-\d{2})') | ForEach-Object { $_.Groups[1].Value })
        $changed = @((Invoke-TigerOcctGit $RepositoryRoot @('log', '--format=%ad', '--date=short', "$UpstreamCommit..$CommitSha", '--', $path)).output -split "`n" | Where-Object { $_ })
        if (-not $dates.Count -or -not @($dates | Where-Object { $_ -cin $changed }).Count) { $missing.Add($path) }
    }
    if ($missing.Count) {
        return New-TigerOcctReleaseCheck -Id 'notices' -Status FAIL -Observed "$($missing.Count) of $($modified.Count) modified OCCT files carry no dated TigerOCCT notice: $(($missing | Select-Object -First 8) -join ', ')." `
            -Remediation "Add a line 'Modified by TigerOCCT on <date of the change>: <what>' to each, as a comment (tiger/docs/distribution.md)."
    }
    New-TigerOcctReleaseCheck -Id 'notices' -Status PASS -Observed "All $($modified.Count) OCCT files modified since upstream $($UpstreamCommit.Substring(0, 12)) carry a dated TigerOCCT notice."
}

function Get-TigerOcctRemoteTagCommit {
    <#
        .SYNOPSIS
        The commit a release tag names on origin, dereferencing an annotated tag,
        or $null when origin has no such tag. Plain git; no GitHub API.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Tag
    )
    $result = Invoke-TigerOcctGit $RepositoryRoot @('ls-remote', '--tags', 'origin', "refs/tags/$Tag", "refs/tags/$Tag^{}")
    if (-not $result.ok) { throw "Could not list origin's tags: $($result.output)" }
    $refs = @{}
    foreach ($line in ($result.output -split "`n" | Where-Object { $_ })) {
        $sha, $ref = $line -split "`t", 2
        $refs[$ref.Trim()] = $sha.Trim().ToLowerInvariant()
    }
    if ($refs.ContainsKey("refs/tags/$Tag^{}")) { return $refs["refs/tags/$Tag^{}"] }
    if ($refs.ContainsKey("refs/tags/$Tag")) { return $refs["refs/tags/$Tag"] }
    $null
}

function Get-TigerOcctRemoteTag {
    <#
        .SYNOPSIS
        Origin's release tag as it is: the commit it names, whether it is
        annotated, its tagger and its message; $null when origin has no such
        tag. Fetches into FETCH_HEAD only, so no local ref changes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Tag
    )
    if ($null -eq (Get-TigerOcctRemoteTagCommit -RepositoryRoot $RepositoryRoot -Tag $Tag)) { return $null }
    $fetched = Invoke-TigerOcctGit $RepositoryRoot @('fetch', '--quiet', '--no-tags', 'origin', "refs/tags/$Tag")
    if (-not $fetched.ok) { throw "Could not fetch origin's $Tag`: $($fetched.output)" }
    $object = (Invoke-TigerOcctGit $RepositoryRoot @('rev-parse', 'FETCH_HEAD')).output
    $commit = (Invoke-TigerOcctGit $RepositoryRoot @('rev-parse', "$object^{commit}")).output.ToLowerInvariant()
    $annotated = (Invoke-TigerOcctGit $RepositoryRoot @('cat-file', '-t', $object)).output -ceq 'tag'
    $tagger = ''
    $message = ''
    if ($annotated) {
        $text = (Invoke-TigerOcctGit $RepositoryRoot @('cat-file', '-p', $object)).output -replace "`r`n", "`n"
        $header, $body = $text -split "`n`n", 2
        $taggerLine = @($header -split "`n" | Where-Object { $_ -like 'tagger *' })
        if ($taggerLine.Count) { $tagger = ($taggerLine[0] -replace '^tagger\s+', '' -replace '\s*<.*$', '') }
        $message = if ($null -ne $body) { $body.Trim() } else { '' }
    }
    [pscustomobject][ordered]@{ tag = $Tag; commit = $commit; annotated = $annotated; tagger = $tagger; message = $message }
}

function Get-TigerOcctTagMessage {
    <#
        .SYNOPSIS
        The annotated release tag's message: the title, the SHA-256 of the
        release record the tag was made for, and the run that built it. The
        record cannot vouch for itself; the tag, made only by the release
        action and never moved, can.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Version,
        [Parameter(Mandatory)] [ValidatePattern('^[0-9a-fA-F]{64}$')] [string] $RecordSha256,
        [string] $RunUrl = ''
    )
    $lines = @("$($script:Facts.Product) $Version", '', "release-artifacts.json sha256 $($RecordSha256.ToLowerInvariant())")
    if ($RunUrl) { $lines += "built by $RunUrl" }
    $lines -join "`n"
}

function Get-TigerOcctGitHubRelease {
    <#
        .SYNOPSIS
        The GitHub Release for a tag, draft or published, or $null. GitHub's
        by-tag endpoint does not return drafts, so this lists the releases and
        selects by tag name; drafts are visible only with push access.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Tag)
    $result = Invoke-TigerOcctGitHubCli @('api', "repos/$($script:Facts.Repository)/releases?per_page=100")
    if (-not $result.ok) { throw "Could not list the GitHub Releases: $($result.output)" }
    $matching = @($result.output | ConvertFrom-Json | Where-Object { [string] $_.tag_name -ceq $Tag })
    if ($matching.Count -gt 1) { throw "More than one GitHub Release names tag $Tag." }
    if ($matching.Count -eq 0) { return $null }
    $matching[0]
}

function Assert-TigerOcctReleaseProvenance {
    <#
        .SYNOPSIS
        Proves a retrieved release set is the one the release action built and
        tagged, and returns its record: the directory holds exactly the bytes
        its record names, and origin's v<version> is an annotated tag by
        github-actions[bot] at the record's commit whose message names this
        record's SHA-256.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $RepositoryRoot,
        [Parameter(Mandatory)] [string] $Directory,
        [Parameter(Mandatory)] [string] $Version
    )
    $record = Assert-TigerOcctReleaseRecord -Directory $Directory -Version $Version
    $recordSha256 = Get-TigerOcctFileSha256 (Join-Path $Directory 'release-artifacts.json')
    $tagName = Get-TigerOcctReleaseTag -Version $Version
    $tag = Get-TigerOcctRemoteTag -RepositoryRoot $RepositoryRoot -Tag $tagName
    if ($null -eq $tag) { throw "origin has no tag $tagName." }
    if (-not $tag.annotated -or $tag.tagger -cne 'github-actions[bot]') {
        throw "origin's $tagName is not the release action's annotated tag (annotated: $($tag.annotated), tagger: '$($tag.tagger)')."
    }
    if ($tag.commit -cne [string] $record.sourceCommit) {
        throw "release-artifacts.json names $($record.sourceCommit); origin's $tagName names $($tag.commit)."
    }
    if ($tag.message -notmatch "(?m)^release-artifacts\.json sha256 $recordSha256$") {
        throw "origin's $tagName was made for another release record; this one hashes to $recordSha256."
    }
    $record
}

Export-ModuleMember -Function *-TigerOcct*
