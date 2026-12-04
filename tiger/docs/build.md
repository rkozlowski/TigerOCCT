# Building, testing and packaging

Everything here is automated by the scripts in `tiger/tools/`, run from any
directory with PowerShell 7.2 or later. They reuse upstream OCCT's own CMake
build unchanged - no second build system - and write only under the ignored
work folder, `<repository>/work` (or `$env:TIGEROCCT_WORK`, or `-WorkRoot`):

| Folder | Contents |
| --- | --- |
| `work/downloads` | The pinned dependency archives |
| `work/deps` | Their extracted contents |
| `work/build/<profile>-<platform>` | CMake build trees, kept for incremental builds; `tigerocct-build.json` and `tigerocct-logs/` |
| `work/install/<profile>-<platform>` | CMake installations |
| `work/results/<run>` | Test runs: `summary.json`, logs, Draw's per-case results |
| `work/packages/<version>` | Packages, source archives, package records, `SHA256SUMS.txt` |
| `work/package-test`, `work/workload`, `work/lab` | Package verification, Tiger3dForge workload runs, Linux Lab runs |

## Prerequisites

**Windows x64** (the development workstation): Visual Studio 2026 with the
"Desktop development with C++" workload (MSVC toolset v145, a Windows SDK),
CMake 4.x with the `Visual Studio 18 2026` generator, Git, PowerShell 7.2 or
later, and network access to GitHub for the first dependency download.

**Linux x64**: the TigerLinuxLab `TigerLinuxLab-Ubuntu26-Gui` baseline (Ubuntu
26.04, GCC, CMake, Ninja, PowerShell 7, Mesa), driven from Windows by
`Invoke-TigerOcctLinuxLab.ps1`, which also installs the Draw harness's system
packages. Any comparable Linux with those tools, `tcl8.6-dev`, `libx11-dev`,
`libgl-dev`, `libegl-dev` and `xvfb` can run the same scripts directly.

## Dependencies

`tiger/dependencies.json` pins every third-party archive by URL and SHA-256,
and `Initialize-TigerOcctDependencies.ps1` (called by the other scripts)
downloads each once, verifies its hash on every use, and refuses one that does
not match. None of them is linked into or shipped with a package:

| Id | What | Used by |
| --- | --- | --- |
| `googletest` | Google Test 1.16.0 source | OCCT's GTest suite (verification profile) |
| `occt-3rdparty-vc14-64` | Tcl/Tk 8.6.15 for MSVC x64, from Open Cascade's third-party bundle of the 8.0.2 release | The Draw harness on Windows (verification profile) |
| `occt-dataset` | `opencascade-dataset-7.9.0`, the shapes upstream's Draw tests load | Draw tests on both platforms |

On Linux the Draw harness uses the distribution's Tcl 8.6. No optional OCCT
third-party product (FreeType, TBB, FreeImage, FFmpeg, RapidJSON, Draco,
Eigen, Tk, OpenVR, VTK) is enabled in either profile.

## Build profiles

```powershell
pwsh -File tiger/tools/Build-TigerOcct.ps1 -BuildProfile package
pwsh -File tiger/tools/Build-TigerOcct.ps1 -BuildProfile verification
```

| | `package` | `verification` |
| --- | --- | --- |
| Toolkits | `TKFillet TKPrim TKOffset TKMesh TKV3d TKOpenGl` and what they need (`BUILD_ADDITIONAL_TOOLKITS`, all modules off) | Every module, the Draw harness (`DRAWEXE`) and `OpenCascadeGTest` |
| Purpose | What a package ships | OCCT's regression coverage of the same code |

