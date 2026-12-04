# Baseline: unmodified OCCT 8.0.2

The baseline is TigerOCCT's reference for correctness and performance: what
**unmodified OCCT 8.0.2** (tag `V8_0_2`, commit `83f9abe9…`) does on each
platform, built the way TigerOCCT builds it. Every later change is compared
with it (`Test-TigerOcct.ps1 -Baseline`, the Tiger3dForge workload).

The binaries were built from a working tree whose OCCT source and build files
(`src`, `adm`, `tests`, `resources`, `CMakeLists.txt` and the rest of
upstream's tree) are identical to `V8_0_2`; only TigerOCCT's own files
differed, which is why the recorded version carries `.dirty`. The machine-read
records are in `tiger/baseline/<platform>/`; the per-case logs stay in the work
folder.

## Known defects

These are defects of OCCT 8.0.2 as TigerOCCT builds it. They are recorded, not
accepted: none is hidden, excluded or re-baselined away, and each is a
candidate for TigerOCCT work.

### Fillet regression from 8.0.1: `precision-bit-driver`

**Confirmed.** Tiger3dForge's example `examples/precision-bit-driver/precision-bit-driver.t3f`
builds with OCCT 8.0.1 and fails with 8.0.2. With the same Tiger3dForge
executable (`tiger-3d` 0.30.0, as its own build staged it with its 8.0.1
libraries) and only the OCCT libraries replaced by the TigerOCCT 8.0.2 package's,
`tiger-3d check` reports, at the model's fillet of the flute edges:

```text
precision-bit-driver.t3f:73:5: error T3D3110: body operation must produce one valid solid; the kernel's result fails the B-Rep validity check
```

and exits 3, on every run; with the 8.0.1 libraries it exits 0. The other 73
example models give the same outcome with both. This matches Tiger3dForge's
own diagnosis. It is a known 8.0.2 defect, not acceptable behaviour, and no
reproduction has been sent upstream (see `AGENTS.md`, *Security and legal
constraints*). **Corrected** in TigerOCCT ([changes.md](changes.md), *Same
parameter*): `Approx_SameParameter` reported a tolerance sampled uniformly
that could understate the deviation of the 2d curve it returns several times,
and upstream's #1501 (`d345580578`) made a common fillet reach it. The
correction changes thirteen upstream Draw cases whose references were recorded
from such understated tolerances; their dispositions are in changes.md, and
the three whose geometry stays defective are below.

### Fillets that throw, fail or approximate beyond their tolerance

Found with Tiger3dForge's Panda model (an imported outline whose top edges
could not be filleted at any radius) and reproduced without it: an edge whose
first derivative vanishes at a vertex makes `BRepFilletAPI_MakeFillet::Add`
throw; a stripe prolonged along a wall that turns back past a free vertex
fails; and a blend approximation that misses its tolerance is kept as a
success. **Corrected** in TigerOCCT ([changes.md](changes.md), *Fillets*).

### Understated tolerances of kept 2d curves

`BRepLib::SameParameter` keeps a given 2d curve under the error it samples at
23 points, which can understate it: in `mkface after_extsurf_and_offset A5`
two curves exceed their tolerance by a factor of 1.45 (8.2e-7 against
5.7e-7), and the shape fails the exact validity check. Not corrected.

### Defective geometry that 8.0.2 recorded as within tolerance

With 8.0.2 these results claim tolerances their 2d curves do not meet; with
the same-parameter correction their tolerances measure the deviation, and the
geometry stays defective. Each is marked as a known defect, so it reports
`BAD`, never `OK` ([changes.md](changes.md), *Same parameter*). Not corrected.

- `bugs modalg_5 bug24203`: `sameparameter` does not reparametrize an edge's
  second curve on surface, which lies within 0.009 mm of the 3d curve but
  departs from it by 0.242 mm at the same parameter (expected at most 0.2).
- `bugs modalg_6 bug27015`: the sewn result's 2d curves on nearly planar cones
  lie up to 32 mm from their 3d curves (105 mm at the same parameter); 28
  curves still exceed their edge's tolerance by up to 1.43.
- `blend simple X4`: the fillet's boundary passes 1.4e-6 mm from another edge
  of its face, and the 2d curves cross there (`BRepCheck_SelfIntersectingWire`).

### Timing-sensitive Draw cases

`bugs caf bug31918_1` (a document load-time ratio), `bugs modalg_7 bug83`
(a section within 0.1 s of wall-clock time) and `bugs modalg_6 bug27884` (its
`TODO ?CR33225` on a slowdown, so `BAD` or `OK`) compare elapsed times. The
first two each failed once in a full run of 8 parallel workers under the CPU
limit, where nothing they run had changed, and passed when rerun alone;
`bug27884` is `BAD` in the 8.0.2 baseline's full run and `OK` in later ones.
A failure of any of them is
checked by a rerun before it is attributed to a change.

### Nondeterministic Draw case: `offset compshape A3`

