---
TigerAiCore.version: 1.37.0
---

# Claude instructions

<!-- TigerAiCore:begin version="1.37.0" sha256="af7b883b13d1faaab83b76e41a2c18bffea68c77b43f1a90bf6f063460758630" -->
## TigerAiCore inherited rules (Claude)

<!-- Managed content. Author these rules in CLAUDE.core.md in the TigerAiCore repository, never in a project copy. -->

@AGENTS.md

Claude Code imports `AGENTS.md` through the line above. The bootstrap, the
inherited TigerAiCore rules, and the project-specific instructions live there
and are not repeated here.

- Keep only Claude-specific behavior or constraints in `CLAUDE.md`, below this
  managed block.
- `CLAUDE.md` carries its own `TigerAiCore.version` front matter and is
  synchronized from `CLAUDE.core.md` by the same tool that synchronizes
  `AGENTS.md`.
- If `AGENTS.md` is missing or its managed block is stale, fix that first;
  Claude-specific rules never substitute for the shared rules.
<!-- TigerAiCore:end -->

## Project-specific instructions

The project instructions are in `AGENTS.md`, imported above: what TigerOCCT is,
which rules govern workflow and which govern OCCT source, repository and legal
constraints, execution limits, and delegation. They are not repeated here.

Claude-specific notes:

- Run builds and tests through the `tiger/tools` scripts or
  `tiger/tools/Invoke-TigerOcctLimited.ps1` (call it with `&`, not
  `pwsh -File`, when passing `-ArgumentList`). Long runs go in the background.
  Never start `cmake --build`, `msbuild`, `DRAWEXE` or a test binary directly.
- Under the CPU limit a clean Windows build takes about 17 minutes for the
  package profile and 40 for verification; the smoke Draw tier about a minute;
  the Tiger3dForge workload about 35 minutes per repetition. Run long work in the
  background and size test tiers to the question being asked.
