# Distribution

## Package contents

A TigerOCCT package is the `package` build profile's installation (`build.md`),
for one platform, as one archive: `TigerOCCT-<version>-windows-x64.zip` or
`TigerOCCT-<version>-linux-x64.tar.gz`, whose single root folder has the same
name.

| Path | Contents |
| --- | --- |
| `include/opencascade/` | The public headers of the shipped toolkits, as upstream installs them |
| `bin/` | Windows: the toolkits' DLLs; upstream's environment scripts (`env.bat`, `custom*.bat` on Windows, `env.sh` on Linux) |
| `lib/` | Windows: import libraries; Linux: the shared libraries (`libTK*.so.<version>`, with `libTK*.so` and the SONAME `libTK*.so.<major>.<minor>` as symbolic links; run path `$ORIGIN`) |
| `lib/cmake/opencascade/` | Upstream's CMake package configuration: `find_package(OpenCASCADE CONFIG)`, relocatable |
| `share/opencascade/resources/` | Upstream's runtime resources, as upstream installs them (shaders, textures, messages, unit tables and the rest of `resources/`) |
| `LICENSE_LGPL_21.txt`, `OCCT_LGPL_EXCEPTION.txt` | OCCT's licence and exception, unchanged |
| `TIGEROCCT-NOTICE.txt` | The modification notice, the corresponding source and how to rebuild and relink |
| `THIRD-PARTY-NOTICES.md` | Notices of third-party portions compiled into the toolkits (`licensing.md`) |
| `tigerocct-package.json` | The package record |

The shipped toolkits are those Tiger3dForge links - `TKFillet TKPrim TKOffset
TKMesh TKV3d TKOpenGl` - with the closure upstream's CMake computes for them,
19 toolkits in all: TKernel, TKMath, TKG2d, TKG3d, TKGeomBase, TKBRep,
TKGeomAlgo, TKTopAlgo, TKPrim, TKBO, TKBool, TKShHealing, TKFillet, TKOffset,
TKMesh, TKHLR, TKService, TKV3d, TKOpenGl. Shared libraries, Release, C++20,
exceptions enabled; no optional third-party product is linked, so the package
has no dependencies beyond the operating system, the C++ runtime and, for
TKOpenGl, the system's OpenGL (Windows) or EGL/OpenGL (Linux) libraries.

Beside each package archive, in `work/packages/<version>/`:

- `TigerOCCT-<version>-source.tar.gz` - the **complete corresponding source**:
  the exact tree the binaries were built from, including `tiger/` with the
  build scripts, and `SOURCE_COMMIT`;
- `tigerocct-package-<platform>.json` - the package record;
- `SHA256SUMS.txt` - `sha256sum` lines for every archive.

The package record names the version, whether it is a release, the upstream
release and commit, the source commit and state and the source archive's
SHA-256, the licence expression, the build's options, toolchain, host and
dependencies, the toolkits, and every file with its size and SHA-256 (a
symbolic link with its target).

Upstream's install files carry the build machine's paths in places a package
does not use: the installed `OpenCASCADEConfig.cmake` takes every path from its
own location, but upstream's template keeps the build tree's paths in its
unused build-tree branch, and `env.bat` names the source folder as a fallback
third-party folder. They are upstream's behaviour, left unchanged.

## Versioning

`tiger/Version.toml` is the version source. A TigerOCCT version is

```text
<upstream>-tiger.<revision>          8.0.2-tiger.1
```

- `<upstream>` is the official OCCT release the code is based on, so the
  upstream version is always visible;
- `<revision>` counts TigerOCCT releases on that upstream release: 1 for the
  first, incremented after each release, back to 1 on a new upstream release.

It is a SemVer 2.0 pre-release-shaped string with a meaning of its own:
`8.0.2-tiger.2` is a later TigerOCCT build of the same OCCT 8.0.2 API, and
`8.0.3-tiger.1` moves to upstream 8.0.3. Any build other than the release
action's carries build metadata naming its source,
`8.0.2-tiger.1+g83f9abe9477a`, with `.dirty` added for a working tree with
uncommitted changes, so a development package can never pass for a release.

