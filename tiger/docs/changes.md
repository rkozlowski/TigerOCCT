# Changes to OCCT 8.0.2

TigerOCCT's corrections to the OCCT source, each against the 8.0.2 baseline
([baseline.md](baseline.md)): the defect, its cause, the correction, the
regression tests that fail without it and pass with it, and the evidence that
it improves results without making others worse. Every correction is one
commit that changes OCCT source and adds its tests; the updates of upstream's
Draw references a correction requires, and the dated modification notices,
are commits of their own, so `git log V8_0_2.. -- src tests` lists them all and
each kind stays separately identifiable; this document explains them. They are written to upstream's conventions and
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

## Same parameter

### The reached tolerance accounts for the 2d curve

**Defect.** Tiger3dForge's `examples/precision-bit-driver/precision-bit-driver.t3f`
builds with 8.0.1 and fails with 8.0.2: the fillet of the flute edges
(1.5 mm) is invalid under the exact validity check, because one edge's 2d
curve departs from its 3d curve by 1.9e-4 mm under a tolerance of 4.4e-5
(*Known defects* in [baseline.md](baseline.md)).

**Cause.** Upstream's `d345580578` (*Fix periodic fillet spine closure
continuity*, #1501, in 8.0.2) smooths the closure of a periodic spine; a stripe
starting there now has a 2d curve whose start lies 4.4e-5 from the 3d curve's.
`BRepLib::SameParameter` rebuilds such a 2d curve with `Approx_SameParameter`
and lowers the edge's tolerance to the `TolReached` the latter reports. That
figure was sampled uniformly (`ComputeTolReached`), while the rebuilt curve
composes a change of variable that is steep near such a start, and departs
from the 3d curve most between the samples: the reported tolerance understated
the deviation by a factor of 4. The defect is older than 8.0.2 - #1501 only
made a common fillet reach it.

**Correction.** Wherever `Approx_SameParameter` reports the tolerance of a 2d
curve it returns or confirms, the deviation is also sampled inside each knot
span of a B-spline 2d curve (at least three samples a span, at most 1000 in
all), and its largest local maxima - those within a factor 1.5 of the largest
sample, at most 20 - are located between the samples by golden-section search;
the reported tolerance is the larger of the sampled maximum and 1.05 times the
located one (`ComputeTolReachedOnSpans`, `Approx_SameParameter.cxx`). Where the
deviation cannot be evaluated, the reported tolerance is infinite, so the
curve is not accepted on it. The approximation itself is unchanged: this
corrects what the algorithm **measures and reports**, not the 2d curve it
builds, and a larger reported tolerance is never evidence that a curve is
correct - only that the edge no longer claims a tolerance its geometry does
not meet.

**What the reported tolerance is.** A better estimate of the deviation, **not
a proven bound**. The located maxima assume one maximum per bracket, the
samples follow the 2d curve's knots but not the 3d curve's or the surface's,
smaller maxima are not located, and the 1.05 margin is a heuristic. Measured
over the full Draw grid (every call reached, 225 235 in all, each compared with
a dense reference of 4000 uniform samples refined at its 50 largest maxima,
itself an estimate from below), on the 6569 calls whose deviation exceeds
1e-7:

| | Reported below the reference | Below 0.5 of it | Below 0.1 of it | Smallest ratio | Below 1e-4 while the deviation is not |
| --- | --- | --- | --- | --- | --- |
| 8.0.2 (uniform samples) | 1367 (20.8 %) | 579 | 268 | 6e-8 | 128 |
| Corrected | 186 (2.8 %) | 30 | 0 | 0.15 | 0 |

The worst corrected case is a 2d curve confirmed without approximation whose
deviation (3.3e-5) is 6.5 times the reported 5.0e-6. A residual of the same
kind remains where `BRepLib::SameParameter` keeps a given 2d curve under 23
samples (*Residual* below). In 7 calls the reported tolerance (2.1, the
tolerance carried over from an earlier attempt that the kept curve did not
improve on) exceeds the deviation (at most 2e-3) a thousandfold - the same
control flow as 8.0.2's, conservative, and not changed.

The correction also changes decisions: `Approx_SameParameter` keeps a curve if
its reported tolerance is within reach, and between two candidate curves keeps
the one with the smaller reported tolerance, so every exit, the fallbacks
after a failed tangent or interpolation included, takes the same estimate.

