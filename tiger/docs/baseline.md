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
`tiger-3d check` reports at line 73 (`fillet(select(handle.junctionEdges(flute)), fluteRound)`):

```text
precision-bit-driver.t3f:73:5: error T3D3110: body operation must produce one valid solid; the kernel's result fails the B-Rep validity check
```

and exits 3; with the 8.0.1 libraries it exits 0. The other 73 example models
give the same outcome with both. This matches Tiger3dForge's own diagnosis (the
flute rounds fail the validity check at every radius from 1.0 to 2.0 mm). It
is a known 8.0.2 defect, not acceptable behaviour; no algorithm has been
changed yet, and no reproduction has been sent upstream (see `AGENTS.md`,
*Security and legal constraints*).

### `bugs modalg_7 bug26034` on Windows

The Draw case reports `OCC26034 is reproduced. bopcheck gives incorrect result
after ttranslate operation`: after translating the solid, `bopcheck` reports
`Intersection of pair of shapes has failed`. Upstream's Windows CI does not
exclude this case. It is the only failure of the full Windows Draw run that is
not explained by a disabled optional component (below).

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

74 example models, `tiger-3d check`, Tiger3dForge 0.30.0's staged application
with its own OCCT 8.0.1 libraries (reference) and with the TigerOCCT 8.0.2
package's (TigerOCCT): **73 give the same outcome** (all succeed with both);
**`precision-bit-driver` fails with 8.0.2 only** (*Known defects*). The
functional run measured no performance: it shared the machine with a build.
The timed comparison is the next baseline stage.

## Linux x64

Not yet run: the Linux build, package and test in TigerLinuxLab
(`Invoke-TigerOcctLinuxLab.ps1`) are the next baseline stage.
