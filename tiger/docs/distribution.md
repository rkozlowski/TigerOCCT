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
`8.0.2-tiger.1+g83f9abe9477a`, and for a working tree with uncommitted
changes `8.0.2-tiger.1+g83f9abe9477a.dirty.t<tree>`, `<tree>` the first twelve
digits of the Git tree of exactly that content (`TigerOcct.psm1`,
`Get-TigerOcctWorkingTree`: the index's copy with every change added, never
the repository's own index), so a development package can never pass for a
release and two different working trees never share a version. The same
content committed names the same tree.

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
- **Release action.** `.github/workflows/release.yml`, "Release TigerOCCT",
  started by hand on `main` with the version `tiger/Version.toml` records
  (the input's default; the gate refuses a disagreement). Every decision is a
  `tiger/release` script a maintainer can run locally; the workflow only orders
  them and moves files between jobs, with TigerSetup's proven mechanics:

  | Job | Runner | Script | What it proves or makes |
  | --- | --- | --- | --- |
  | prerequisites | `ubuntu-26.04` | `Assert-ReleaseCommitReady.ps1` | the run is on `refs/heads/main`; the version form and `tiger/Version.toml`; the workflow's default; the release notes; the licence files in the commit; a dated TigerOCCT notice in every modified OCCT file; the commit on `origin/main`; the tag still free |
  | source | `ubuntu-26.04` | `Export-TigerOcctSource.ps1` | the source archive of the commit (`git archive`, LF as committed, `SOURCE_COMMIT`) |
  | build | `windows-2025`, `ubuntu-26.04` | `Test-ReleaseRunner.ps1`, `Build-ReleasePackage.ps1` | from the **extracted source archive**, with no Git checkout: the toolchain is present, then the package profile clean (`Build-TigerOcct.ps1 -Release`, which only the release action on `main` may run), the package and its record naming the archive's SHA-256 and the run, and `Test-TigerOcctPackage.ps1` |
  | record | `ubuntu-26.04` | `New-ReleaseSet.ps1` | the set assembled; every package record, inside and beside the package, names the version, release, the commit, a clean source, the set's source archive and the run; `release-artifacts.json` and `SHA256SUMS.txt` written and proved |
  | publish | `ubuntu-26.04`, environment `release` | `Publish-DraftRelease.ps1` | the received set is the recorded one; the annotated tag `v<version>` by github-actions[bot] naming the record's SHA-256 and the run; the draft GitHub Release `TigerOCCT <version>` with `.github/release-notes/<version>.md` and the set. Nothing is published |

  Because the binaries are built from the extracted archive, the set's
  `SourcePackage` is by construction their corresponding source. A rerun of a
  failed job completes the same release; an existing tag or draft is accepted
  only when it is this release's, and nothing is moved or replaced.
- **Release set.** Recorded in `release-artifacts.json` by the artifact kinds
  of TigerAiCore's release record (TigerAiCore 1.37.0):

  | Artifact | Kind |
  | --- | --- |
  | `TigerOCCT-<version>-windows-x64.zip`, `TigerOCCT-<version>-linux-x64.tar.gz` | `LibraryPackage`, one per platform |
  | `TigerOCCT-<version>-source.tar.gz` | `SourcePackage`: the complete corresponding source the LGPL requires beside the binaries (GitHub's generated tag archives are not part of the set) |
  | `tigerocct-package-windows-x64.json`, `tigerocct-package-linux-x64.json` | `PackageMetadata`: each package's record, distributed beside it and byte-identical to the copy inside it |
  | `LICENSE_LGPL_21.txt`, `OCCT_LGPL_EXCEPTION.txt` | `License`: the exact bytes the release commit holds |

  `release-artifacts.json` and `SHA256SUMS.txt` are the release record and its
  checksums, not artifacts of the set. No privacy statement applies: TigerOCCT
  is a library that collects, stores and transmits nothing.
- **Modification notices.** Every OCCT file TigerOCCT modifies carries, as a
  comment near its top, `Modified by TigerOCCT on <date>: <what>`, the date
  being that of a commit that changed it (LGPL 2.1 §2a); files TigerOCCT adds
  carry its own copyright, and `tiger/`, `.github/` and the agent files are
  TigerOCCT's own. The prerequisites gate refuses a release commit with a
  modified file that lacks such a notice.
- **Development packages are never releases.** Only the release action on
  `main` can build the release version: elsewhere a build carries
  `+g<commit>` (`.dirty.t<tree>` for a modified tree), its record says
  `release: false`, and its notice says it is a development build, not a
  release - and for a modified tree, a local test build never to be
  distributed. The record job refuses any package that is not a clean release
  build of the commit.
- **Validation** of the draft, before publication:
  1. `tiger/release/Get-ReleaseArtifacts.ps1 -Version <version>` downloads the
     draft's set with `gh` and proves it: GitHub's digests, the record and
     checksums, the tag's provenance, the run (manual, on `main`, that commit,
     success), both package records and the licence bytes;
  2. `Test-TigerOcctPackage.ps1 -PackageDirectory <set> -Version <version>`
     on Windows, under the CPU limit;
  3. `Invoke-TigerOcctLinuxLab.ps1 -TestPackageDirectory <set>` for Linux: the
     same test in TigerLinuxLab with the scripts of the set's own source
     archive, building nothing;
  4. Tiger3dForge's acceptance of the release's revision - which normally
     already happened on `dev`, since release readiness is established there
     ([README](README.md#relationship-to-tiger3dforge)) - and, for the draft's
     own binaries, Tiger3dForge's `tools/Provision-TigerOcct.ps1 -PackagePath
     <set's Windows package>` and a Tiger3dForge build and test against it.
- **Rehearsal.** Before the first release the tooling is proved locally on a
  development candidate: one exported source archive, the Windows package
  built from it under the CPU limit (`Build-ReleasePackage.ps1 -Rehearsal`),
  the Linux package from the same archive in TigerLinuxLab
  (`Invoke-TigerOcctLinuxLab.ps1 -SourceArchive`), the set assembled and
  proved (`New-ReleaseSet.ps1 -Rehearsal`,
  `Get-ReleaseArtifacts.ps1 -ArtifactDirectory -Rehearsal`) and the publish
  plan shown (`Publish-DraftRelease.ps1 -PlanOnly`). The plan reads the
  release notes of the version it is given, so for the development version it
  runs in a scratch clone of the commit that carries a copy of the notes under
  that version. `Test-ReleaseTooling.ps1`
  tests the gates against synthetic sets. A rehearsal set is evidence, never a
  release.
- **Publication** is the Architect's: promoting `dev` to `main`, starting
  the release action, reviewing the validated draft and publishing it.

Before the first run, and only after the promotion has removed upstream's
workflows from `main` (`repository.md`, *GitHub*), the Architect enables GitHub
Actions for the repository - `release.yml` is then the only workflow, and it
uses only GitHub's own actions (`actions/checkout`, `actions/upload-artifact`,
`actions/download-artifact`) - and creates the environment `release`,
restricted to the `main` branch. What only
the first run can show: that the hosted images still provide what
`Test-ReleaseRunner.ps1` checks - Visual Studio 2026 with the v145 toolset on
`windows-2025`, GCC 13 or newer on `ubuntu-26.04` - and the hosted build's
duration under the CPU limit, which on a 4-processor runner gives the build 2
processors (the timeout allows 4 hours). The runner check names a changed
image in seconds; the run then fails before building, and nothing is tagged.
