#Requires -Version 7.2
<#
.SYNOPSIS
    Verifies the Windows CPU limiter (tiger/tools/Invoke-TigerOcctLimited.ps1) on this machine.

.DESCRIPTION
    Each check runs a small command through the limiter and asserts the outcome from its JSON result
    and from the processes it leaves behind:

    - cap: a CPU burner with one busy thread per logical processor wants the whole machine; it must
      be measured near the cap (proving the burner and the measurement work) and never above it,
      on at most eight logical processors;
    - exit code: the command's exit code is passed through;
    - timeout: a command whose child outlives the timeout ends with 124, and the child is gone;
    - helpers: a process the command leaves running is ended after the grace period.

    Runs in about 30 seconds and never exceeds the cap it tests.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$limiter = Join-Path $PSScriptRoot '..\tools\Invoke-TigerOcctLimited.ps1'
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("tigerocct-limiter-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
$failures = [Collections.Generic.List[string]]::new()
function Assert-That([bool] $Condition, [string] $Name, [string] $Detail) {
    if ($Condition) { Write-Host "PASS  $Name  $Detail" } else { Write-Host "FAIL  $Name  $Detail"; $failures.Add($Name) }
}
function Invoke-Limited([int] $Timeout, [string] $Name, [string[]] $Arguments, [int] $Grace = 15) {
    $resultPath = Join-Path $scratch "$Name.json"
    & $limiter -TimeoutSeconds $Timeout -HelperGraceSeconds $Grace -ResultPath $resultPath -LogPath (Join-Path $scratch "$Name.log") -FilePath pwsh -ArgumentList $Arguments 2>$null
    $code = $LASTEXITCODE
    [pscustomobject]@{ Code = $code; Result = (Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json) }
}

try {
    $threads = [Environment]::ProcessorCount
    $burn = "1..$threads | ForEach-Object -ThrottleLimit $threads -Parallel { `$end = [DateTime]::UtcNow.AddSeconds(10); `$x = 0; while ([DateTime]::UtcNow -lt `$end) { `$x++ } }"
    $r = Invoke-Limited 120 'cap' @('-NoLogo', '-NoProfile', '-Command', $burn)
    $processors = [Numerics.BitOperations]::PopCount([Convert]::ToUInt64($r.Result.affinityMask.Substring(2), 16))
    Assert-That ($r.Code -eq 0) 'cap.exit' "exit $($r.Code)"
    Assert-That ($processors -le 8 -and $processors -le $threads / 2) 'cap.affinity' "$processors of $threads logical processors ($($r.Result.affinityMask))"
    Assert-That ($r.Result.peakMachineShare -gt 0.35) 'cap.reached' ("peak {0:p1}: the burner and the measurement saw real load" -f $r.Result.peakMachineShare)
    Assert-That ($r.Result.peakMachineShare -le 0.53) 'cap.bounded' ("peak {0:p1} <= 50 % (+3 points sampling tolerance)" -f $r.Result.peakMachineShare)
    Assert-That ($r.Result.averageMachineShare -le 0.51) 'cap.average' ("average {0:p1}" -f $r.Result.averageMachineShare)

    $r = Invoke-Limited 60 'exitcode' @('-NoLogo', '-NoProfile', '-Command', 'exit 7')
    Assert-That ($r.Code -eq 7 -and $r.Result.exitCode -eq 7) 'exitcode' "exit $($r.Code)"

    $marker = Join-Path $scratch 'timeout-child.pid'
    $r = Invoke-Limited 5 'timeout' @('-NoLogo', '-NoProfile', '-Command', "`$p = Start-Process -PassThru -WindowStyle Hidden ping -ArgumentList '-n','600','127.0.0.1'; `$p.Id | Set-Content '$marker'; Start-Sleep 600")
    $child = [int](Get-Content -LiteralPath $marker)
    Start-Sleep -Milliseconds 500
    Assert-That ($r.Code -eq 124 -and $r.Result.timedOut) 'timeout.exit' "exit $($r.Code)"
    Assert-That (-not (Get-Process -Id $child -ErrorAction SilentlyContinue)) 'timeout.tree' "grandchild $child terminated"

    $marker = Join-Path $scratch 'helper.pid'
    $r = Invoke-Limited 60 'helper' @('-NoLogo', '-NoProfile', '-Command', "`$p = Start-Process -PassThru -WindowStyle Hidden ping -ArgumentList '-n','600','127.0.0.1'; `$p.Id | Set-Content '$marker'") 2
    $helper = [int](Get-Content -LiteralPath $marker)
    Start-Sleep -Milliseconds 500
    Assert-That ($r.Code -eq 0 -and $r.Result.helpersTerminated -ge 1) 'helper.ended' "helpersTerminated $($r.Result.helpersTerminated)"
    Assert-That (-not (Get-Process -Id $helper -ErrorAction SilentlyContinue)) 'helper.gone' "helper $helper terminated"
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "FAILED: $($failures -join ', ')"; exit 1 }
Write-Host 'All limiter checks passed.'
exit 0
