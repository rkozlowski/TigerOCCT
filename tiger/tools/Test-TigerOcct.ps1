#Requires -Version 7.2
<#
.SYNOPSIS
    Runs OCCT's own regression coverage - the GTest suite and the Draw test grid - against the
    verification installation, and writes one JSON summary.

.DESCRIPTION
    tiger/docs/build.md ("Testing") owns the tiers and how to read the results. In short:

    - gtest: every OpenCascadeGTest test.
    - Draw tiers (upstream's tests/ scripts with the pinned upstream dataset):
      smoke     the fillet, chamfer and related groups Tiger3dForge exercises most directly;
      standard  smoke plus the modelling-algorithm groups and bugs/modalg_*;
      full      the whole test grid.
    No case is excluded, skipped or re-baselined. Every FAILED case is listed in the summary.

    -Baseline names an earlier summary.json: the run then also reports which failures are new
    and which recorded failures no longer occur, and its exit code is 1 only for new failures.
    Without -Baseline any failure exits 1.

    Windows runs each suite under the shared CPU limit (Invoke-TigerOcctLimited.ps1); Draw runs
    -Parallel worker processes (default 8, the limit's processor count).
#>
[CmdletBinding()]
param(
    [ValidateSet('none', 'smoke', 'standard', 'full')] [string] $Tier = 'smoke',
    [switch] $SkipGTest,
    [string] $Baseline,
    [string] $WorkRoot,
    [string] $InstallDir,
    [string] $Name,
    [ValidateRange(1, 64)] [int] $Parallel = 8,
    [ValidateRange(10, 2880)] [int] $TimeoutMinutes = 720
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
$work = Get-TigerOcctWorkRoot $WorkRoot
$platform = Get-TigerOcctPlatform
if (-not $InstallDir) { $InstallDir = Join-Path $work "install/verification-$platform" }
$InstallDir = (Resolve-Path -LiteralPath $InstallDir).Path
$exe = if ($IsWindows) { '.exe' } else { '' }
$bin = Join-Path $InstallDir 'bin'
$draw = Join-Path $bin "DRAWEXE$exe"
$gtest = Join-Path $bin "OpenCascadeGTest$exe"
$envScript = Join-Path $bin $(if ($IsWindows) { 'env.bat' } else { 'env.sh' })
foreach ($required in $draw, $envScript) {
    if (-not (Test-Path -LiteralPath $required)) { throw "$required is missing: build the verification profile first (Build-TigerOcct.ps1 -BuildProfile verification)." }
}
$data = (& (Join-Path $PSScriptRoot 'Initialize-TigerOcctDependencies.ps1') -Id occt-dataset -WorkRoot $work -PassThru)['occt-dataset']
if (-not $Name) { $Name = "$Tier-$platform-$(Get-Date -Format 'yyyyMMdd-HHmmss')" }
$out = Join-Path $work "results/$Name"
if (Test-Path -LiteralPath $out) { throw "$out exists; choose another -Name." }
$null = New-Item -ItemType Directory -Force -Path $out
$timeout = $TimeoutMinutes * 60

# Draw selections: one testgrid call each, "<groups> [<grids>]".
$smoke = @('blend,fillet2d,chamfer,evolved,helix,draft')
$standard = $smoke + @('offset,boolean,pipe,prism,thrusection,sewing,heal,mesh,feat,mkface,hlr,lowalgos,geometry', 'bugs modalg_*')
$selections = switch ($Tier) { 'none' { @() } 'smoke' { $smoke } 'standard' { $standard } 'full' { @('*') } }

function Invoke-InEnvironment([string] $Step, [string] $CommandLine) {
    # Runs one command after upstream's own environment script, under the limit.
    $log = Join-Path $out "$Step.log"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if ($IsWindows) {
        $wrapper = Join-Path $out "$Step.cmd"
        # Upstream's env.bat derives CASROOT from its own folder, which the Unix layout puts in bin/,
        # so its custom script would point every path at bin/share/... and bin/bin. CASROOT is set to
        # the installation first, and the configuration's custom script (custom_<vc>_<arch>.bat, which
        # env.bat then cannot find) is run with the compiler and bitness it was generated for.
        $custom = Get-ChildItem -LiteralPath $bin -Filter 'custom_*_*.bat' | Select-Object -First 1
        if (-not $custom -or $custom.BaseName -notmatch '^custom_([^_]+)_(\d+)$') { throw "No custom_<vc>_<arch>.bat in $bin." }
        $vc = $Matches[1]; $arch = $Matches[2]
        # The custom script's third-party paths are relative to THIRDPARTY_DIR, which env.bat defaults.
        $thirdParty = (Select-String -LiteralPath $envScript -Pattern 'set "THIRDPARTY_DIR=([^"]*)"' | Select-Object -First 1).Matches[0].Groups[1].Value
        @(
            '@echo off'
            "set `"CASROOT=$InstallDir`""
            "set `"THIRDPARTY_DIR=$thirdParty`""
            "set `"VCVER=$vc`""
            "set `"ARCH=$arch`""
            "call `"$($custom.FullName)`" >nul"
            "call `"$envScript`" >nul"
            "set `"CSF_TestScriptsPath=$(Join-Path $root 'tests')`""
            "set `"CSF_TestDataPath=$data`""
            "cd /d `"$out`""
            $CommandLine
            'exit /b %ERRORLEVEL%'
        ) | Set-Content -LiteralPath $wrapper -Encoding ascii
        $code = Invoke-TigerOcctCommand -FilePath $wrapper -LogPath $log -TimeoutSeconds $timeout -WorkingDirectory $out
    } else {
        $wrapper = Join-Path $out "$Step.sh"
        @(
            '#!/bin/bash'
            "source '$envScript' >/dev/null"
            "export CSF_TestScriptsPath='$(Join-Path $root 'tests')'"
            "export CSF_TestDataPath='$data'"
            "cd '$out'"
            $CommandLine
        ) | Set-Content -LiteralPath $wrapper -Encoding utf8NoBOM
        $code = Invoke-TigerOcctCommand -FilePath bash -ArgumentList @($wrapper) -LogPath $log -TimeoutSeconds $timeout -WorkingDirectory $out
    }
    $limits = [IO.Path]::ChangeExtension($log, '.limits.json')
    # Windows: the limiter's record. Linux has no limiter record (the guest's processors are the limit), only the time.
    $measured = if (Test-Path -LiteralPath $limits) { Get-Content -LiteralPath $limits -Raw | ConvertFrom-Json } else {
        [pscustomobject]@{ elapsedSeconds = [math]::Round($clock.Elapsed.TotalSeconds, 1); cpuSeconds = $null; averageMachineShare = $null; peakMachineShare = $null }
    }
    [pscustomobject]@{ ExitCode = $code; Log = $log; Limits = $measured }
}

$summary = [ordered]@{
    schemaVersion = 1
    name = $Name
    tier = $Tier
    platform = $platform
    startedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    install = $InstallDir
    build = if (Test-Path -LiteralPath (Join-Path $InstallDir 'tigerocct-build.json')) { Get-Content -LiteralPath (Join-Path $InstallDir 'tigerocct-build.json') -Raw | ConvertFrom-Json | Select-Object version, source, upstream, toolchain } else { $null }
    dataset = 'opencascade-dataset-7.9.0'
    parallel = $Parallel
    host = [ordered]@{ os = [Runtime.InteropServices.RuntimeInformation]::OSDescription; logicalProcessors = [Environment]::ProcessorCount }
    gtest = $null
    draw = $null
}

if (-not $SkipGTest) {
    if (-not (Test-Path -LiteralPath $gtest)) { throw "$gtest is missing: the verification profile installs it." }
    Write-Host '== gtest'
    $xml = Join-Path $out 'gtest.xml'
    $run = Invoke-InEnvironment 'gtest' "`"$gtest`" --gtest_output=xml:`"$xml`""
    $g = [ordered]@{ exitCode = $run.ExitCode; tests = $null; failures = $null; disabled = $null; skipped = 0; failed = @(); elapsedSeconds = $run.Limits.elapsedSeconds; cpuSeconds = $run.Limits.cpuSeconds; log = $run.Log }
    if (Test-Path -LiteralPath $xml) {
        [xml] $doc = Get-Content -LiteralPath $xml -Raw
        $suites = $doc.testsuites
        $g.tests = [int]$suites.tests; $g.failures = [int]$suites.failures + [int]$suites.errors; $g.disabled = [int]$suites.disabled
        $g.failed = @($doc.SelectNodes('//testcase[failure or error]') | ForEach-Object { "$($_.classname).$($_.name)" })
        $g.skipped = @($doc.SelectNodes('//testcase[skipped]')).Count
    } else {
        $g.failed = @('<no XML report: the runner did not finish>')
    }
    $summary.gtest = $g
    Write-Host ("   {0} tests, {1} failed, {2} disabled, {3} skipped, exit {4}" -f $g.tests, $g.failures, $g.disabled, $g.skipped, $g.exitCode)
}

$ran = [Collections.Generic.HashSet[string]]::new()   # the Draw cases this run executed
if ($selections) {
    Write-Host "== draw $Tier"
    $script = Join-Path $out 'draw.tcl'
    $lines = @()
    $i = 0
    foreach ($selection in $selections) {
        $i++
        $lines += "testgrid $selection -parallel $Parallel -refresh 60 -outdir `"$((Join-Path $out "draw-$i").Replace('\', '/'))`""
    }
    $lines += 'exit'
    $lines | Set-Content -LiteralPath $script -Encoding ascii
    $run = Invoke-InEnvironment 'draw' "`"$draw`" -v -f `"$script`""
    $statuses = [ordered]@{}
    $failed = [Collections.Generic.List[string]]::new()
    $cases = 0
    foreach ($log in Get-ChildItem -Path $out -Filter tests.log -Recurse) {
        foreach ($line in Get-Content -LiteralPath $log.FullName) {
            if ($line -notmatch '^CASE (\S+ \S+ \S+): (\S+)') { continue }
            $cases++
            $status = $Matches[2]
            if ($status -ne 'SKIPPED') { $null = $ran.Add("draw $($Matches[1])") }
            $statuses[$status] = 1 + $(if ($statuses.Contains($status)) { $statuses[$status] } else { 0 })
            if ($status -eq 'FAILED') { $failed.Add($Matches[1]) }
        }
    }
    $summary.draw = [ordered]@{
        exitCode = $run.ExitCode; selections = $selections; cases = $cases; statuses = $statuses; failed = @($failed | Sort-Object)
        elapsedSeconds = $run.Limits.elapsedSeconds; cpuSeconds = $run.Limits.cpuSeconds
        averageMachineShare = $run.Limits.averageMachineShare; peakMachineShare = $run.Limits.peakMachineShare; log = $run.Log
    }
    Write-Host ("   {0} cases: {1}; exit {2}" -f $cases, (($statuses.Keys | ForEach-Object { "$_ $($statuses[$_])" }) -join ', '), $run.ExitCode)
}

# Compare with a recorded baseline, and decide.
$allFailed = @()
if ($summary.gtest) { $allFailed += @($summary.gtest.failed | ForEach-Object { "gtest $_" }) }
if ($summary.draw) { $allFailed += @($summary.draw.failed | ForEach-Object { "draw $_" }) }
$problems = @()
if ($summary.gtest -and ($summary.gtest.exitCode -notin 0, 1 -or $null -eq $summary.gtest.tests)) { $problems += "the GTest runner did not complete (exit $($summary.gtest.exitCode))" }
if ($summary.draw -and ($summary.draw.exitCode -ne 0 -or $summary.draw.cases -eq 0)) { $problems += "the Draw run did not complete (exit $($summary.draw.exitCode), $($summary.draw.cases) cases)" }
if ($Baseline) {
    $base = Get-Content -LiteralPath $Baseline -Raw | ConvertFrom-Json
    $known = @($base.failedAll)
    # A known failure is resolved only if this run ran that case: a smaller tier says nothing about the rest.
    $inScope = { param($id) if ($id -like 'gtest *') { [bool]$summary.gtest } else { $ran.Contains($id) } }
    $summary.baseline = [ordered]@{
        path = (Resolve-Path -LiteralPath $Baseline).Path
        new = @($allFailed | Where-Object { $_ -notin $known })
        resolved = @($known | Where-Object { $_ -notin $allFailed -and (& $inScope $_) })
    }
    $gateFailures = $summary.baseline.new
} else {
    $gateFailures = $allFailed
}
$summary.failedAll = $allFailed
$summary.problems = $problems
$summary.finishedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
$summary.result = if ($problems -or $gateFailures) { 'FAIL' } else { 'PASS' }
Write-TigerOcctJson $summary (Join-Path $out 'summary.json')
foreach ($f in $allFailed) { Write-Host "   FAILED $f" }
foreach ($p in $problems) { Write-Host "   PROBLEM $p" }
if ($Baseline) { Write-Host ("   against baseline: {0} new, {1} no longer failing" -f @($summary.baseline.new).Count, @($summary.baseline.resolved).Count) }
Write-Host "$($summary.result)  $(Join-Path $out 'summary.json')"
exit $(if ($summary.result -eq 'PASS') { 0 } else { 1 })
