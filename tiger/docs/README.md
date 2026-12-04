# TigerOCCT

TigerOCCT is a public fork of [Open Cascade Technology](https://github.com/Open-Cascade-SAS/OCCT)
(OCCT), the open-source geometric modelling kernel, maintained with a focus on
**geometric correctness, reliability and performance**.

## Relationship to OCCT

TigerOCCT is OCCT. It starts from an official upstream release - currently
**OCCT 8.0.2** (tag `V8_0_2`, commit `83f9abe9477af36e4ca218e1468068aed052779f`) -
and carries focused, documented TigerOCCT changes on top of it. Upstream's
source layout, build system, public API, coding conventions, documentation,
copyrights and licence are kept as they are; TigerOCCT's own material lives
under `tiger/` and in a few root files.

- Changes to OCCT source follow upstream's own conventions
  ([developer instructions](https://github.com/Open-Cascade-SAS/OCCT/blob/IR/.github/copilot-instructions.md),
  [contribution guide](https://occt3d.com/dev/doc/overview/html/contribution.html)),
  so each one stays reviewable as an OCCT change and could be offered upstream.
- TigerOCCT does not contribute upstream on its own: no contributor agreement
  has been authorized, and nothing - code, issues or diagnostic material - is
  submitted to the OCCT project unless the Architect decides so.
- New upstream releases and selected upstream fixes are taken in deliberately,
  with history preserved ([repository.md](repository.md)).

## Relationship to Tiger3dForge

Tiger3dForge, an intent-first, source-driven 3D modelling system, is
TigerOCCT's first consumer, and TigerOCCT is its sole geometry kernel. A
TigerOCCT package ships the OCCT toolkits Tiger3dForge links (TKFillet, TKPrim,
TKOffset, TKMesh, TKV3d, TKOpenGl and what they need), and Tiger3dForge's
example models are part of TigerOCCT's baseline measurements. TigerOCCT stays a
general OCCT: nothing in it is specific to Tiger3dForge.

The Architect settled how the two work together (2026-12-04):

- **Tiger3dForge develops against TigerOCCT's current `dev` code**, built from
  source. Its `tools/Provision-TigerOcct.ps1` asks this repository for the
  version of its working tree (`TigerOcct.psm1`), and when that version is not
  the one installed, builds the `package` profile incrementally
  (`Build-TigerOcct.ps1`), packages it with its corresponding source
  (`New-TigerOcctPackage.ps1`) and installs exactly that package. The version
  names the exact source - the commit, and for uncommitted changes the
  working tree's Git tree ([distribution.md](distribution.md)) - so a changed
  kernel is always rebuilt and an unchanged one never is, and every
  Tiger3dForge artifact names the kernel it carries.
- **Geometry work crosses both repositories as one loop**: reproduce in
  Tiger3dForge, find whether the defect is Tiger3dForge's or the kernel's,
  correct it where it is - here by OCCT's conventions with this repository's
  own tests - rebuild incrementally, verify in Tiger3dForge, and repeat until
  Tiger3dForge's acceptance delivers a verified installer. A task that writes
  both names both in its TigerAiCore `[Repositories: ...]` header.
- **A TigerOCCT release is not a prerequisite** of Tiger3dForge's development,
  tests, acceptance or development installers; no release, tag, workflow run
  or promotion stands between a kernel correction and a Tiger3dForge
  installer that carries it.
- **Release readiness is established in Tiger3dForge**: a TigerOCCT revision
  is ready for release when a Tiger3dForge candidate built on it has passed
  Tiger3dForge's acceptance (its `docs/development/verification.md` names the
  kernel of each accepted slice). This repository's own tests - GTest, the
  Draw tiers - stay required for every change here; they are necessary, not
  sufficient.

## Principles

- **Correct before fast.** A geometric result is either right or reported as a
  failure; a change that makes a result faster but less right is not progress.
- **Evidence for every claim.** Every change is measured against a recorded
  baseline - OCCT's own GTest and Draw regression coverage and representative
  workloads - on Windows and Linux. Known defects are recorded, never hidden,
  and no test is weakened, skipped or re-baselined to make a run pass.
- **Focused, distinguishable changes.** One concern per commit; TigerOCCT's
  changes are always listable against the upstream release they are based on.
- **Upstream compatibility.** OCCT's API and ABI conventions are kept, and the
  upstream version stays visible in every TigerOCCT version.
- **Licence obligations met in every package**: corresponding source,
  attribution, modification notice and the means to relink
  ([distribution.md](distribution.md)).

## Documents

| Document | Owns |
| --- | --- |
| [repository.md](repository.md) | Remotes, branches, the baseline, upstream synchronization, GitHub configuration |
| [build.md](build.md) | Prerequisites, build profiles, commands, execution limits, testing, the Linux Lab |
| [baseline.md](baseline.md) | The verified 8.0.2 baseline: conditions, results, timings, known defects |
| [changes.md](changes.md) | TigerOCCT's corrections to the OCCT source: defect, cause, correction, tests, evidence, cost |
| [distribution.md](distribution.md) | Package contents, versioning, release model, LGPL obligations |
| [licensing.md](licensing.md) | Licensing decisions and the evaluation of every third-party item |

The upstream documentation (`README.md`, `dox/`, `.github/`) is OCCT's and is
kept unchanged.
