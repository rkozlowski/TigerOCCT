// Copyright (c) 2026 TigerOCCT contributors
//
// This file is part of Open CASCADE Technology software library.
//
// This library is free software; you can redistribute it and/or modify it under
// the terms of the GNU Lesser General Public License version 2.1 as published
// by the Free Software Foundation, with special exception defined in the file
// OCCT_LGPL_EXCEPTION.txt. Consult the file LICENSE_LGPL_21.txt included in OCCT
// distribution for complete text of the license and disclaimer of any warranty.

#include <gtest/gtest.h>

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepTools.hxx>
#include <GProp_GProps.hxx>
#include <GeomAPI_ProjectPointOnCurve.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BezierCurve.hxx>
#include <NCollection_Array1.hxx>
#include <NCollection_List.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Pnt.hxx>
#include <gp_Pnt2d.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>

namespace
{
// A prism 0.8 high whose outline holds one cubic arriving at a re-entrant corner, where the
// outline turns 45 deg away from the material, followed by a straight edge. The cubic is
// 0.3 * (t^2, -(t^3 + e t)), t = 1 + sqrt(e / 3) - u, u in [0, 1]: an inflection at the corner
// (u = 1) and, past it on the curve's continuation (u > 1), a hairpin turning towards the
// material more tightly than the fillet radius. Only the cubic's top edge is filleted, and the
// stripe's prolongation past the corner runs along the wall's continuation under the top face.
constexpr double THE_HEIGHT = 0.8;
constexpr double THE_SCALE  = 0.3;

gp_Pnt cubicPoint(const double theU, const double theE)
{
  const double aT = 1.0 + std::sqrt(theE / 3.0) - theU;
  return gp_Pnt(THE_SCALE * aT * aT, -THE_SCALE * (aT * aT * aT + theE * aT), 0.0);
}

gp_Vec cubicDerivative(const double theU, const double theE)
{
  const double aT = 1.0 + std::sqrt(theE / 3.0) - theU;
  return gp_Vec(-THE_SCALE * 2.0 * aT, THE_SCALE * (3.0 * aT * aT + theE), 0.0);
}

// The cubic over [0, 1] as one Bezier span (its continuation past u = 1 is the polynomial's),
// or as the first span of a B-spline whose second span, over [1, 2], is that same continuation.
occ::handle<Geom_Curve> makeCubic(const double theE, const bool theTwoSpans)
{
  const gp_Pnt anA = cubicPoint(0.0, theE);
  const gp_Pnt aC  = cubicPoint(1.0, theE);
  const gp_Vec aTA = cubicDerivative(0.0, theE);
  const gp_Vec aTC = cubicDerivative(1.0, theE);
  const gp_Pnt aP2 = anA.Translated(aTA / 3.0);
  const gp_Pnt aP3 = aC.Translated(-aTC / 3.0);
  if (!theTwoSpans)
  {
    NCollection_Array1<gp_Pnt> aPoles(1, 4);
    aPoles(1) = anA;
    aPoles(2) = aP2;
    aPoles(3) = aP3;
    aPoles(4) = aC;
    return new Geom_BezierCurve(aPoles);
  }
  const gp_Pnt               anE = cubicPoint(2.0, theE);
  const gp_Vec               aTE = cubicDerivative(2.0, theE);
  NCollection_Array1<gp_Pnt> aPoles(1, 7);
  aPoles(1) = anA;
  aPoles(2) = aP2;
  aPoles(3) = aP3;
  aPoles(4) = aC;
  aPoles(5) = aC.Translated(aTC / 3.0);
  aPoles(6) = anE.Translated(-aTE / 3.0);
  aPoles(7) = anE;
  NCollection_Array1<double> aKnots(1, 3);
  aKnots(1) = 0.0;
  aKnots(2) = 1.0;
  aKnots(3) = 2.0;
  NCollection_Array1<int> aMults(1, 3);
  aMults(1) = 4;
  aMults(2) = 3;
  aMults(3) = 4;
  return new Geom_BSplineCurve(aPoles, aKnots, aMults, 3);
}

// The prism, and the top edge of the cubic.
TopoDS_Shape makePrism(const occ::handle<Geom_Curve>& theCubic,
                       const double                   theE,
                       TopoDS_Edge&                   theTopEdge)
{
  const gp_Pnt anA  = cubicPoint(0.0, theE);
  const gp_Pnt aC   = cubicPoint(1.0, theE);
  gp_Vec       aDir = cubicDerivative(1.0, theE);
  aDir.Normalize();
  const double aK = std::sqrt(0.5);
  const gp_Vec aLeft(aK * (aDir.X() - aDir.Y()), aK * (aDir.X() + aDir.Y()), 0.0);
  const gp_Pnt aD = aC.Translated(aLeft * 0.35);
  const gp_Pnt aRing[] =
    {aC, aD, gp_Pnt(aD.X(), 1.2, 0.0), gp_Pnt(1.5, 1.2, 0.0), gp_Pnt(1.5, anA.Y(), 0.0), anA};

  BRepBuilderAPI_MakeWire aWire;
  aWire.Add(BRepBuilderAPI_MakeEdge(theCubic, 0.0, 1.0).Edge());
  for (int anIndex = 0; anIndex + 1 < 6; ++anIndex)
  {
    aWire.Add(BRepBuilderAPI_MakeEdge(aRing[anIndex], aRing[anIndex + 1]).Edge());
  }
  TopoDS_Shape aPrism = BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(aWire.Wire(), true).Face(),
                                              gp_Vec(0.0, 0.0, THE_HEIGHT))
                          .Shape();
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(aPrism, aProps);
  if (aProps.Mass() < 0.0)
  {
    aPrism.Reverse();
  }
  for (TopExp_Explorer anExp(aPrism, TopAbs_EDGE); anExp.More(); anExp.Next())
  {
    const TopoDS_Edge anEdge = TopoDS::Edge(anExp.Current());
    BRepAdaptor_Curve aCurve(anEdge);
    if (aCurve.GetType() != GeomAbs_Line
        && std::abs(aCurve.Value(aCurve.FirstParameter()).Z() - THE_HEIGHT) < 1.e-9
        && std::abs(aCurve.Value(aCurve.LastParameter()).Z() - THE_HEIGHT) < 1.e-9)
    {
      theTopEdge = anEdge;
    }
  }
  return aPrism;
}

