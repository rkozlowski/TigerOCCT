# Changes to OCCT 8.0.2

TigerOCCT's corrections to the OCCT source, each against the 8.0.2 baseline
([baseline.md](baseline.md)): the defect, its cause, the correction, the
regression tests that fail without it and pass with it, and the evidence that
it improves results without making others worse. Every correction is one
commit that changes OCCT source and its tests only, so
`git log V8_0_2.. -- src tests` lists them all; this document explains them. They are written to upstream's conventions and
could be offered upstream, but nothing has been submitted.

The evidence comes from three sources:

- OCCT's own GTest and Draw regression suites, compared with the baseline
  (`Test-TigerOcct.ps1 -Baseline`);
- the new regression tests, each shown to fail with the unmodified library
  and with every other correction of the same toolkit present;
- Tiger3dForge's models, the kernel's libraries replaced under an unchanged
  `tiger-3d` 0.30.0.29 executable, and its fillet captures - the exact inputs
  of failed fillets - run by a standalone program; the captures and any
  geometry derived from licensed artwork stay with Tiger3dForge, never here.

## Fillets

Four corrections in TKFillet. Together, with the rest of the library as 8.0.2
builds it: `OpenCascadeGTest` passes (the three tests below added), and the
full Draw grid has no new failure against the baseline; `chamfer
dist_dist_complex B8` needs the prolongation correction's trial
approximation (a prolongation discarded without it fails that chamfer). Two
timing cases failed once and passed on rerun (*Timing-sensitive Draw cases* in
[baseline.md](baseline.md)).

### A reframing behind the walk is refused

**Defect.** A fillet whose stripe is prolonged past a free vertex along a wall
whose continuation turns back (a cubic past its domain, for instance) fails
with `PerformSurf : Failed approximation!`, or is built from a surface that
does not follow the blend.

**Cause.** `BRepBlend_Walking::InternalPerform` reframes a section that crosses
a restriction onto the restriction. It accepted a reframing anywhere up to the
current section, also one behind the last accepted section: a solution on
another branch of the blend, which made the walked line fold back.

**Correction.** A reframing must lie between the last accepted section and the
current one (`BRepBlend_Walking.cxx`).

**Test.** `BRepFilletAPI_MakeFilletTest.Build_ReframingBehindLastSection_RollingBallFillet`:
the fillet of a cubic arriving at a re-entrant corner whose continuation
hairpins past it; done, valid, and within the 3d tolerance of the rolling-ball
surface. It fails with 8.0.2 and with every other fillet correction but this.

### A prolongation that cannot be approximated is discarded

**Defect.** The same configuration, where the wall past the vertex folds: the
stripe fails, or is approximated by a surface outside its tolerance.

**Cause.** `ChFi3d_Builder::ComputeData` prolongs a stripe towards a target
past its vertex (`BRepBlend_Walking::Continu`). Where the wall folds, the walk
stalls before the target without reaching a restriction: the sections
approach a singular one and move ever faster along the surfaces as the guide
advances. The stalled sections were kept, and no surface within the tolerance
passes through them.

**Correction.** A stalled prolongation over which the blend surface cannot be
approximated within the 3d tolerance - approximated as `CompleteData`
approximates the stripe - is discarded, as `BRepBlend_Walking::Continu`
already discards a prolongation along a restriction that does not end on the
other surface (`ChFi3d_Builder_6.cxx`). A stalled prolongation that can be
approximated is kept: a chamfer (`chamfer dist_dist_complex B8`) needs one.

**Test.** `BRepFilletAPI_MakeFilletTest.Build_StalledProlongation_RollingBallFillet`.

**Cost.** The trial approximation runs only on a stalled prolongation that
reached no restriction. On Tiger3dForge's 39 example models that fillet or
chamfer, none slower: total CPU time is that of the same library discarding
such prolongations without a trial (226.8 s against 225.8 s). Where the trial
fails, it costs what a failing approximation costs: the regression test's
fillet takes 1.4 s instead of 0.03 s, and the Panda outline with sound handles
3.6 s instead of 1.2 s - against no fillet at all with 8.0.2.

### A blend approximation that misses its tolerance is a failure

**Defect.** A fillet or chamfer succeeds with a blend surface far from the
blend it approximates - by 0.13 mm on a 0.1 mm fillet in the synthetic case
above with 8.0.2 - and passes the validity check, because the edges built on
it take the missed tolerance as theirs.

**Cause.** `BRepBlend_AppSurface` reports a result (`IsDone`) whenever it has
one, and `ChFi3d_Builder::CompleteData` stored it without comparing the
reached 3d tolerance with the one it asked for.

**Correction.** `CompleteData` refuses an approximation whose reached 3d
tolerance exceeds the asked one. The 2d tolerance is not judged: it is
parametric, and the edges built on the 2d curves are given the 3d deviation of
their curves on surface.

**Test.** No case of the regression suites, Tiger3dForge's models or the
synthetic cases reaches this refusal once the corrections above are present:
it guards the class of result, and the prolongation correction relies on the
same comparison. With 8.0.2 otherwise unchanged, the synthetic case at
`epsilon` 0.2 turns from a valid-looking fillet 0.13 mm off the blend into a
reported failure. In the Draw grid the only approximation that misses its
tolerance is `blend simple Y7` (79.6 mm reached for 1e-4 asked), which fails
anyway and is upstream's declared `TODO OCC22739`.

### An edge whose first derivative vanishes at a vertex can be filleted

**Defect.** `BRepFilletAPI_MakeFillet::Add` throws `gp_VectorWithNullMagnitude`
for an edge whose curve has a null first derivative at a vertex - a cubic
Bezier segment with a control point on its end point, common in imported
outlines and type. The curve and the wall it sweeps are valid.

**Cause.** The fillet takes directions from first derivatives (the edge's
direction of travel in `PerformElement`, the spine's tangent in
`ChFiDS_Spine::D1`), surface normals from `DU ^ DV` (`ChFi3d::ConcaveSide`;
the wall's `DU ^ DV` vanishes along its singular line), and the guideline
keeps the edge's parametrization, singular at that end.

**Correction.** The tangent is that of the first non-null derivative
(`BRepLProp_CLProps`), undefined only if every derivative to the third
vanishes; the normal at a singular point is its limit
(`BlendFunc::ComputeNormal`, with the blend functions' own threshold); and a
curve whose first derivative vanishes at an end is re-approximated for the
guideline (`ChFi3d_ApproxByC2`), as upstream already does for a curve that is
not smooth.

**Test.** `BRepFilletAPI_MakeFilletTest.Build_ZeroFirstDerivativeAtVertex_ValidFillet`:
all top edges of a prism whose outline holds such a Bezier at a corner; it
throws with 8.0.2 and fails without the guideline re-approximation.

**Limit.** The re-approximated guideline is within `ChFi3d_ApproxByC2`'s 1e-3
of the edge, and near a sharp corner next to it the fillet deviates from the
rolling-ball surface by up to 1.5e-3 mm (0.5 mm radius). This is upstream's
behaviour for any guideline it re-approximates: the regular curve forced
through the same path deviates as much at the same corner. A singular end at
a convex or tangent junction, rather than at a corner, still fails (walking
failure); and where the wall's curvature radius near the singular end is
smaller than the fillet radius, no rolling-ball fillet exists.
