#Requires -Version 7.2
<#
.SYNOPSIS
    Prepares the pinned third-party material a TigerOCCT build or test run needs.

.DESCRIPTION
    Reads tiger/dependencies.json and, for each requested dependency of this platform, downloads the
    archive into <work>/downloads when it is absent, verifies its SHA-256 every time, and extracts
    the declared folder into <work>/deps once. An archive with another hash is refused and never
    extracted. An offline machine can place the exact archives in <work>/downloads beforehand.

    Prints one line per dependency and returns, with -PassThru, a map of id to extracted path.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string[]] $Id,
    [string] $WorkRoot,
    [switch] $PassThru
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$work = Get-TigerOcctWorkRoot $WorkRoot
$downloads = Join-Path $work 'downloads'
$deps = Join-Path $work 'deps'
$null = New-Item -ItemType Directory -Force -Path $downloads, $deps
$manifest = Get-Content -LiteralPath (Join-Path (Get-TigerOcctRoot) 'tiger/dependencies.json') -Raw | ConvertFrom-Json
$platform = if ($IsWindows) { 'windows' } else { 'linux' }
$paths = [ordered]@{}
# `pwsh -File` hands a list over as one comma-separated string.
$Id = @($Id | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ })

foreach ($wanted in $Id) {
    $dep = $manifest.dependencies | Where-Object id -eq $wanted
    if (-not $dep) { throw "tiger/dependencies.json declares no dependency '$wanted'." }
    if ($platform -notin $dep.platforms) { throw "Dependency '$wanted' is not used on $platform." }
    $archive = Join-Path $downloads $dep.file
    if (-not (Test-Path -LiteralPath $archive)) {
        Write-Host "download  $($dep.id) $($dep.version)  $($dep.url)"
        $partial = "$archive.partial"
        Invoke-WebRequest -Uri $dep.url -OutFile $partial
        Move-Item -LiteralPath $partial -Destination $archive -Force
    }
    $hash = Get-TigerOcctSha256 $archive
    if ($hash -ne $dep.sha256) { throw "SHA-256 mismatch for $($dep.file): expected $($dep.sha256), found $hash. The archive is not used; remove it to download again." }
    $target = Join-Path $deps $dep.extract
    $stamp = Join-Path $target '.tigerocct-extracted'
    if (-not (Test-Path -LiteralPath $stamp) -or (Get-Content -LiteralPath $stamp -Raw).Trim() -ne $hash) {
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        $staging = Join-Path $deps ".staging-$($dep.id)"
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
        $null = New-Item -ItemType Directory -Path $staging
        switch ($dep.id) {
            'occt-3rdparty-vc14-64' {
                # The release asset wraps one zip; only the Tcl/Tk folder of the inner bundle is needed.
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $outer = [IO.Compression.ZipFile]::OpenRead($archive)
                try {
                    $innerPath = Join-Path $staging 'inner.zip'
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($outer.Entries[0], $innerPath, $true)
                } finally { $outer.Dispose() }
                $inner = [IO.Compression.ZipFile]::OpenRead($innerPath)
                try {
                    $prefix = "3rdparty-vc14-64/$($dep.extract)/"
                    foreach ($entry in $inner.Entries | Where-Object { $_.FullName.StartsWith($prefix) -and $_.Name }) {
                        $destination = Join-Path $staging ($entry.FullName.Substring('3rdparty-vc14-64/'.Length))
                        $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination -Parent)
                        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
                    }
                } finally { $inner.Dispose() }
                Remove-Item -LiteralPath $innerPath
            }
            default {
                if ($dep.file -like '*.zip') { Expand-Archive -LiteralPath $archive -DestinationPath $staging }
                else {
                    & tar -xf $archive -C $staging
                    if ($LASTEXITCODE -ne 0) { throw "Extracting $($dep.file) failed." }
                }
            }
        }
        $extracted = Join-Path $staging $dep.extract
        if (-not (Test-Path -LiteralPath $extracted)) { throw "$($dep.file) does not contain $($dep.extract)." }
        Move-Item -LiteralPath $extracted -Destination $target
        Remove-Item -LiteralPath $staging -Recurse -Force
        Set-Content -LiteralPath $stamp -Value $hash -Encoding utf8NoBOM
    }
    Write-Host "ok        $($dep.id) $($dep.version)  sha256 $hash  -> $target"
    $paths[$dep.id] = $target
}
if ($PassThru) { $paths }
