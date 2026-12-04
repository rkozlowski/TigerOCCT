#Requires -Version 7.2
<#
.SYNOPSIS
    Writes the TigerOCCT source a build uses as one .tar.gz: the corresponding source of a package,
    and the source a Lab guest builds. The release action builds from exactly such an archive of the
    release commit, so the archive is by construction the source of the binaries.

.DESCRIPTION
    A clean working tree exports HEAD. A modified one exports exactly what is on disk - tracked files
    as modified and untracked files Git does not ignore - through a temporary index, so the real index
    and working tree are untouched. Either way the archive's root folder is
    TigerOCCT-<version>-source and holds SOURCE_COMMIT: the commit, and "dirty" on a second line for a
    working-tree snapshot (Get-TigerOcctSourceState reads it where there is no Git).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Destination,
    [string] $Version
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TigerOcct.psm1') -Force

$root = Get-TigerOcctRoot
$state = Get-TigerOcctSourceState
if (-not $state.Commit -or -not (Test-Path -LiteralPath (Join-Path $root '.git'))) { throw 'Exporting the source needs the Git checkout.' }
if (-not $Version) { $Version = Get-TigerOcctBuildVersion }
$Destination = [IO.Path]::GetFullPath($Destination)
$null = New-Item -ItemType Directory -Force -Path (Split-Path $Destination -Parent)
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("tigerocct-export-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
try {
    $marker = Join-Path $scratch 'SOURCE_COMMIT'
    $treeish = $state.Commit
    if ($state.Dirty) {
        $index = Join-Path $scratch 'index'
        Copy-Item -LiteralPath (git -C $root rev-parse --path-format=absolute --git-path index) -Destination $index
        $saved = $env:GIT_INDEX_FILE
        try {
            $env:GIT_INDEX_FILE = $index
            git -C $root add -A
            if ($LASTEXITCODE -ne 0) { throw 'Staging the working tree into the temporary index failed.' }
            $treeish = (git -C $root write-tree).Trim()
            if ($LASTEXITCODE -ne 0) { throw 'Writing the working tree failed.' }
        } finally { $env:GIT_INDEX_FILE = $saved }
        [IO.File]::WriteAllText($marker, "$($state.Commit)`ndirty`n")
    } else {
        [IO.File]::WriteAllText($marker, "$($state.Commit)`n")
    }
    # core.autocrlf=false: the archive holds the repository's bytes, as .gitattributes defines them,
    # whichever platform exports it (a Windows checkout's line-ending conversion is not the source).
    git -C $root -c core.autocrlf=false archive --format=tar.gz --prefix="TigerOCCT-$Version-source/" --add-file=$marker -o $Destination $treeish
    if ($LASTEXITCODE -ne 0) { throw 'git archive failed.' }
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "source  $Destination  ($(if ($state.Dirty) { "working tree on $($state.Commit), dirty" } else { $state.Commit }))"
# The exit code is this script's own, never that of the last native command it ran (Git outside a
# checkout fails before the tree's SOURCE_COMMIT is read).
exit 0