Both build shared libraries in Release, C++20, with exceptions enabled
(`BUILD_RELEASE_DISABLE_EXCEPTIONS=OFF`), the Unix install layout and no
CMake package registry entry - the `package` profile is the kernel Tiger3dForge
builds and ships ([README](README.md#relationship-to-tiger3dforge)). On
Windows the generator is Visual Studio 2026 (`v145`, x64); on Linux Ninja with
the system compiler, `CMAKE_INSTALL_RPATH=$ORIGIN`, and `USE_XLIB=OFF` for the
package (TKOpenGl over EGL, as Tiger3dForge uses it) or `ON` for verification
(the Draw harness's windows).

The build tree is reused, so a second run is an incremental build; `-Clean`
starts afresh. The installation is replaced on every run. The TigerOCCT
version is not compiled into the libraries, so a new commit that leaves OCCT
unchanged rebuilds nothing: such a package rebuild took 36 s on Windows. `-Jobs` sets the
parallel build jobs (Windows default 4 projects, each compiling with `/MP` up
to the processors the CPU limit allows; Linux default the guest's processors).
`tigerocct-build.json`, in the build tree and the installation, records the
version, source commit and state, upstream release, host, CMake, generator,
toolset, SDK, compiler and flags, every option, the dependencies with their
hashes, the number of distinct compiler warnings, and each step's exit code,
time, CPU time and peak memory.

## Execution limits

The workstation is shared, and OCCT builds and tests are long and saturate
every processor they are given. **On Windows every build, test, benchmark and
helper process runs under `tiger/tools/Invoke-TigerOcctLimited.ps1`**; the
scripts above use it for every external command. It places the command's
whole process tree in two Windows Job Objects:

- the **shared job** `Local\TigerOCCT.CpuLimit`, opened by every concurrent
  invocation in the logon session - whichever agent or terminal started it -
  with a hard CPU-rate cap of **50 %** of the machine, an affinity of **at most
  eight logical processors** (the upper half: `0xFF00` on 16), **below-normal
  priority**, and kill-on-close. All TigerOCCT work at a time shares this one
  budget, so two concurrent builds split 50 % rather than take 50 % each.
- a **per-command job** nested in it: a wall-clock **timeout terminates the
  whole tree** (exit 124), helper processes left behind (compiler servers,
  MSBuild nodes) are ended after a grace period, and the tree dies if the
  limiter itself is killed.

The command is created suspended and outside the caller's own job, assigned to
both jobs and only then resumed, so no process ever runs unlimited; if the
limit cannot be applied, the command is not run (exit 125). Its JSON result
records elapsed and CPU time, average and peak machine share, process count and
peak memory. A build tool's `-j` is not a limit and is never relied on as one.

```powershell
& tiger/tools/Invoke-TigerOcctLimited.ps1 -TimeoutSeconds 600 -LogPath work/x.log -FilePath cmake -ArgumentList '--version'
pwsh -File tiger/tests/Test-TigerOcctLimited.ps1   # proves the cap, the timeout and the cleanup on this machine
```

Pass `-ArgumentList` only when calling it with `&`: `pwsh -File` cannot bind an
array parameter.

The Linux guest has four virtual processors, a quarter of the workstation,
which is its limit. A Linux Lab run is started only while no heavy Windows
build or test is running, so the two never add up beyond the shared limit.

## Testing

```powershell
pwsh -File tiger/tools/Test-TigerOcct.ps1 -Tier smoke
pwsh -File tiger/tools/Test-TigerOcct.ps1 -Tier full -Baseline work/results/<earlier run>/summary.json
```

`Test-TigerOcct.ps1` runs, against the verification installation:

- **GTest**: every `OpenCascadeGTest` test (`-SkipGTest` to leave it out);
- **Draw**: upstream's test scripts (`tests/`) on the pinned dataset, in
  `-Parallel` worker processes (default 8), by tier:

| Tier | Draw groups | Why |
| --- | --- | --- |
| `smoke` | `blend fillet2d chamfer evolved helix draft` | The fillet and chamfer algorithms Tiger3dForge depends on most directly |
| `standard` | smoke + `offset boolean pipe prism thrusection sewing heal mesh feat mkface hlr lowalgos geometry` + `bugs modalg_*` | The modelling algorithms a package ships |
| `full` | Every group | Upstream's whole Draw coverage, for a new baseline |

No case is excluded or skipped, and nothing is re-baselined: upstream's own CI
excludes a few cases on Windows, which here run and report as they do. Every
`FAILED` case is listed in `summary.json` (`BAD` is a failure upstream has
marked as known in the test itself). With `-Baseline`, the run also reports new
failures and failures that no longer occur - only among the cases this run
ran, so a `smoke` run can be compared with the `full` baseline - and its exit
code is 1 only for new ones; without it, any failure exits 1. `baseline.md`
records the baseline runs, and `tiger/baseline/<platform>/tests-full.json` is
the summary to compare with.

Draw runs in the environment the installation's own `custom_*` and `env`
scripts set up, with only the installation root, the third-party root and the
test paths supplied; nothing else, such as floating-point traps (`CSF_FPE`),
is overridden. A Draw run that executes no case is a failure.

## Packaging

```powershell
pwsh -File tiger/tools/New-TigerOcctPackage.ps1    # from the package-profile installation
pwsh -File tiger/tools/Test-TigerOcctPackage.ps1   # verifies it as a consumer would
```

`distribution.md` describes the package. `Test-TigerOcctPackage.ps1` checks the
archive against `SHA256SUMS.txt`, every file against the package record, and
the licence and notice files, then builds and runs
`tiger/tests/package-consumer` - a fillet, an offset and a mesh with exact
expected results - against the extracted package alone, through
`find_package(OpenCASCADE CONFIG)`.

## Consumption by Tiger3dForge

Tiger3dForge builds its kernel from this working tree with its own
`tools/Provision-TigerOcct.ps1`, which calls `Get-TigerOcctBuildVersion`
(`TigerOcct.psm1`), `Build-TigerOcct.ps1 -BuildProfile package` and
`New-TigerOcctPackage.ps1` here, under this repository's CPU limit, and installs
the package from `work/packages/<version>/`. A package already made of the
current version is reused; otherwise the build is incremental, so a corrected
toolkit costs its own recompilation. The version of a working tree with
uncommitted changes names that tree (`+g<commit>.dirty.t<tree>`;
[distribution.md](distribution.md)): each different tree gets its own package
folder, and packaging a new one removes the other `*.dirty*` folders.

## Tiger3dForge workload

```powershell
pwsh -File tiger/tools/Measure-Tiger3dForgeWorkload.ps1 -Tiger3dForgeRoot <Tiger3dForge checkout> -Repeat 3
```

Copies the Tiger3dForge application its own build staged (`dist/bin`) and its
example models into `work/workload/<run>`, once as staged - with the kernel
Tiger3dForge's last staged build carries - and once with every kernel library
replaced by the given TigerOCCT package's (`-PackageDir`, or the current
version's), runs `tiger-3d check` on
every model in both, and compares outcomes and median times in
`workload.json`. It only reads the Tiger3dForge checkout; its models are never
committed here. `-Resummarize work/workload/<run>` rebuilds `workload.json`
from a finished run's `runs.json` without running anything. One repetition of
the 74 example models takes about 35 minutes.

## Linux

```powershell
pwsh -File tiger/tools/Invoke-TigerOcctLinuxLab.ps1                    # package, package test
pwsh -File tiger/tools/Invoke-TigerOcctLinuxLab.ps1 -Verification -DrawTier smoke
```

Exports the working tree (`Export-TigerOcctSource.ps1`) and, in one
TigerLinuxLab lease, installs the Draw harness's packages as `admin` and runs
the same `tiger/tools` scripts as `developer` (`tiger/lab/linux/`). Results,
logs and the package come back under `work/lab/linux/<run>`, as `results.tgz`;
Draw's images stay in the guest. The guest's 4 virtual processors are its CPU
limit; on Windows the build and test steps run under the shared Job Object, on
Linux under coreutils `timeout` only. A Linux lease with `-Verification` builds
both profiles from scratch, about 50 minutes before the first test.
