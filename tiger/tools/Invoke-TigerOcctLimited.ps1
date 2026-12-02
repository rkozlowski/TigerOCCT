#Requires -Version 7.2
<#
.SYNOPSIS
    Runs one command and its whole process tree under the workstation's shared CPU limit.

.DESCRIPTION
    Every build, test, benchmark and helper process TigerOCCT runs on a Windows workstation goes
    through this script (tiger/docs/build.md, "Execution limits"). It places the command in two
    Windows Job Objects:

    - the shared job, named Local\TigerOCCT.CpuLimit and opened by every concurrent invocation in
      the logon session, whichever agent started it: a hard CPU-rate cap of 50 % of the machine,
      an affinity of at most eight logical processors (the upper half of the machine), below-normal
      priority, and kill-on-close, so the cap is one aggregate budget for all of them;
    - a per-invocation job nested inside it, which owns this command's tree: the wall-clock timeout
      terminates that tree and nothing else, helper processes the command leaves behind are ended
      after a short grace period, and the tree dies with this script if this script is killed.

    The command is created suspended and outside the caller's own job (breakaway), assigned to both
    jobs and only then resumed, so no descendant ever runs outside the limit. If the limit cannot be
    applied the command is terminated before it runs: this script never runs anything unlimited.

    Exit code: the command's own, 124 when the timeout terminated it, 125 when the limit could not
    be applied or the command could not be started. -ResultPath writes the outcome as JSON.

    Invoke it with `&` (or `pwsh -Command "& '<path>' ..."`), not `pwsh -File`: `-File` cannot bind
    the -ArgumentList array, so the command's arguments would be lost.

.EXAMPLE
    & tiger/tools/Invoke-TigerOcctLimited.ps1 -TimeoutSeconds 3600 -LogPath build.log -FilePath cmake -ArgumentList '--build', 'work/build/x', '--config', 'Release'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $FilePath,
    [string[]] $ArgumentList = @(),
    [string] $WorkingDirectory = (Get-Location).Path,
    [Parameter(Mandatory)] [ValidateRange(1, 86400)] [int] $TimeoutSeconds,
    [string] $LogPath,
    [string] $ResultPath,
    [ValidateRange(0, 600)] [int] $HelperGraceSeconds = 15
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $IsWindows) { throw 'Invoke-TigerOcctLimited.ps1 is the Windows limiter; Linux work runs in TigerLinuxLab, whose guest has its own fixed processor count.' }

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public sealed class TigerOcctLimitedResult
{
    public int ExitCode;
    public bool TimedOut;
    public double ElapsedSeconds;
    public double CpuSeconds;
    public double AverageMachineShare;
    public double PeakMachineShare;
    public long PeakJobMemoryBytes;
    public int TotalProcesses;
    public int HelpersTerminated;
    public string JobName;
    public string AffinityMask;
    public int CpuRatePercent;
    public int LogicalProcessors;
    public bool BrokeAwayFromCallerJob;
}

public static class TigerOcctLimited
{
    public const string SharedJobName = "Local\\TigerOCCT.CpuLimit";
    public const int CpuRatePercent = 50;
    public const int MaxProcessors = 8;

    const uint CREATE_SUSPENDED = 0x00000004;
    const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
    const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;
    const uint BELOW_NORMAL_PRIORITY_CLASS = 0x00004000;
    const uint LIMIT_AFFINITY = 0x00000010;
    const uint LIMIT_PRIORITY_CLASS = 0x00000020;
    const uint LIMIT_DIE_ON_UNHANDLED_EXCEPTION = 0x00000400;
    const uint LIMIT_KILL_ON_JOB_CLOSE = 0x00002000;
    const uint CPU_RATE_ENABLE = 0x1;
    const uint CPU_RATE_HARD_CAP = 0x4;
    const int JobObjectBasicAccountingInformation = 1;
    const int JobObjectExtendedLimitInformation = 9;
    const int JobObjectCpuRateControlInformation = 15;
    const uint INFINITE = 0xFFFFFFFF;
    const uint WAIT_OBJECT_0 = 0;
    const uint STARTF_USESTDHANDLES = 0x00000100;
    const int ERROR_ACCESS_DENIED = 5;

