# Lessons learned

Current, non-obvious knowledge that prevents repeating costly mistakes in
TigerOCCT. Owning documents: `tiger/docs/`.

## Draw tests run in the build's own environment, never a hand-tuned one

Setting `CSF_FPE=1` (floating-point exception traps) for a Draw run on a build
configured with upstream's default `BUILD_ENABLE_FPE_SIGNAL_HANDLER=OFF` made
71 of the 959 smoke cases fail - every `chamfer *_sequence` case, the `evolved
voluved` grid - as `child killed: unknown signal` / `no final message is
found`, which reads exactly like a kernel crash. With the configured
`CSF_FPE=0` all of them pass or report upstream's own `BAD` status.
`Test-TigerOcct.ps1` therefore sets only what upstream's scripts cannot know
(the installation root, the test scripts and dataset paths) and takes
everything else from the installed `custom_*` and `env` scripts. Before
calling a Draw crash an OCCT defect, rerun the case in that environment.

## Upstream's Windows environment scripts assume the Windows install layout

With `INSTALL_DIR_LAYOUT=Unix` on Windows (the layout Tiger3dForge and TigerOCCT
packages use) the installed `bin/env.bat` takes `CASROOT` as its own folder,
`bin/`, so every path its `custom_*` script derives (`bin/bin`,
`bin/share/...`) is wrong and `TCL_DIR` lacks `THIRDPARTY_DIR`. DRAWEXE then
either fails to start (`0xC0000135`, Tcl not found) or starts without
`DrawResources`, where `testgrid` is an unknown command - and a script run
with `-f` exits 0 either way. `Test-TigerOcct.ps1` sets `CASROOT`,
`THIRDPARTY_DIR`, `VCVER` and `ARCH`, runs the `custom_*` script and then
`env.bat`, and treats a Draw run with no test cases as a failure, never as a
pass.

## PowerShell argument passing: arrays and quoting

### `pwsh -File` cannot pass an array parameter

`pwsh -File script.ps1 -ArgumentList a, b` binds the single string `a,b` (or
misbinds what follows), and `--` is not honoured. Scripts that take a list
either split a comma-separated value themselves (`Initialize-TigerOcctDependencies.ps1 -Id`)
or are called with `&` from PowerShell (`Invoke-TigerOcctLimited.ps1
-ArgumentList`, as the `tiger/tools` scripts do).

### `Start-Process -ArgumentList` does not quote

It joins the arguments with spaces, so `-DBUILD_ADDITIONAL_TOOLKITS=TKFillet
TKPrim` reaches CMake as two arguments; on Linux, `Get-Command` may also return
`/usr/bin/x` and `/bin/x` together. Child processes with an argument list go
through `Invoke-TigerOcctProcess` (`TigerOcct.psm1`, `ProcessStartInfo.ArgumentList`),
or the limiter on Windows; never `Start-Process`.

## A kernel correction is judged on a corpus, not on the case it fixes

The first `Approx_SameParameter` correction made `precision-bit-driver` build,
passed its new tests and changed no GTest; Tiger3dForge's corpus, under library
substitution, then showed the Utah teapot's shell invalid. The function's early
returns (the curve already same-parameter, too few points) still reported the
uniformly sampled tolerance, so two paths of one function judged deviation
differently. Likewise, discarding every stalled fillet prolongation fixed the
Panda case and broke `chamfer dist_dist_complex B8`, and judging a blend's
reached 2d tolerance (parametric, not a distance) refused results that were
within their 3d tolerance. Run every correction against the 39 Tiger3dForge
example models that fillet or chamfer and the affected Draw groups before
calling it done, and make every exit of a changed function report the same
measure.
