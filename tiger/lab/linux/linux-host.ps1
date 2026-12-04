#Requires -Version 7.0
<#
.SYNOPSIS
    TigerLinuxLab host script for TigerOCCT's Linux build: runs on this machine while the Lab holds the guest.
.DESCRIPTION
    TigerLinuxLab gives the connection in TIGERLINUXLAB_* variables; Invoke-TigerOcctLinuxLab.ps1 gives
    the upload folder (source archive, pinned dependency archives, linux-guest.sh) and the run's
    options in TIGEROCCT_LAB_*. Installs the Draw harness's system packages as admin, runs
    linux-guest.sh as developer, and brings the results back to TIGERLINUXLAB_OUTPUT.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$out = $env:TIGERLINUXLAB_OUTPUT
$address = $env:TIGERLINUXLAB_ADDRESS
$work = '/home/developer/tigerocct-lab'

function Get-SshArgument([string] $Role) {
    $key = if ($Role -eq 'admin') { $env:TIGERLINUXLAB_ADMIN_KEYFILE } else { $env:TIGERLINUXLAB_DEVELOPER_KEYFILE }
    $user = if ($Role -eq 'admin') { $env:TIGERLINUXLAB_ADMIN_USER } else { $env:TIGERLINUXLAB_DEVELOPER_USER }
    @('-batch', '-agent', '-noshare', '-i', $key, '-P', $env:TIGERLINUXLAB_PORT, '-hostkey', $env:TIGERLINUXLAB_HOSTKEY, '-l', $user)
}
function Invoke-Guest([string] $Command, [string] $Role = 'developer') {
    $text = & $env:TIGERLINUXLAB_PLINK @('-ssh') @(Get-SshArgument $Role) $address $Command 2>&1
    [pscustomobject]@{ Code = $LASTEXITCODE; Output = (($text | ForEach-Object { "$_" }) -join "`n").TrimEnd() }
}
function Copy-ToGuest([string] $Local, [string] $Remote) {
    & $env:TIGERLINUXLAB_PSCP @(Get-SshArgument 'developer') $Local "${address}:$Remote" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "pscp to $Remote failed (exit $LASTEXITCODE)." }
}
function Copy-FromGuest([string] $Remote, [string] $Local) {
    & $env:TIGERLINUXLAB_PSCP @(Get-SshArgument 'developer') "${address}:$Remote" $Local | Out-Null
    $LASTEXITCODE -eq 0
}

# The Draw harness needs Tcl 8.6 and, with Xlib, the X11 and OpenGL headers; xvfb-run gives it a display.
$packages = 'tcl8.6-dev libx11-dev libgl-dev libegl-dev libglu1-mesa-dev xvfb xauth'
$apt = Invoke-Guest "sudo DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Use-Pty=0 -qq update && sudo DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Use-Pty=0 -qq install -y $packages && dpkg-query -W -f='`${Package} `${Version}\n' $packages" 'admin'
$apt.Output | Set-Content -LiteralPath (Join-Path $out 'apt.log') -Encoding utf8
if ($apt.Code -ne 0) { Write-Output "FAIL apt-get install ($($apt.Code))"; Write-Output $apt.Output; exit 1 }

$null = Invoke-Guest "rm -rf $work && mkdir -p $work/upload"
foreach ($file in Get-ChildItem -LiteralPath $env:TIGEROCCT_LAB_UPLOAD -File) { Copy-ToGuest $file.FullName "$work/upload/$($file.Name)" }
$mode = if ($env:TIGEROCCT_LAB_MODE) { $env:TIGEROCCT_LAB_MODE } else { 'build' }
$build = Invoke-Guest "bash $work/upload/linux-guest.sh $work '$($env:TIGEROCCT_LAB_VERSION)' $($env:TIGEROCCT_LAB_VERIFICATION) $($env:TIGEROCCT_LAB_DRAW_TIER) $mode"
$build.Output | Set-Content -LiteralPath (Join-Path $out 'summary.txt') -Encoding utf8
$null = Invoke-Guest "cd $work && tar -czf results.tgz --exclude='*.o' results 2>/dev/null"
$null = Copy-FromGuest "$work/results.tgz" (Join-Path $out 'results.tgz')
Write-Output $build.Output
exit $build.Code