    [StructLayout(LayoutKind.Sequential)]
    struct BASIC_LIMIT { public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags; public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit; public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass; }
    [StructLayout(LayoutKind.Sequential)]
    struct IO_COUNTERS { public ulong A, B, C, D, E, F; }
    [StructLayout(LayoutKind.Sequential)]
    struct EXTENDED_LIMIT { public BASIC_LIMIT Basic; public IO_COUNTERS Io; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit; public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed; }
    [StructLayout(LayoutKind.Sequential)]
    struct CPU_RATE { public uint ControlFlags; public uint CpuRate; }
    [StructLayout(LayoutKind.Sequential)]
    struct ACCOUNTING { public long TotalUserTime; public long TotalKernelTime; public long ThisPeriodTotalUserTime; public long ThisPeriodTotalKernelTime; public uint TotalPageFaultCount; public uint TotalProcesses; public uint ActiveProcesses; public uint TotalTerminatedProcesses; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO { public int cb; public string lpReserved; public string lpDesktop; public string lpTitle; public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute; public uint dwFlags; public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObjectW(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int cls, ref EXTENDED_LIMIT info, int size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int cls, ref CPU_RATE info, int size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int cls, out ACCOUNTING info, int size, IntPtr returned);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int cls, out EXTENDED_LIMIT info, int size, IntPtr returned);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int cls, out CPU_RATE info, int size, IntPtr returned);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool TerminateJobObject(IntPtr job, uint exitCode);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, string env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool TerminateProcess(IntPtr process, uint code);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GetStdHandle(int which);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool DuplicateHandle(IntPtr sp, IntPtr sh, IntPtr tp, out IntPtr th, uint access, bool inherit, uint options);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
    [DllImport("kernel32.dll")] static extern uint SetErrorMode(uint mode);

    static string Fail(string what) { return what + ": " + new Win32Exception(Marshal.GetLastWin32Error()).Message; }

    public static ulong AffinityMask(int logicalProcessors)
    {
        int count = Math.Min(MaxProcessors, Math.Max(1, logicalProcessors / 2));
        ulong mask = count >= 64 ? ulong.MaxValue : ((1UL << count) - 1);
        return mask << (logicalProcessors - count);
    }

