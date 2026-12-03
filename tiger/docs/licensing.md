# Licensing

TigerAiCore's licensing policy governs every third-party introduction; this
project's overrides are in `LicensingPolicy.toml`. This document records the
decisions and the evidence for each item TigerOCCT builds, ships or uses.

## Decisions

| Decision | Recorded in |
| --- | --- |
| **Open Cascade Technology under LGPL 2.1 with the Open CASCADE exception is approved for TigerOCCT** - the maintained OCCT fork in this repository - by the Architect's specific approval in the TigerOCCT bootstrap task (2026-12-02). It is not a general approval of LGPL material: any other LGPL dependency is evaluated on its own and goes to the Architect. | `LicensingPolicy.toml`, rule `linked-code-lgpl-2.1-only-with-occt-exception-occt` |
| No project-specific attribution decision: a new attribution obligation needs the Architect's review, as in TigerAiCore's default. | `LicensingPolicy.toml`, `[attribution]` |
| **The Unicode, Inc. ConvertUTF code (`Unicode-3.0`) and the DelaBella triangulation (`MIT`) compiled into the packages are approved, with their notice and attribution obligations**, by the Architect (2026-12-03). Both licences are automatically approved with conditions by TigerAiCore's default policy (`permissive-unicode-3.0`, added in TigerAiCore 1.37.0, and `permissive-mit`); the Architect's approval settles the one condition this project leaves at the gate, the attribution, for these two portions only. Every package meets it with `THIRD-PARTY-NOTICES.md`. | This document, *Open Cascade Technology 8.0.2* |
| **Tcl/Tk is approved for build and test use only, without distribution**, by the Architect (2026-12-03): the interpreter of OCCT's Draw test harness in the verification build. It is never linked into, shipped with or published beside a package; any distribution would need a new decision. | This document, *Build and test material* |

## Open Cascade Technology 8.0.2

| | |
| --- | --- |
| Material | OCCT 8.0.2, tag `V8_0_2`, commit `83f9abe9477af36e4ca218e1468068aed052779f`, `https://github.com/Open-Cascade-SAS/OCCT` |
| Observed licence | `LICENSE_LGPL_21.txt` (GNU LGPL 2.1) and `OCCT_LGPL_EXCEPTION.txt` (Open CASCADE exception 1.0) at the root; every source file's header names both. SPDX: `LGPL-2.1-only WITH OCCT-exception-1.0` |
| Rule | The Architect-approved rule above (`automatically-approved-with-conditions`) |
| Conditions met by | Preserved notices; packages with licence texts, modification notice, corresponding source and shared libraries (`distribution.md`) |

OCCT's source tree also contains third-party portions under their own terms.
Those compiled into a package's toolkits, found by scanning the 19 shipped
toolkits' sources for notices other than Open CASCADE's and Matra Datavision's:

| Portion | Where | Licence | Status |
| --- | --- | --- | --- |
| Unicode, Inc. ConvertUTF code | TKernel, `NCollection_UtfIterator.lxx` | Unicode License v3 (`Unicode-3.0`), the standard text without extra terms | Compiled in. **Approved**: TigerAiCore's `permissive-unicode-3.0` rule, with the attribution the Architect approved (*Decisions*). The notice is reproduced in every package's `THIRD-PARTY-NOTICES.md`; `New-TigerOcctPackage.ps1` copies it from the source and refuses to package when it no longer finds it in its expected form, which returns it to review. |
| DelaBella Delaunay triangulation, (c) 2018 GUMIX - Marcin Sokalski | TKMesh, `BRepMesh/delabella.*` | MIT | Compiled in. **Approved**: `permissive-mit`, with the attribution the Architect approved (*Decisions*). The notice is reproduced in `THIRD-PARTY-NOTICES.md`, copied and checked the same way. |
| RINA S.p.A. original implementation | TKernel, `Message_*` | OCCT's LGPL 2.1 with exception (contributed code; the notice credits the original implementation) | Covered by the OCCT approval. |
| DejaVu Sans Latin subset (Bitstream Vera licence) | TKService, `Font_DejavuSans_Latin_woff.pxx` | Bitstream Vera / DejaVu terms | **Not compiled**: guarded by `HAVE_FREETYPE`, and FreeType is off. Not used. Enabling FreeType would need its own font and FreeType evaluation. |

The full source tree contains further optional and unbuilt components with their
own notices (for example the STEP parser's generated Bison/flex code, outside
the package closure). They are distributed only as part of OCCT's unmodified
source, with their notices kept; none is in a package's binaries.

## Build and test material (never shipped)

`tiger/dependencies.json` pins each by SHA-256. None is linked into, or
distributed with, a TigerOCCT package; each stays in the ignored work folder.

| Material | Licence | Evaluation |
| --- | --- | --- |
| Google Test 1.16.0 | `BSD-3-Clause` (its `LICENSE`) | Automatically approved with conditions. Compiled only into the verification build's `OpenCascadeGTest`, which is not distributed, so no attribution obligation arises. |
| Tcl/Tk 8.6.15 (Open Cascade's prebuilt Windows bundle, `3rdparty-vc14-64.zip` of the 8.0.2 release; SHA-256 `41e25470…7e3a`) and Ubuntu's `tcl8.6-dev` on Linux | Tcl/Tk licence (`TCL`; `lib/tk8.6/license.terms`, SHA-256 `2cde822b…e198`: BSD-like permission to use, copy, modify and distribute with the notice retained) | Not an automatically approved licence. **Approved by the Architect for build and test use only, without distribution** (*Decisions*): the interpreter of OCCT's own Draw test harness in the verification build, never linked into or shipped with a package. |
| OCCT test dataset `opencascade-dataset-7.9.0` (upstream release asset, SHA-256 `a92ed91c…026c`) | No licence stated in the archive | Shape files upstream publishes for its own Draw tests and its CI downloads. Downloaded on demand into the work folder, used only as test input, **never committed or redistributed**. |

## Tiger3dForge material

The Tiger3dForge workload reads Tiger3dForge's own example models and staged
application from its checkout and copies them into the ignored work folder
only. Nothing of Tiger3dForge is committed to TigerOCCT, which is public;
`baseline.md` records results, not models.
