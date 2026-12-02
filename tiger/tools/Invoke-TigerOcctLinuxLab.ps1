#Requires -Version 7.2
<#
.SYNOPSIS
    Builds, tests and packages TigerOCCT for Linux x64 in a TigerLinuxLab guest.

.DESCRIPTION
    Exports this tree's source (Export-TigerOcctSource.ps1) and runs TigerLinuxLab's job entry point
    with tiger/lab/linux/linux-host.ps1 on the TigerLinuxLab-Ubuntu26-Gui baseline (Ubuntu 26.04: GCC,
    CMake, Ninja, PowerShell 7, Mesa, Xvfb). In one lease, the host script installs the Draw harness's
    system packages as admin (Tcl 8.6 and X11/OpenGL headers: the baseline lacks them, and the lease
    starts from the baseline every time) and then, as developer, runs the same tiger/tools scripts
    Windows uses:

    - Build-TigerOcct.ps1 -BuildProfile package, New-TigerOcctPackage.ps1, Test-TigerOcctPackage.ps1;
    - with -Verification: Build-TigerOcct.ps1 -BuildProfile verification and Test-TigerOcct.ps1 -Tier
      <DrawTier> (GTest and Draw under a virtual X display).

    The pinned dependency archives already in <work>/downloads are uploaded, so the guest downloads
    nothing. The guest's results, logs and the package come back to <work>/lab/linux/<run>/.

    The guest has 4 virtual processors - a quarter of this machine - which is its CPU limit. Run it
    only while no heavy Windows build or test runs (tiger/docs/build.md, "Execution limits").
#>
[CmdletBinding()]
param(
    [switch] $Verification,
    [ValidateSet('none', 'smoke', 'standard', 'full')] [string] $DrawTier = 'smoke',
    [string] $WorkRoot,
    [string] $Name,
    [ValidateRange(30, 1440)] [int] $TimeoutMinutes = 480,
    [string] $LabRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

function Resolve-LabRoot([string] $Override) {
    if ($Override) { return (Resolve-Path -LiteralPath $Override).Path }
    if (-not $env:TigerAiCoreConfig) { throw 'TigerAiCoreConfig is not set; pass -LabRoot to locate TigerLinuxLab explicitly.' }
    $core = (Get-Content -LiteralPath $env:TigerAiCoreConfig -Encoding utf8 | Where-Object { $_ -match '^\s*core\s*=' } | Select-Object -First 1) -replace '^\s*core\s*=\s*"(.+)"\s*$', '$1' -replace '\\\\', '\'
    $resolved = & pwsh -NoLogo -NoProfile -NonInteractive -File (Join-Path $core 'tools\Resolve-TigerAiCoreResource.ps1') -Lab TigerLinuxLab -Json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $resolved.PathExists) { throw 'TigerLinuxLab is not registered in the TigerAiCore configuration.' }
    $resolved.Path
}

$work = Get-TigerOcctWorkRoot $WorkRoot
$labRoot = Resolve-LabRoot $LabRoot
if (-not $Name) { $Name = Get-Date -Format 'yyyyMMdd-HHmmss' }
$out = Join-Path $work "lab/linux/$Name"
if (Test-Path -LiteralPath $out) { throw "$out exists; choose another -Name." }
$upload = Join-Path $out 'upload'
$null = New-Item -ItemType Directory -Force -Path $upload

$version = Get-TigerOcctBuildVersion
& (Join-Path $PSScriptRoot 'Export-TigerOcctSource.ps1') -Destination (Join-Path $upload 'source.tar.gz') -Version $version
$manifest = Get-Content -LiteralPath (Join-Path (Get-TigerOcctRoot) 'tiger/dependencies.json') -Raw | ConvertFrom-Json
foreach ($dep in $manifest.dependencies | Where-Object { 'linux' -in $_.platforms }) {
    if (-not $Verification -and $dep.id -ne 'occt-dataset') { continue }
    $file = Join-Path $work "downloads/$($dep.file)"
    if (Test-Path -LiteralPath $file) { Copy-Item -LiteralPath $file -Destination $upload }
}
Copy-Item -LiteralPath (Join-Path (Get-TigerOcctRoot) 'tiger/lab/linux/linux-guest.sh') -Destination $upload

$env:TIGEROCCT_LAB_UPLOAD = $upload
$env:TIGEROCCT_LAB_VERIFICATION = if ($Verification) { '1' } else { '0' }
$env:TIGEROCCT_LAB_DRAW_TIER = $DrawTier
$env:TIGEROCCT_LAB_VERSION = $version
$resultPath = Join-Path $out 'lab-result.json'
$arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', (Join-Path $labRoot 'Invoke-TigerLinuxLabJob.ps1'),
    '-Baseline', 'TigerLinuxLab-Ubuntu26-Gui', '-User', 'developer', '-Name', "tigerocct-$Name",
    '-HostScript', (Join-Path (Get-TigerOcctRoot) 'tiger/lab/linux/linux-host.ps1'), '-TimeoutMinutes', $TimeoutMinutes,
    '-OutputRoot', (Join-Path $out 'artifacts'), '-ResultPath', $resultPath)
Write-Host "== TigerLinuxLab job tigerocct-$Name ($version; verification: $([bool]$Verification), Draw tier $DrawTier)"
$process = Start-Process -FilePath 'pwsh' -ArgumentList $arguments -NoNewWindow -PassThru
if (-not $process.WaitForExit([int][TimeSpan]::FromMinutes($TimeoutMinutes + 30).TotalMilliseconds)) {
    try { $process.Kill($true) } catch { }
    Write-Host 'FAIL  the Lab did not return in time.'
    exit 1
}
Write-Host "Lab exit code: $($process.ExitCode) (0 OK, 1 failed, 2 BUSY/UNAVAILABLE, 3 TIMEOUT)"
if (-not (Test-Path -LiteralPath $resultPath)) { Write-Host 'FAIL  the Lab wrote no result.'; exit 1 }
$result = Get-Content -LiteralPath $resultPath -Raw -Encoding utf8 | ConvertFrom-Json
Write-Host "Status: $($result.status)  $($result.message)"
Write-Host "Output: $($result.outputPath)"
if ($result.outputPath -and (Test-Path -LiteralPath (Join-Path $result.outputPath 'summary.txt'))) { Get-Content -LiteralPath (Join-Path $result.outputPath 'summary.txt') }
if ($process.ExitCode -ne 0 -or $result.status -ne 'OK') { exit 1 }
exit 0