**API and ABI.** TigerOCCT keeps OCCT's own conventions: the
`OCC_VERSION_*` macros in `Standard_Version.hxx`, the CMake package version
and the libraries' file versions stay upstream's (8.0.2), and so does the
shared libraries' Linux SONAME scheme, because a TigerOCCT build must be a
drop-in for the OCCT release it is based on. A TigerOCCT change that would
break source or binary compatibility with that release is not made within a
revision. The TigerOCCT version is carried by the package's name and record.

## Licence obligations

OCCT, and so TigerOCCT, is distributed under the **GNU LGPL 2.1 with the Open
CASCADE exception** (`licensing.md` records the approval). Every package meets
the obligations of a modified LGPL library:

| Obligation | How a package meets it |
| --- | --- |
| Licence text | `LICENSE_LGPL_21.txt` and `OCCT_LGPL_EXCEPTION.txt` at the package root, unchanged |
| Copyright and attribution | Every upstream source file keeps its notice; `TIGEROCCT-NOTICE.txt` names Open CASCADE SAS and the contributors; third-party portions' notices are in `THIRD-PARTY-NOTICES.md` |
| Modification notice (LGPL 2.1 §2a, §2c) | `TIGEROCCT-NOTICE.txt` states that this is a modified OCCT, the upstream release and commit it is modified from, the TigerOCCT commit, and how to list every modification; each change is a dated commit in the public repository |
| Corresponding source (§4, §6) | The source archive of the exact tree is produced with every package and distributed alongside it, and the public repository holds the commit |
| Relinking and replacement (§6) | The toolkits are shared libraries; the source archive with `tiger/docs/build.md` rebuilds them with the same options, and a rebuilt or modified toolkit replaces its file without relinking the application |

A distributor of a TigerOCCT package - or of an application that ships its
libraries, such as Tiger3dForge - passes on the archive's licence and notice
files and offers the corresponding source archive from the same place as the
binaries. No package is published without its source archive.

## Releases

TigerOCCT follows TigerAiCore's release model (TigerAiCore
`docs/release-model.md`), adapted to a C++ library:

- **Release commit.** Only the Architect's promotion of `dev` to `main`
  produces a release commit; nothing is released or tagged from `dev`.
- **Release action.** One manually started workflow on `main`, given the
  version, builds the package profile once per platform from exactly that
  commit with the same `tiger/tools` scripts (`New-TigerOcctPackage.ps1
  -Release`, which refuses a modified tree and gives the release version
  without build metadata), records the release set, and creates the annotated
  tag `v<version>` and a draft GitHub Release `TigerOCCT <version>` with the
  notes in `.github/release-notes/<version>.md`.
- **Release set.** Recorded in `release-artifacts.json` by the artifact kinds
  of TigerAiCore's release record:

  | Artifact | Kind |
  | --- | --- |
  | `TigerOCCT-<version>-windows-x64.zip`, `TigerOCCT-<version>-linux-x64.tar.gz` | `LibraryPackage`, one per platform |
  | `TigerOCCT-<version>-source.tar.gz` | `SourcePackage`: the complete corresponding source the LGPL requires beside the binaries, built by the release action from the release commit (GitHub's generated tag archives are not part of the set) |
  | `tigerocct-package-windows-x64.json`, `tigerocct-package-linux-x64.json` | `PackageMetadata`: each package's record, distributed beside it (the copy inside a package is part of that package) |
  | `LICENSE_LGPL_21.txt`, `OCCT_LGPL_EXCEPTION.txt` | `License` |

  `release-artifacts.json` and `SHA256SUMS.txt` are the release record and its
  checksums, not artifacts of the set. No privacy statement applies: TigerOCCT
  is a library that collects, stores and transmits nothing.
- **Validation** retrieves the drafted set, proves it against the record, and
  runs `Test-TigerOcctPackage.ps1` on each platform (Windows locally,
  Linux in TigerLinuxLab) and the Tiger3dForge workload against it.
- **Publication** is the Architect's.

Status: **no release workflow exists yet and nothing has been released.**
TigerAiCore's release record has the artifact kinds the set needs
(`LibraryPackage`, `SourcePackage` and `PackageMetadata`, TigerAiCore 1.37.0).
Before the first release, the release action itself - the only hosted CI
TigerOCCT will have, while GitHub Actions stay disabled until then - is
written and its first run closed as TigerAiCore's open-loop rule requires,
including whether a hosted Windows image provides the v145 toolset, or whether
the action pins an available toolset and the release documents it.