`offset compshape A3` computes the expected volume on some runs and a wrong one
(1.43e7 against 3.08e6) with a faulty shape on others, with the same binaries
and input: 3 runs of 10 in one Draw process with unmodified 8.0.2, 2 of 10 with
TigerOCCT's corrections. Its optional `TODO ?OCC23068` makes it `BAD` or `OK`,
never `FAILED`, so a change in its status between runs says nothing about a
change. Not investigated.

### `bugs modalg_7 bug26034` on Windows and Linux

The Draw case reports `OCC26034 is reproduced. bopcheck gives incorrect result
after ttranslate operation`: after translating the solid, `bopcheck` reports
`Intersection of pair of shapes has failed`. It fails on both platforms, and
upstream's CI does not exclude it. On Windows it is the only failure of the
full Draw run that is not explained by a disabled optional component.

### Linux-only result differences

Four more Draw cases fail on Linux only, where Windows passes them or reports
upstream's declared `BAD`:

- `lowalgos intss bug567_1`: 9 intersection curves where 10 are expected
  (Windows: `BAD`, as declared);
- `lowalgos intss bug29910_2`: tolerance 5.3e-6 where 1e-7 is expected and
  upstream's Linux note anticipates 6.0e-7 (Windows: `BAD`, as declared);
- `bugs fclasses bug7287_3` and `bug7287_5`: `Memory leak detected`, which
  upstream marks as a possible Linux problem yet still fails (Windows: `OK`).

### Upstream environment scripts with the Unix layout on Windows

Not a modelling defect, recorded because it affects consumers: with
`INSTALL_DIR_LAYOUT=Unix` on Windows, the installed `bin/env.bat` derives every
path from `bin/` instead of the installation root (`LESSONS_LEARNED.md`).
`Test-TigerOcct.ps1` compensates; OCCT is unchanged.

## Windows x64

### Conditions

