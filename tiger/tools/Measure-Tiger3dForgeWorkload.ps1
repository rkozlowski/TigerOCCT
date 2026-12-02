#Requires -Version 7.2
<#
.SYNOPSIS
    Runs Tiger3dForge's example models against its own OCCT libraries and against a TigerOCCT
    package, and compares outcomes and timings. Never modifies the Tiger3dForge checkout.

.DESCRIPTION
    Copies the staged Tiger3dForge binaries (<Tiger3dForge>/dist/bin) and its examples into
    <work>/workload/<name>, twice: "reference" exactly as staged (Tiger3dForge's own OCCT build) and
    "tigerocct" with every OCCT library replaced by the TigerOCCT package's - the libraries Tiger3dForge
    loads are the only difference. It then runs `tiger-3d check` on every example model in both, under
    the shared CPU limit, -Repeat times each, alternating the variants to spread machine noise, and
    writes workload.json: per model, each variant's exit codes, first diagnostic line and median time.

    The examples are copied into the ignored work folder only; they are Tiger3dForge's, never committed
    here (tiger/docs/baseline.md).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Tiger3dForgeRoot,
    [string] $PackageDir,
    [string] $WorkRoot,
    [string] $Name,
    [ValidateRange(1, 20)] [int] $Repeat = 3,
    [ValidateRange(10, 3600)] [int] $ModelTimeoutSeconds = 600,
    [string] $Filter = '*',
    # Summarize an earlier run's folder again (its runs.json) instead of running.
    [string] $Resummarize,
    # Internal: the timing loop that runs inside the limit.
    [string] $RunnerPlan
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($RunnerPlan) {
    # Inside the limit: run the plan, time each run, write the results.
    $plan = Get-Content -LiteralPath $RunnerPlan -Raw | ConvertFrom-Json
    $results = foreach ($run in $plan.runs) {
        $psi = [Diagnostics.ProcessStartInfo]::new($run.exe)
        foreach ($a in $run.arguments) { $psi.ArgumentList.Add($a) }
        $psi.WorkingDirectory = $run.workingDirectory
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $p = [Diagnostics.Process]::Start($psi)
        $stdout = $p.StandardOutput.ReadToEndAsync(); $stderr = $p.StandardError.ReadToEndAsync()
        $timedOut = -not $p.WaitForExit($plan.modelTimeoutSeconds * 1000)
        if ($timedOut) { $p.Kill($true); $p.WaitForExit() }
        $watch.Stop()
        $err = $stderr.Result
        [ordered]@{
            variant = $run.variant; model = $run.model; iteration = $run.iteration
            exitCode = if ($timedOut) { 124 } else { $p.ExitCode }; timedOut = $timedOut
            seconds = [math]::Round($watch.Elapsed.TotalSeconds, 4)
            cpuSeconds = [math]::Round($p.TotalProcessorTime.TotalSeconds, 4)
            stdoutFirst = ($stdout.Result -split "`r?`n" | Where-Object { $_ } | Select-Object -First 1)
            stderrFirst = ($err -split "`r?`n" | Where-Object { $_ } | Select-Object -First 1)
            stderr = if ($err.Length -gt 4000) { $err.Substring(0, 4000) } else { $err }
        }
    }
    @($results) | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $plan.resultPath -Encoding utf8NoBOM
    exit 0
}

Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force
$work = Get-TigerOcctWorkRoot $WorkRoot
$platform = Get-TigerOcctPlatform
if (-not $IsWindows) { throw 'The Tiger3dForge workload runs on Windows, where Tiger3dForge stages its binaries.' }
$forgeBin = Join-Path $Tiger3dForgeRoot 'dist/bin'
if ($Resummarize) {
    $out = (Resolve-Path -LiteralPath $Resummarize).Path
    $Name = Split-Path $out -Leaf
} else {
    $forgeExamples = Join-Path $Tiger3dForgeRoot 'examples'
    foreach ($p in (Join-Path $forgeBin 'tiger-3d.exe'), $forgeExamples) { if (-not (Test-Path -LiteralPath $p)) { throw "$p is missing: stage Tiger3dForge first (its own build procedure)." } }
    if (-not $PackageDir) {
        $version = Get-TigerOcctBuildVersion
        $PackageDir = Join-Path $work "package-test/TigerOCCT-$version-$platform/TigerOCCT-$version-$platform"
        if (-not (Test-Path -LiteralPath $PackageDir)) { $PackageDir = Join-Path $work "packages/$version/TigerOCCT-$version-$platform" }
    }
    $packageBin = Join-Path $PackageDir 'bin'
    if (-not (Test-Path -LiteralPath (Join-Path $packageBin 'TKernel.dll'))) { throw "$packageBin holds no TigerOCCT libraries: give -PackageDir." }
    if (-not $Name) { $Name = Get-Date -Format 'yyyyMMdd-HHmmss' }
    $out = Join-Path $work "workload/$Name"
    if (Test-Path -LiteralPath $out) { throw "$out exists; choose another -Name." }

    # Two copies of the staged application; the second with TigerOCCT's libraries.
    $variants = [ordered]@{ reference = Join-Path $out 'reference'; tigerocct = Join-Path $out 'tigerocct' }
    foreach ($dir in $variants.Values) {
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $dir 'bin')
        Copy-Item -Path (Join-Path $forgeBin '*') -Destination (Join-Path $dir 'bin') -Recurse -Force
    }
    $occtDlls = Get-ChildItem -LiteralPath (Join-Path $variants.tigerocct 'bin') -Filter 'TK*.dll'
    $missing = @($occtDlls | Where-Object { -not (Test-Path -LiteralPath (Join-Path $packageBin $_.Name)) } | ForEach-Object Name)
    if ($missing) { throw "The package lacks OCCT libraries Tiger3dForge loads: $($missing -join ', ')." }
    foreach ($dll in $occtDlls) { Copy-Item -LiteralPath (Join-Path $packageBin $dll.Name) -Destination $dll.FullName -Force }
    $examples = Join-Path $out 'examples'
    Copy-Item -LiteralPath $forgeExamples -Destination $examples -Recurse
    [ordered]@{ package = $PackageDir } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out 'context.json') -Encoding utf8NoBOM

    $models = Get-ChildItem -LiteralPath $examples -Recurse -Filter '*.t3f' | Where-Object { $_.Name -like "$Filter.t3f" -or $_.BaseName -like $Filter } | Sort-Object FullName
    $runs = foreach ($i in 1..$Repeat) {
        foreach ($m in $models) {
            $relative = [IO.Path]::GetRelativePath($examples, $m.FullName).Replace('\', '/')
            # Alternate which variant goes first, so drift and caching do not favour one.
            $order = if (($i % 2) -eq 1) { 'reference', 'tigerocct' } else { 'tigerocct', 'reference' }
            foreach ($v in $order) {
                [ordered]@{ variant = $v; model = $relative; iteration = $i; exe = (Join-Path $variants[$v] 'bin/tiger-3d.exe'); arguments = @('check', $m.FullName); workingDirectory = $m.DirectoryName }
            }
        }
    }
    $planPath = Join-Path $out 'plan.json'
    $resultPath = Join-Path $out 'runs.json'
    [ordered]@{ modelTimeoutSeconds = $ModelTimeoutSeconds; resultPath = $resultPath; runs = @($runs) } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $planPath -Encoding utf8NoBOM
    Write-Host "== $(@($models).Count) models x 2 variants x $Repeat runs"
    $code = Invoke-TigerOcctCommand -FilePath pwsh -ArgumentList @('-NoLogo', '-NoProfile', '-File', $PSCommandPath, '-Tiger3dForgeRoot', $Tiger3dForgeRoot, '-RunnerPlan', $planPath) `
        -LogPath (Join-Path $out 'runner.log') -TimeoutSeconds ([math]::Min(86400, [math]::Max(600, @($runs).Count * $ModelTimeoutSeconds))) -WorkingDirectory $out
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $resultPath)) { throw "The workload runner failed (exit $code; log $(Join-Path $out 'runner.log'))." }
}
$variants = [ordered]@{ reference = Join-Path $out 'reference'; tigerocct = Join-Path $out 'tigerocct' }
$all = Get-Content -LiteralPath (Join-Path $out 'runs.json') -Raw | ConvertFrom-Json
$context = if (Test-Path -LiteralPath (Join-Path $out 'context.json')) { Get-Content -LiteralPath (Join-Path $out 'context.json') -Raw | ConvertFrom-Json } else { $null }
# The libraries each variant actually loaded, read from the copies the runs used.
$libraries = [ordered]@{}
foreach ($v in $variants.Keys) {
    $libraries[$v] = [ordered]@{ TKernel = (Get-Item (Join-Path $variants[$v] 'bin/TKernel.dll')).VersionInfo.ProductVersion; sha256 = [ordered]@{} }
    foreach ($dll in Get-ChildItem -LiteralPath (Join-Path $variants[$v] 'bin') -Filter 'TK*.dll' | Sort-Object Name) { $libraries[$v].sha256[$dll.Name] = Get-TigerOcctSha256 $dll.FullName }
}

function Get-Median([double[]] $Values) { $s = @($Values | Sort-Object); if ($s.Count % 2) { $s[[int][math]::Floor($s.Count / 2)] } else { ($s[$s.Count / 2 - 1] + $s[$s.Count / 2]) / 2 } }
$perModel = foreach ($group in $all | Group-Object model | Sort-Object Name) {
    $entry = [ordered]@{ model = $group.Name }
    foreach ($v in $variants.Keys) {
        $r = @($group.Group | Where-Object variant -eq $v)
        $codes = @($r | ForEach-Object exitCode | Sort-Object -Unique)
        $firstError = ($r | Where-Object { $_.stderrFirst } | Select-Object -First 1)
        $entry[$v] = [ordered]@{
            exitCodes = $codes
            medianSeconds = [math]::Round((Get-Median @($r | ForEach-Object seconds)), 4)
            minSeconds = [math]::Round((($r | ForEach-Object seconds | Measure-Object -Minimum).Minimum), 4)
            diagnostic = if ($firstError) { $firstError.stderrFirst } else { $null }
        }
    }
    $entry.sameOutcome = (($entry.reference.exitCodes -join ',') -eq ($entry.tigerocct.exitCodes -join ','))
    $entry.timeRatio = if ($entry.reference.medianSeconds -gt 0) { [math]::Round($entry.tigerocct.medianSeconds / $entry.reference.medianSeconds, 3) } else { $null }
    [pscustomobject]$entry
}
$differences = @($perModel | Where-Object { -not $_.sameOutcome })
$bothPass = @($perModel | Where-Object { $_.reference.exitCodes -join ',' -eq '0' -and $_.tigerocct.exitCodes -join ',' -eq '0' })
$ratios = @($bothPass | ForEach-Object timeRatio | Where-Object { $_ })
$geomean = if ($ratios) { [math]::Round([math]::Exp((($ratios | ForEach-Object { [math]::Log($_) }) | Measure-Object -Sum).Sum / $ratios.Count), 3) } else { $null }
$summary = [ordered]@{
    schemaVersion = 1
    name = $Name
    measuredAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    tiger3dForge = [ordered]@{ cli = (Get-Item (Join-Path $forgeBin 'tiger-3d.exe')).VersionInfo.ProductVersion; commit = (git -C $Tiger3dForgeRoot rev-parse HEAD 2>$null) }
    libraries = $libraries
    package = if ($context) { $context.package } else { $null }
    repeat = (@($all | ForEach-Object iteration) | Measure-Object -Maximum).Maximum
    models = @($all | ForEach-Object model | Sort-Object -Unique).Count
    host = [ordered]@{ os = [Runtime.InteropServices.RuntimeInformation]::OSDescription; processor = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim(); logicalProcessors = [Environment]::ProcessorCount }
    conditions = 'tiger-3d check, one model at a time, under the shared 50 % CPU limit on 8 logical processors at below-normal priority; variants alternated per iteration'
    outcomeDifferences = @($differences | ForEach-Object { [ordered]@{ model = $_.model; reference = $_.reference; tigerocct = $_.tigerocct } })
    bothSucceed = $bothPass.Count
    timeRatioGeometricMean = $geomean
    perModel = @($perModel)
}
Write-TigerOcctJson $summary (Join-Path $out 'workload.json')
Write-Host ("   {0} models; {1} succeed with both; {2} differ in outcome; time ratio tigerocct/reference (geometric mean over models both build) {3}" -f $summary.models, $bothPass.Count, $differences.Count, $geomean)
foreach ($d in $differences) {
    Write-Host ("   DIFFERENT {0}: reference exit {1}, tigerocct exit {2} {3}" -f $d.model, ($d.reference.exitCodes -join '/'), ($d.tigerocct.exitCodes -join '/'), $d.tigerocct.diagnostic)
}
Write-Host "   $(Join-Path $out 'workload.json')"
