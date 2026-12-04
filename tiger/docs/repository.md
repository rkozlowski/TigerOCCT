# Repository topology and upstream synchronization

## Remotes

| Remote | URL | Use |
| --- | --- | --- |
| `origin` | `https://github.com/rkozlowski/TigerOCCT.git` | TigerOCCT itself: a public GitHub fork of OCCT |
| `upstream` | `https://github.com/Open-Cascade-SAS/OCCT.git` | **Fetch only.** The official OCCT repository, read for releases and fixes |

Nothing is ever pushed to `upstream`. A checkout makes that mechanical by
disabling the remote's push URL, once, after adding it:

```powershell
git remote add upstream https://github.com/Open-Cascade-SAS/OCCT.git
git remote set-url --push upstream DISABLED-upstream-is-fetch-only
```

## Branches and tags

| Ref | Role |
| --- | --- |
| `main` | Stable and release branch, and the GitHub default branch. Releases and release tags come only from it. It changes only by the Architect's promotion of `dev`, which preserves history. |
| `dev` | The permanent development branch: all TigerOCCT work is committed and pushed here (TigerAiCore's permanent development branch workflow; `AGENTS.md`). |
| `origin`'s `IR`, `master`, `OCCT-*` branches and its `V*` tags | GitHub's copies of upstream's refs, made when the fork was created. They are upstream's, never TigerOCCT's: TigerOCCT never pushes to, merges into, or tags on them, and never pushes any other upstream branch or tag to `origin`. |

TigerOCCT's own tags - created only by a release from `main` - are named
`v<version>` (for example `v8.0.2-tiger.1`), which can never be confused with
upstream's `V8_0_2` style.

## Baseline

TigerOCCT is based on the **official OCCT 8.0.2 release**: tag `V8_0_2`,
commit `83f9abe9477af36e4ca218e1468068aed052779f`. `main` and `dev` both start
at exactly that commit, and `tiger/Version.toml` records it. The baseline is a
released tag, never a moving upstream branch such as `IR` or `master`.

Every TigerOCCT change is a commit after the baseline, so

```powershell
git log --oneline V8_0_2..dev          # every TigerOCCT commit
git diff --stat V8_0_2 dev -- src adm  # TigerOCCT's modifications of OCCT source and build
```

always list them. Commits carry TigerAiCore's `[TigerOCCT]` subject prefix;
infrastructure (`tiger/`, root TigerOCCT files) and OCCT source changes are
never mixed in one commit, and each OCCT source change is one focused concern.

## Taking in a new upstream release

Moving to a new upstream release changes the baseline and is done only as a
task the Architect authorizes. On `dev`, with a clean working tree:

1. **Fetch, read-only**: `git fetch upstream --tags`. Confirm the tag is an
   official release on upstream's releases page and note its commit.
2. **Review what changed**: `git log --oneline <old tag>..<new tag>` and
   `git diff --stat <old tag> <new tag>`, with particular attention to files
   TigerOCCT has changed (`git diff --name-only <old tag> dev -- src adm`).
3. **Merge the tag** - never rebase, squash or force-push - in a work branch,
   so `dev` only moves once the result is verified:

   ```powershell
   git switch -c sync/<new tag> dev
   git merge --no-ff --no-commit <new tag>
   ```

   Resolve conflicts on their merits. The three upstream GitHub workflow files
   TigerOCCT removed (see *GitHub*) come back as modify/delete conflicts;
   keep them removed with `git rm`. A conflict in a TigerOCCT source change
   means the change is re-examined against upstream's new code, not forced in.
   Commit with the subject `[TigerOCCT] Merge upstream OCCT <version> (<tag>)`.
4. **Update the version source and dependencies**: in `tiger/Version.toml` the
   `upstream`, `upstream_tag` and `upstream_commit`, and `revision = 1`. If
   upstream's prebuilt third-party bundle, test dataset or Google Test version
   changed, update `tiger/dependencies.json` with the new SHA-256 values and
   evaluate each changed item's licence again (`licensing.md`).
5. **Verify as a new baseline**: both build profiles on Windows and Linux, the
   GTest suite and the `full` Draw tier, the Tiger3dForge workload, each
   compared with the previous baseline (`build.md`). Record the result in
   `baseline.md`: new failures, failures that no longer occur, and timing
   changes.
6. **Integrate**: fast-forward `dev` to the verified work branch
   (`git switch dev; git merge --ff-only sync/<new tag>`) and push `dev`.

## Taking in a selected upstream fix

A fix upstream has published after the baseline - on a release branch, `IR` or
`master` - may be taken in before the next release when a TigerOCCT task needs
it:

```powershell
git fetch upstream
git cherry-pick -x -e <upstream commit>
```

`-x` records the upstream commit in the message; `-e` lets the subject take
the `[TigerOCCT]` prefix (for example `[TigerOCCT] Upstream fix: <upstream
subject>`). One upstream commit per TigerOCCT commit, with the tests that show
the defect and its fix. When the next upstream release containing the fix is
merged, Git resolves the duplicate change; any conflict is resolved in
upstream's favour unless TigerOCCT changed the code since.

## GitHub

- **Workflows.** Upstream's GitHub Actions workflows
  (`build-and-test-multiplatform.yml`, `daily-ir-vcpkg-configure.yml`,
  `master-validation.yml`) are removed on `dev`: they would build and test on
  hosted runners for every pull request and push, and one runs daily on a
  schedule. TigerOCCT builds and tests on Tiger Lab infrastructure
  (`build.md`), not hosted CI. `.github/actions/` stays, unused, as upstream's.
  Until `dev` is promoted, `main` and the fork-time upstream branches still
  contain those workflow files; none of them runs, because the fork has never
  enabled its workflows (GitHub does not run a fork's workflows, schedules
  included, until the owner enables them in the Actions tab), and none must be
  enabled. TigerOCCT's one workflow is its release action,
  `.github/workflows/release.yml`, started only by hand (`distribution.md`,
  *Releases*). Actions are enabled for it only **after** `dev` is promoted to
  `main`: until then `main` carries upstream's workflows, and a schedule runs
  from the default branch.
- **Upstream publishing.** Nothing TigerOCCT does publishes to upstream:
  `upstream` is fetch-only, TigerOCCT opens no pull requests or issues
  upstream, and diagnostic material stays here.
- **Entry page.** `.github/README.md` is TigerOCCT's GitHub front page; the
  root `README.md` stays upstream's.