// Largest deviation of the fillet faces generated on theEdge from the rolling-ball definition:
// for a vertical wall under a horizontal top face, a point at horizontal distance d from the
// wall's curve and at height z satisfies (r - d)^2 + (r - (top - z))^2 = r^2. Points whose
// nearest point on the curve is an end of the edge lie on the stripe's end and are not judged.
double rollingBallDeviation(BRepFilletAPI_MakeFillet&      theFillet,
                            const TopoDS_Edge&             theEdge,
                            const occ::handle<Geom_Curve>& theCubic,
                            const double                   theRadius,
                            int&                           theNbSamples)
{
  double aWorst = 0.0;
  theNbSamples  = 0;
  for (NCollection_List<TopoDS_Shape>::Iterator anIt(theFillet.Generated(theEdge)); anIt.More();
       anIt.Next())
  {
    if (anIt.Value().ShapeType() != TopAbs_FACE)
    {
      continue;
    }
    const TopoDS_Face aFace = TopoDS::Face(anIt.Value());
    double            aU0, aU1, aV0, aV1;
    BRepTools::UVBounds(aFace, aU0, aU1, aV0, aV1);
    BRepAdaptor_Surface aSurface(aFace);
    for (int anI = 0; anI <= 40; ++anI)
    {
      for (int aJ = 0; aJ <= 8; ++aJ)
      {
        const gp_Pnt2d anUV(aU0 + (aU1 - aU0) * anI / 40.0, aV0 + (aV1 - aV0) * aJ / 8.0);
        if (BRepClass_FaceClassifier(aFace, anUV, 1.e-7).State() != TopAbs_IN)
        {
          continue;
        }
        const gp_Pnt                aPnt = aSurface.Value(anUV.X(), anUV.Y());
        GeomAPI_ProjectPointOnCurve aProj(gp_Pnt(aPnt.X(), aPnt.Y(), 0.0), theCubic, 0.0, 1.0);
        if (aProj.NbPoints() == 0)
        {
          continue;
        }
        const double aParam = aProj.LowerDistanceParameter();
        if (aParam < 1.e-9 || aParam > 1.0 - 1.e-9)
        {
          continue;
        }
        const double aWall = aProj.LowerDistance();
        const double aTop  = THE_HEIGHT - aPnt.Z();
        aWorst =
          std::max(aWorst, std::abs(std::hypot(theRadius - aWall, theRadius - aTop) - theRadius));
        ++theNbSamples;
      }
    }
  }
  return aWorst;
}

// Fillets the cubic's top edge and checks the result: done, valid, and within the 3d tolerance
// the fillet was built with of the rolling-ball surface.
void checkFillet(const double theE, const bool theTwoSpans, const double theRadius)
{
  const occ::handle<Geom_Curve> aCubic = makeCubic(theE, theTwoSpans);
  TopoDS_Edge                   aTopEdge;
  const TopoDS_Shape            aPrism = makePrism(aCubic, theE, aTopEdge);
  ASSERT_FALSE(aTopEdge.IsNull());
  ASSERT_TRUE(BRepCheck_Analyzer(aPrism).IsValid());

  BRepFilletAPI_MakeFillet aFillet(aPrism);
  aFillet.Add(theRadius, aTopEdge);
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  EXPECT_TRUE(BRepCheck_Analyzer(aFillet.Shape()).IsValid());

  GProp_GProps aBefore, anAfter;
  BRepGProp::VolumeProperties(aPrism, aBefore);
  BRepGProp::VolumeProperties(aFillet.Shape(), anAfter);
  EXPECT_LT(anAfter.Mass(), aBefore.Mass());

  int          aNbSamples = 0;
  const double aDeviation = rollingBallDeviation(aFillet, aTopEdge, aCubic, theRadius, aNbSamples);
  EXPECT_GT(aNbSamples, 100);
  // BRepFilletAPI_MakeFillet's default 3d approximation tolerance.
  EXPECT_LT(aDeviation, 1.e-4);
}
} // namespace

// The walk along the stripe's prolongation past the corner finds a reframing on the restriction
// behind its last accepted section, on another branch of the blend where the continuation turns
// back; accepting it made the prolongation fold over itself and the stripe fail.
TEST(BRepFilletAPI_MakeFilletTest, Build_ReframingBehindLastSection_RollingBallFillet)
{
  checkFillet(0.2, true, 0.05);
}

// The walk along the stripe's prolongation past the corner stalls before its target without
// reaching a restriction, where the wall's continuation folds; keeping the stalled sections
// made the stripe fail.
TEST(BRepFilletAPI_MakeFilletTest, Build_StalledProlongation_RollingBallFillet)
{
  checkFillet(0.33, false, 0.1);
}