    static IntPtr OpenSharedJob(int logicalProcessors)
    {
        IntPtr job = CreateJobObjectW(IntPtr.Zero, SharedJobName);
        if (job == IntPtr.Zero) throw new InvalidOperationException(Fail("Creating or opening the shared job " + SharedJobName));
        // Every invocation applies the same limits, so the shared job is correct whichever agent created it.
        var limit = new EXTENDED_LIMIT();
        limit.Basic.LimitFlags = LIMIT_AFFINITY | LIMIT_PRIORITY_CLASS | LIMIT_KILL_ON_JOB_CLOSE;
        limit.Basic.Affinity = new UIntPtr(AffinityMask(logicalProcessors));
        limit.Basic.PriorityClass = BELOW_NORMAL_PRIORITY_CLASS;
        if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref limit, Marshal.SizeOf(typeof(EXTENDED_LIMIT))))
            throw new InvalidOperationException(Fail("Setting the shared job's affinity and priority"));
        var rate = new CPU_RATE { ControlFlags = CPU_RATE_ENABLE | CPU_RATE_HARD_CAP, CpuRate = (uint)(CpuRatePercent * 100) };
        if (!SetInformationJobObject(job, JobObjectCpuRateControlInformation, ref rate, Marshal.SizeOf(typeof(CPU_RATE))))
            throw new InvalidOperationException(Fail("Setting the shared job's CPU-rate cap"));
        CPU_RATE check;
        if (!QueryInformationJobObject(job, JobObjectCpuRateControlInformation, out check, Marshal.SizeOf(typeof(CPU_RATE)), IntPtr.Zero)
            || (check.ControlFlags & (CPU_RATE_ENABLE | CPU_RATE_HARD_CAP)) != (CPU_RATE_ENABLE | CPU_RATE_HARD_CAP) || check.CpuRate != rate.CpuRate)
            throw new InvalidOperationException("The shared job does not report the CPU-rate cap that was set.");
        return job;
    }

    static IntPtr CreateTreeJob()
    {
        IntPtr job = CreateJobObjectW(IntPtr.Zero, null);
        if (job == IntPtr.Zero) throw new InvalidOperationException(Fail("Creating the command's job"));
        var limit = new EXTENDED_LIMIT();
        limit.Basic.LimitFlags = LIMIT_KILL_ON_JOB_CLOSE | LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
        if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref limit, Marshal.SizeOf(typeof(EXTENDED_LIMIT))))
            throw new InvalidOperationException(Fail("Setting the command's job limits"));
        return job;
    }

    static ACCOUNTING Accounting(IntPtr job)
    {
        ACCOUNTING a;
        if (!QueryInformationJobObject(job, JobObjectBasicAccountingInformation, out a, Marshal.SizeOf(typeof(ACCOUNTING)), IntPtr.Zero))
            throw new InvalidOperationException(Fail("Reading the command's job accounting"));
        return a;
    }

    static IntPtr Inheritable(IntPtr handle)
    {
        if (handle == IntPtr.Zero || handle == new IntPtr(-1)) return IntPtr.Zero;
        IntPtr copy;
        if (!DuplicateHandle(GetCurrentProcess(), handle, GetCurrentProcess(), out copy, 0, true, 2 /* DUPLICATE_SAME_ACCESS */)) return IntPtr.Zero;
        return copy;
    }

    static string EnvironmentBlock()
    {
        // One entry per name, compared case-insensitively: some agent hosts hand down both PATH and
        // Path, which MSBuild refuses (MSB6001).
        var vars = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry e in Environment.GetEnvironmentVariables())
        {
            string key = (string)e.Key;
            if (!vars.ContainsKey(key)) vars[key] = (string)e.Value;
        }
        var sb = new StringBuilder();
        foreach (var kv in vars) sb.Append(kv.Key).Append('=').Append(kv.Value).Append('\0');
        sb.Append('\0');
        return sb.ToString();
    }

    public static TigerOcctLimitedResult Run(string application, string commandLine, string workingDirectory, string logPath, int timeoutSeconds, int helperGraceSeconds, Action<string> report)
    {
        // The command and everything it starts inherit this error mode: a crash ends the process instead
        // of waiting on a Windows Error Reporting dialog nobody will answer.
        SetErrorMode(0x0001 | 0x0002 | 0x8000);
        int logical = Environment.ProcessorCount;
        var result = new TigerOcctLimitedResult { JobName = SharedJobName, CpuRatePercent = CpuRatePercent, LogicalProcessors = logical, AffinityMask = "0x" + AffinityMask(logical).ToString("X") };
        IntPtr shared = OpenSharedJob(logical);
        IntPtr tree = IntPtr.Zero;
        FileStream log = null;
        FileStream nul = null;
        var handles = new List<IntPtr>();
        var pi = new PROCESS_INFORMATION();
        try
        {
            tree = CreateTreeJob();
            var si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.dwFlags = STARTF_USESTDHANDLES;
            nul = new FileStream("NUL", FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            si.hStdInput = Inheritable(nul.SafeFileHandle.DangerousGetHandle());
            handles.Add(si.hStdInput);
            if (!string.IsNullOrEmpty(logPath))
            {
                log = new FileStream(logPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
                si.hStdOutput = Inheritable(log.SafeFileHandle.DangerousGetHandle());
                si.hStdError = si.hStdOutput;
                handles.Add(si.hStdOutput);
            }
            else
            {
                si.hStdOutput = Inheritable(GetStdHandle(-11));
                si.hStdError = Inheritable(GetStdHandle(-12));
                handles.Add(si.hStdOutput);
                handles.Add(si.hStdError);
            }
            string env = EnvironmentBlock();
            uint flags = CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT | CREATE_BREAKAWAY_FROM_JOB;
            var cmd = new StringBuilder(commandLine);
            bool created = CreateProcessW(application, cmd, IntPtr.Zero, IntPtr.Zero, true, flags, env, workingDirectory, ref si, out pi);
            if (!created && Marshal.GetLastWin32Error() == ERROR_ACCESS_DENIED)
            {
                // The caller's job forbids breakaway: the command starts in it, and the shared job can still
                // take it if that job is empty or already nested in the caller's job hierarchy.
                cmd = new StringBuilder(commandLine);
                created = CreateProcessW(application, cmd, IntPtr.Zero, IntPtr.Zero, true, flags & ~CREATE_BREAKAWAY_FROM_JOB, env, workingDirectory, ref si, out pi);
            }
            else result.BrokeAwayFromCallerJob = created;
            if (!created) throw new InvalidOperationException(Fail("Starting " + application));
            if (!AssignProcessToJobObject(shared, pi.hProcess) || !AssignProcessToJobObject(tree, pi.hProcess))
            {
                string why = Fail("Placing the command in the CPU-limited jobs");
                TerminateProcess(pi.hProcess, 125);
                throw new InvalidOperationException(why);
            }
            var watch = Stopwatch.StartNew();
            if (ResumeThread(pi.hThread) == 0xFFFFFFFF) { TerminateProcess(pi.hProcess, 125); throw new InvalidOperationException(Fail("Resuming the command")); }

            long lastCpu = 0; double lastSeconds = 0; double peak = 0;
            long deadline = (long)timeoutSeconds * 1000;
            while (true)
            {
                long remaining = deadline - watch.ElapsedMilliseconds;
                uint wait = WaitForSingleObject(pi.hProcess, (uint)Math.Max(0, Math.Min(2000, remaining)));
                var acct = Accounting(tree);
                long cpu = acct.TotalUserTime + acct.TotalKernelTime;
                double seconds = watch.Elapsed.TotalSeconds;
                if (seconds - lastSeconds >= 1.0)
                {
                    double share = (cpu - lastCpu) / 1e7 / ((seconds - lastSeconds) * logical);
                    if (share > peak) peak = share;
                    lastCpu = cpu; lastSeconds = seconds;
                }
                if (wait == WAIT_OBJECT_0) break;
                if (watch.ElapsedMilliseconds >= deadline)
                {
                    result.TimedOut = true;
                    if (report != null) report("TIMEOUT after " + timeoutSeconds + " s: terminating the command's whole process tree.");
                    TerminateJobObject(tree, 124);
                    WaitForSingleObject(pi.hProcess, 10000);
                    break;
                }
            }
            uint code;
            GetExitCodeProcess(pi.hProcess, out code);
            result.ExitCode = result.TimedOut ? 124 : unchecked((int)code);

            // Helpers the command left running (compiler servers, build nodes) end with it.
            var graceWatch = Stopwatch.StartNew();
            while (Accounting(tree).ActiveProcesses > 0 && graceWatch.Elapsed.TotalSeconds < helperGraceSeconds) Thread.Sleep(250);
            var left = Accounting(tree);
            if (left.ActiveProcesses > 0)
            {
                result.HelpersTerminated = (int)left.ActiveProcesses;
                if (report != null) report("Ending " + left.ActiveProcesses + " helper process(es) the command left running.");
                TerminateJobObject(tree, 0);
                Thread.Sleep(500);
            }
            var final = Accounting(tree);
            result.ElapsedSeconds = watch.Elapsed.TotalSeconds;
            result.CpuSeconds = (final.TotalUserTime + final.TotalKernelTime) / 1e7;
            result.AverageMachineShare = result.ElapsedSeconds > 0 ? result.CpuSeconds / (result.ElapsedSeconds * logical) : 0;
            result.PeakMachineShare = peak;
            result.TotalProcesses = (int)final.TotalProcesses;
            EXTENDED_LIMIT ext;
            if (QueryInformationJobObject(tree, JobObjectExtendedLimitInformation, out ext, Marshal.SizeOf(typeof(EXTENDED_LIMIT)), IntPtr.Zero))
                result.PeakJobMemoryBytes = (long)ext.PeakJobMemoryUsed.ToUInt64();
            return result;
        }
        finally
        {
            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            foreach (var h in handles) if (h != IntPtr.Zero) CloseHandle(h);
            if (log != null) log.Dispose();
            if (nul != null) nul.Dispose();
            if (tree != IntPtr.Zero) CloseHandle(tree);
            CloseHandle(shared);
        }
    }
}
'@

function ConvertTo-CommandLineArgument {
    param([string] $Value)
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    # The rules of CommandLineToArgvW / the Microsoft C runtime.
    $builder = [Text.StringBuilder]::new('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') { [void]$builder.Append('\', 2 * $slashes + 1).Append('"') }
        else { [void]$builder.Append('\', $slashes).Append($ch) }
        $slashes = 0
    }
    [void]$builder.Append('\', 2 * $slashes).Append('"')
    $builder.ToString()
}

$command = Get-Command -Name $FilePath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $command) { Write-Error "Command not found: $FilePath"; exit 125 }
$application = $command.Source
$arguments = @($ArgumentList)
if ([IO.Path]::GetExtension($application) -in '.cmd', '.bat') {
    # A batch file runs in cmd.exe; the whole command line is one argument of /c.
    $inner = (@($application) + $arguments | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' '
    $arguments = @('/d', '/s', '/c', "`"$inner`"")
    $application = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $commandLine = (ConvertTo-CommandLineArgument $application) + ' ' + ($arguments -join ' ')
} else {
    $commandLine = (@($application) + $arguments | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' '
}
$WorkingDirectory = (Resolve-Path -LiteralPath $WorkingDirectory).Path
if ($LogPath) {
    $LogPath = [IO.Path]::GetFullPath($LogPath)
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $LogPath -Parent)
}

try {
    $result = [TigerOcctLimited]::Run($application, $commandLine, $WorkingDirectory, $LogPath, $TimeoutSeconds, $HelperGraceSeconds, [Action[string]] { param($m) [Console]::Error.WriteLine("[limited] $m") })
} catch {
    [Console]::Error.WriteLine("[limited] FAIL: $($_.Exception.InnerException.Message ?? $_.Exception.Message)")
    if ($ResultPath) {
        [ordered]@{ schemaVersion = 1; exitCode = 125; error = "$($_.Exception.Message)"; command = $commandLine } |
            ConvertTo-Json | Set-Content -LiteralPath $ResultPath -Encoding utf8NoBOM
    }
    exit 125
}

$summary = '[limited] exit {0}{1} after {2:n1} s; CPU {3:n1} s; machine share avg {4:p1}, peak {5:p1}; {6} processes; peak memory {7:n0} MB; cap {8} % on {9} of {10} logical processors' -f `
    $result.ExitCode, ($(if ($result.TimedOut) { ' (TIMEOUT)' } else { '' })), $result.ElapsedSeconds, $result.CpuSeconds,
    $result.AverageMachineShare, $result.PeakMachineShare, $result.TotalProcesses, ($result.PeakJobMemoryBytes / 1MB),
    $result.CpuRatePercent, [Numerics.BitOperations]::PopCount([Convert]::ToUInt64($result.AffinityMask.Substring(2), 16)), $result.LogicalProcessors
[Console]::Error.WriteLine($summary)
if ($ResultPath) {
    $null = New-Item -ItemType Directory -Force -Path (Split-Path ([IO.Path]::GetFullPath($ResultPath)) -Parent)
    [ordered]@{
        schemaVersion = 1
        command = $commandLine
        workingDirectory = $WorkingDirectory
        exitCode = $result.ExitCode
        timedOut = $result.TimedOut
        timeoutSeconds = $TimeoutSeconds
        elapsedSeconds = [math]::Round($result.ElapsedSeconds, 3)
        cpuSeconds = [math]::Round($result.CpuSeconds, 3)
        averageMachineShare = [math]::Round($result.AverageMachineShare, 4)
        peakMachineShare = [math]::Round($result.PeakMachineShare, 4)
        peakJobMemoryBytes = $result.PeakJobMemoryBytes
        totalProcesses = $result.TotalProcesses
        helpersTerminated = $result.HelpersTerminated
        sharedJob = $result.JobName
        cpuRatePercent = $result.CpuRatePercent
        affinityMask = $result.AffinityMask
        logicalProcessors = $result.LogicalProcessors
        brokeAwayFromCallerJob = $result.BrokeAwayFromCallerJob
    } | ConvertTo-Json | Set-Content -LiteralPath $ResultPath -Encoding utf8NoBOM
}
exit $result.ExitCode