**Tests.** `Approx_SameParameterTest.TolReached_InconsistentStart_CoversReturnedCurveDeviation`
and `BRepLib_SameParameterTest.SameParameter_InconsistentStart_EdgeWithinTolerance`,
on the contact curve of the Tiger3dForge fillet, a rational degree 11 curve on a
cylinder: both fail with 8.0.2.

**Effect on upstream's tests.** Thirteen Draw cases change. In each, the 2d
curves were measured against their edge's tolerance, densely (20001 samples
per curve) and geometrically (each point of either curve projected on the
other, which no reparametrization can improve on):

| Case | 8.0.2 | Corrected | Disposition |
| --- | --- | --- | --- |
| `blend simple U1`, `blend buildevol K2` | 4 curves 3.1e-6 from their 3d curves under a tolerance of 1.0e-7: faulty (`TODO OCC22817`) | tolerance covers the deviation: valid | the TODO removed: the result, 3 µm from its curves, is sound |
| `mkface after_extsurf_and_offset` B3, B4, B5, B7, B9, C1, C2, C4 | tolerance 1.5e-7-4.2e-7, 2 of 4 curves over it, by up to 2.8 | 3.0e-7-9.8e-7, none over, at most 0.95 | the references were the understated tolerances: updated to the corrected ones, sub-micron |
| `bugs modalg_5 bug24203` (`sameparameter`, at most 0.2) | 0.136, 1 of 2 curves over it (0.242, ratio 1.77) | 0.254, none over | a **known defect**, marked (`TODO OCC24203`): the curve lies within 0.009 mm of the 3d curve, but is not reparametrized |
| `bugs modalg_6 bug27015` (sewing, 0.0297) | 0.0297, 56 of 336 curves over it, by up to 3539 (105 mm) | 143, 28 of 336 over, by at most 1.43 | a **known defect**, marked again (upstream's `TODO OCC27531`): the 2d curves lie up to 32 mm from their 3d curves |
| `blend simple X4` | valid; exact check: invalid curve on surface | tolerance covers the deviation; a wire crossing | a **known defect**, marked (upstream's `TODO OCC26740`) |

With 8.0.2 every one of these shapes is invalid under the exact check; the
references recorded the understated tolerances. `bug27015`'s own comment says
the 2d and 3d curves are about 130 mm apart, the tolerance upstream recorded
before `0027531` lowered it to 0.0297. In `X4`, the fillet's boundary passes
1.4e-6 mm from another edge of the same face 52 mm from any vertex; the 2d
curves kept now, within their tolerance of 1.4e-4, cross there, which
`BRepCheck_Wire` reports as a self-intersection, while 8.0.2's do not cross
but leave the surface by more than their tolerance. The volume and maximal
tolerance of the result are the same. A defective result stays a failing
expectation marked as a known defect (`BAD`), never a passing one.

**Residual.** In `bug27015` 28 curves still exceed their tolerance by up to
1.43 (8e-6 against 5.6e-6), and in `mkface after_extsurf_and_offset A5` two by
1.45 with 8.0.2 and the correction alike: `BRepLib::SameParameter` keeps a
given 2d curve under the error it samples at 23 points
(`ComputeTol`), which can understate it. Locating that error exactly
corrected both measured cases only partly, cost an extremum search per kept
curve, and changed no other result, so it was not kept.

**Cost.** One evaluation more per sample, at most 1000 samples and 20
golden-section searches of 40 evaluations per curve. On the 38 other
Tiger3dForge example models that fillet or chamfer, run once each with and
without it on the fillet corrections, total CPU time is 161.7 s against
165.9 s, and no model is more than 3.4 % slower, within run-to-run noise.
`precision-bit-driver` builds again in 78 s of CPU time; 8.0.1 took 77 s.

## Fillets

Five corrections in TKFillet. The first four together, with the rest of the library as 8.0.2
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

### Blends that leave nothing of a face make a solid

**Defect.** A fillet or chamfer of the largest size a face has room for is
refused or wrong, although the solid it bounds is an ordinary one. Both rims of
a disc 6 mm high rounded by 3 mm, all edges of a cube rounded by half its side
(a ball), all edges of a bar or a brick, a box's top rim at half its width:
`StdFail_NotDone`, *fillets have too big radiuses*. The top of a square block
chamfered to an apex: done, but two invalid solids.

**Cause.** The two contacts of the blends on such a face are one curve. (1)
`ChFi3d_StripeEdgeInter` takes curves that coincide for curves that cross. (2)
The reconstruction (`TopOpeBRepBuild`) tells what is left of a face from the
side of its contacts, and between two coincident contacts, or contacts that are
points, there is no side: it keeps the consumed face whole or as pieces of no
area, does not join the blends to each other, and classifies an untouched void
against a shell that touches itself.

**Correction.** (1) `ChFi3d_StripeEdgeInter` no longer refuses two contacts of
which the shorter lies all along on the other, wherever either starts, or which
only follow one another end to end; it notes the face. Contacts that cross are
refused as before. (2) `ChFi3d_Builder::CloseConsumedFaces`
(`ChFi3d_Builder_Consumed.cxx`) runs after the reconstruction. A face is
consumed when every edge of it is blended or cut away whole and every contact
on it lies all along on others, or is a point. Its remains leave the result
with the blends of no width; edges of no length the reconstruction made beside
it go too, never an edge of the given body. The vertices such an edge
joined become one whose tolerance reaches them all. The faces that stay are the
result's and the blends' own: where nothing of any face is left the
reconstruction may find no solid, and the given one stood unblended in the
result. The blends are joined along the
contacts they share, at the tolerance those open edges already have; untouched
shells are put back, and shells are nested into solids and voids. The outcome
replaces the reconstruction's only if nothing is open, no edge has more than
two faces and every solid is valid; where contacts met and something of their
face is left, or faces that are gone cannot be closed over, the blend is refused. No
radius, position or surface changes: every blend is the one the builder
computed. (3) `Generated`, `Modified`, `IsDeleted` and `NewFaces` of
`BRepFilletAPI_MakeFillet` and `BRepFilletAPI_MakeChamfer` follow the closing:
a consumed face is deleted, a neighbour is modified into its joined
counterpart, an edge generates the blend in the result. (4) The contacts miss each other by the
rounding of the coordinates, so a consumed face may come to the reconstruction as
a strip some 1e-14 wide, whose loops have their sample points in one:
`TopOpeBRepBuild_WireEdgeClassifier::CompareElement` made a direction of the two and
threw. Nothing lies between them to be crossed, so any direction serves. (5) Two fillets as
wide as the face between them that end on one further face, a peg's sides on its
bottom, have arcs there that meet end to end. `ChFi3d_Builder::PerformOneCorner`
took any contact of the two for an overlap; one in points that end both arcs, within
the tolerance it compares them at, is none. (6) Two contacts that cut an edge in one
point may come in either order by the same rounding, and in the wrong one, or none,
the reconstruction keeps the two sides cut away instead of nothing:
`OrderMeetingCuts` puts the one that opens the remainder first.

**Test.** `BRepFilletAPI_ConsumedFacesTest`: disc, cylinder to sphere, cube to
sphere, bar to capsule, brick, box top, their chamfers to a rim, a ridge and an
apex, a hollow drilled box, a box turned and moved, a ring whose rims start
elsewhere, a top edge in two pieces - each one valid solid with its closed-form
volume - the history and the tangency on a ridge, and a short edge of large
tolerance far from the blends, which stays; and cubes and bars of three sizes at 36
places, more than half of which failed for the rounding of their coordinates; pegs
with their sides and top rounded at half their width; and the contours a refusal names. Without the correction none of the
limiting cases is built. `OpenCascadeGTest` passes, and the Draw groups of the
`smoke` tier have no new failure against the baseline.

**Limit.** A face consumed only along a part of its length - two fillets of a
slot's floor that meet where the slot narrows - is still refused. So are
limiting blends that end on another face instead of meeting further blends at
their corners - only the two long top edges of a box at half its width, three
of the four, two fillets that end in one point of a chamfer - which fail
earlier, at the corner; contacts in pieces staggered against each other on both
sides; a void in a solid whose wall is consumed all round; and two solids of one
compound rounded to their limit in one operation. Beyond the limit a disc's
rims still report done with an invalid result, as in 8.0.2: a caller checks
the solid. A sphere made this way
has the seams of the blends it is made of.