| | |
| --- | --- |
| Host | AMD Ryzen 7 5700X (8 cores, 16 logical processors), 64 GB, Windows 11 Pro 10.0.26200 |
| Toolchain | Visual Studio 2026, MSVC 19.51.36260 (toolset v145, tools 14.51.36231), Windows SDK 10.0.26100.0, CMake 4.3.1-msvc1, `/MD /O2 /Ob2 /DNDEBUG` |
| CPU limit | Every process in the shared job: 50 % hard cap, processors 8-15, below-normal priority |
| Dependencies | Google Test 1.16.0, Tcl/Tk 8.6.15 (Open Cascade's 8.0.2 bundle), dataset 7.9.0 (`tiger/dependencies.json`) |
| Records | `tiger/baseline/windows-x64/build-*.json`, `tests-*.json` |

### Builds

| Profile | Clean build | CPU time | Machine share (average / peak) | Peak memory | Compiler warnings |
| --- | --- | --- | --- | --- | --- |
| `package` (19 toolkits) | 17.0 min | 106 min | 39 % / 50.1 % | 7.3 GB | 0 |
| `verification` (all of OCCT, Draw, GTest) | 38.0 min, after 5.8 min configure | 256 min | 42 % / 50.1 % | 9.0 GB | 4 |

The two builds ran at the same time for their first 17 minutes, sharing the
one 50 % budget: sampled together, the shared job held 49.7 % of the machine.
The four warnings are MSVC C4702 (unreachable code) in upstream headers
(`NCollection_LinearVector.hxx`, `BRepGraph_EditorView.hxx`), reported only
while compiling `OpenCascadeGTest`.

The CPU limiter's own check (`tiger/tests/Test-TigerOcctLimited.ps1`): a
burner with one busy thread per logical processor ran on 8 of 16 processors
(`0xFF00`) and peaked at 42.8 % of the machine (average 41.1 %); a command's exit code passed
through; a timeout ended a grandchild process (exit 124); a helper left
running was ended after its grace period.

### GTest

`OpenCascadeGTest`: **7714 tests, 0 failed**, 1 disabled by upstream; 34 s.

### Draw

The full test grid, 8 parallel workers, 16.6 min:

| Cases | OK | BAD | SKIPPED | IMPROVEMENT | FAILED |
| --- | --- | --- | --- | --- | --- |
| 21007 | 12147 | 556 | 7843 | 1 | 460 |

- **BAD** (556) is upstream's own expected failure: the test script declares it
  (`puts "TODO ..."`) and it occurred as declared - in `bugs` 177, `offset`
  111, `de` 81, `heal` 44, `thrusection` 36, `chamfer` 22 and others.
- **SKIPPED**: 7831 cases whose shape file is not in the public dataset
  (upstream keeps part of its data private), and 12 that need the `VIS`
  plugin.
- **IMPROVEMENT**: `boolean gdml_private B5` does not reproduce its declared
  problem (upstream's Windows CI excludes it).
- **FAILED**, each attributed from its own log:

| Cases | Cause |
| --- | --- |
| 270 | The GLES driver is not built (`TKOpenGlesTest`): all of `opengles2` and `opengles3` |
| 147 | No fonts: FreeType is off (`Font_FontMgr, error: unable to find any font!`) - text, dimensions, view cube, colour scale, several `opengl`, `v3d`, `demo` and `bugs` cases |
| 21 | Image reading and writing without FreeImage (`cannot create WIC Image Decoder`, `unsupported pixel format`) |
| 20 | The glTF plugin is not built (it needs RapidJSON): `de_mesh gltf_*`, `metadata gltf` |
| 1 | The Direct3D host driver is not built (`TKD3DHostTest`): `opengl drivers d3dhost` |
| 1 | **`bugs modalg_7 bug26034`** - a modelling failure (*Known defects*) |

All but one failure come from optional components the TigerOCCT build
configuration leaves off, because a package does not ship them. They are kept
in the record rather than excluded, so a later run compared with this one
(`-Baseline tiger/baseline/windows-x64/tests-full.json`) fails only on what is
new.

The `smoke` tier (fillet, chamfer, draft, evolved, helix and 2D fillet groups,
959 cases, 50 s): 846 OK, 48 BAD, 65 SKIPPED, **0 FAILED**.

### Tiger3dForge workload

`Measure-Tiger3dForgeWorkload.ps1 -Repeat 3`: Tiger3dForge 0.30.0's 74 example
models, `tiger-3d check`, each run three times with Tiger3dForge's own OCCT
8.0.1 libraries (reference) and with the TigerOCCT 8.0.2 package's (TigerOCCT),
one model at a time under the CPU limit, nothing else heavy running; 104 min.

| | |
| --- | --- |
| Same outcome | **73 of 74**, identical on every run; **`precision-bit-driver` fails with 8.0.2 only** (*Known defects*) |
| Time, TigerOCCT / reference | **0.988**, geometric mean of the per-model median ratios over the 73 models both build |
| Sum of per-model medians | 1013 s TigerOCCT, 1057 s reference |

Per model, the ratios lie between 0.59 and 1.87, but every model outside 0.82
to 1.2 runs in under a quarter of a second, where process start-up dominates;
the models that take a minute or more are 0.95 to 1.0. 8.0.2 is therefore at
parity with 8.0.1 on this workload, slightly faster on the longest models. The
per-model record names Tiger3dForge's examples and stays in the work folder
(`work/workload/<run>/workload.json`).

## Linux x64

### Conditions

| | |
| --- | --- |
| Host | TigerLinuxLab guest `TigerLinuxLab-Ubuntu26-Gui` on the Windows host above: Ubuntu 26.04.1 LTS, 4 virtual processors (its CPU limit), 3.4 GB |
| Toolchain | GCC 15.2.0, CMake 4.2.3, Ninja 1.13.2, `-O3 -DNDEBUG`; system Tcl 8.6 and X11/OpenGL headers for Draw |
| Dependencies | Google Test 1.16.0, dataset 7.9.0 (`tiger/dependencies.json`) |
| Records | `tiger/baseline/linux-x64/build-*.json`, `tests-full.json` |

One `Invoke-TigerOcctLinuxLab.ps1 -Verification -DrawTier full` lease built,
packaged and tested everything below.

### Builds and package

| Profile | Clean build | Parallel jobs | Compiler warnings |
| --- | --- | --- | --- |
| `package` | 12.6 min | 4 | 14 |
| `verification` | 36.9 min | 3 | 14 |

The 14 warnings are GCC `-Warray-bounds` reports inside libstdc++'s sort and
heap code, instantiated from `MathRoot_Trig.hxx`, `Poly_MergeNodesTool.cxx`
and `SelectMgr_BaseIntersector.cxx`; they have not been analysed. The package (`tar.gz`, 27.3 MB, 4780 files, the
same 19 toolkits, each library stored once with its usual links) passed
`Test-TigerOcctPackage.ps1`, including the consumer build and run, in a
second, package-only lease from the same source.

### GTest

`OpenCascadeGTest`: **7719 tests, 0 failed**, 1 disabled by upstream; 29 s.

### Draw

The full test grid under a virtual X display, 4 parallel workers, 43.3 min:

| Cases | OK | BAD | SKIPPED | IMPROVEMENT | FAILED |
| --- | --- | --- | --- | --- | --- |
| 21007 | 12214 | 556 | 7831 | 4 | 402 |

- **SKIPPED**: the 7831 cases whose data is not public.
- **IMPROVEMENT**: `boolean bopfuse_simple ZP6`, `boolean gdml_private B5`,
  `bugs modalg_1 bug19071`, `bugs modalg_5 bug25199`.
- **FAILED**, each attributed from its own log:

| Cases | Cause |
| --- | --- |
| 178 | The GLES driver is not built (`TKOpenGlesTest`) |
| 150 | No fonts: FreeType is off |
| 31 | No image library (`no image library available`, `unsupported pixel format`): FreeImage is off |
| 23 | The glTF plugin is not built |
| 12 | The VTK plugin is not built (`libTKIVtkDraw.so`): `vtk ivtk` - on Windows these report `SKIPPED` |
| 1 | The guest lacks Tcl's `Thread` package: `demo draw bug30430` |
| 2 | Draw's own time limit, with 4 workers on 4 processors: `bugs moddata_2 bug712_2` (30 s), `lowalgos intss bug565` (60 s); both `OK` on Windows |
| 5 | **Result differences** - `bugs modalg_7 bug26034` and the four Linux-only cases (*Known defects*) |
