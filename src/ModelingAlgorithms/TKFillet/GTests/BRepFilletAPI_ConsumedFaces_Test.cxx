// Copyright (c) 2026 IT Tiger
//
// This file is part of TigerOCCT, a modified version of Open CASCADE Technology software library.
//
// This library is free software; you can redistribute it and/or modify it under
// the terms of the GNU Lesser General Public License version 2.1 as published
// by the Free Software Foundation, with special exception defined in the file
// OCCT_LGPL_EXCEPTION.txt. Consult the file LICENSE_LGPL_21.txt included in OCCT
// distribution for complete text of the license and disclaimer of any warranty.
//
// Alternatively, this file may be used under the terms of Open CASCADE
// commercial license or contractual agreement.

// Added by TigerOCCT on 2026-12-24: blends that leave nothing of a face between them.

#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_IndexedMap.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <gp_Trsf.hxx>

#include <gp_Pln.hxx>
#include <gtest/gtest.h>

#include <functional>

namespace
{
using ShapeIndex = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

ShapeIndex shapesOf(const TopoDS_Shape& theShape, const TopAbs_ShapeEnum theType)
{
  ShapeIndex aMap;
  TopExp::MapShapes(theShape, theType, aMap);
  return aMap;
}

gp_Pnt middleOf(const TopoDS_Edge& theEdge)
{
  double     aFirst = 0., aLast = 0.;
  const auto aCurve = BRep_Tool::Curve(theEdge, aFirst, aLast);
  return aCurve->Value(0.5 * (aFirst + aLast));
}

template <class Builder>
void addEdges(Builder&                                  theBuilder,
              const TopoDS_Shape&                       theShape,
              const double                              theSize,
              const std::function<bool(const gp_Pnt&)>& thePick)
{
  const ShapeIndex anEdges = shapesOf(theShape, TopAbs_EDGE);
  for (int i = 1; i <= anEdges.Extent(); ++i)
  {
    const TopoDS_Edge& anEdge = TopoDS::Edge(anEdges(i));
    if (!BRep_Tool::Degenerated(anEdge) && thePick(middleOf(anEdge)))
    {
      theBuilder.Add(theSize, anEdge);
    }
  }
}

void expectSolid(const TopoDS_Shape& theShape, const double theVolume, const int theNbFaces)
{
  EXPECT_EQ(shapesOf(theShape, TopAbs_SOLID).Extent(), 1);
  EXPECT_EQ(shapesOf(theShape, TopAbs_FACE).Extent(), theNbFaces);
  EXPECT_TRUE(BRepCheck_Analyzer(theShape, true, false, true).IsValid());
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(theShape, aProps, 1.e-9);
  EXPECT_NEAR(aProps.Mass(), theVolume, 1.e-7 * theVolume);
}

const auto THE_ALL = [](const gp_Pnt&) { return true; };

std::function<bool(const gp_Pnt&)> atHeight(const double theHeight)
{
  return [theHeight](const gp_Pnt& theP) { return std::abs(theP.Z() - theHeight) < 1.e-9; };
}

std::function<bool(const gp_Pnt&)> atHeights(const double theHeight1, const double theHeight2)
{
  return [=](const gp_Pnt& theP) {
    return std::abs(theP.Z() - theHeight1) < 1.e-9 || std::abs(theP.Z() - theHeight2) < 1.e-9;
  };
}
} // namespace

TEST(BRepFilletAPI_ConsumedFacesTest, BothRimsOfADisc_WallConsumed_OneSolid)
{
  const TopoDS_Shape       aDisc = BRepPrimAPI_MakeCylinder(10., 6.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aDisc);
  addEdges(aFillet, aDisc, 3., atHeights(0., 6.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  // Each half: the integral over its 3 mm of pi (7 + sqrt(9 - z^2))^2.
  expectSolid(aFillet.Shape(), 2. * M_PI * (49. * 3. + 14. * M_PI * 9. / 4. + 18.), 4);
  EXPECT_EQ(shapesOf(aFillet.Shape(), TopAbs_EDGE).Extent(), 5);
}

TEST(BRepFilletAPI_ConsumedFacesTest, BothRimsOfADisc_BeyondTheWall_NoValidSolid)
{
  const TopoDS_Shape       aDisc = BRepPrimAPI_MakeCylinder(10., 6.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aDisc);
  addEdges(aFillet, aDisc, 3.1, atHeights(0., 6.));
  aFillet.Build();
  EXPECT_FALSE(aFillet.IsDone() && BRepCheck_Analyzer(aFillet.Shape()).IsValid()
               && shapesOf(aFillet.Shape(), TopAbs_SOLID).Extent() == 1);
}

TEST(BRepFilletAPI_ConsumedFacesTest, CylinderAsHighAsWide_FullRadius_Sphere)
{
  const TopoDS_Shape       aCylinder = BRepPrimAPI_MakeCylinder(10., 20.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aCylinder);
  addEdges(aFillet, aCylinder, 10., atHeights(0., 20.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(), 4. / 3. * M_PI * 1000., 2);
}

TEST(BRepFilletAPI_ConsumedFacesTest, Cube_AllEdgesAtHalfItsSide_Sphere)
{
  const TopoDS_Shape       aBox = BRepPrimAPI_MakeBox(10., 10., 10.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., THE_ALL);
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(), 4. / 3. * M_PI * 125., 8);
}

TEST(BRepFilletAPI_ConsumedFacesTest, Bar_AllEdgesAtHalfItsSide_Capsule)
{
  const TopoDS_Shape       aBox = BRepPrimAPI_MakeBox(20., 10., 10.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., THE_ALL);
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(), 250. * M_PI + 4. / 3. * M_PI * 125., 12);
}

TEST(BRepFilletAPI_ConsumedFacesTest, TopOfABox_FilletsMeetOnARidge)
{
  const TopoDS_Shape       aBox = BRepPrimAPI_MakeBox(20., 10., 12.).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., atHeight(12.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  // The integral over the upper 5 mm of (10 + 2s) 2s, s = sqrt(25 - z^2).
  expectSolid(aFillet.Shape(), 1400. + 125. * M_PI + 1000. / 3., 9);
  // The history: the top is gone, the bottom is as it was, a side is what is left of it.
  const ShapeIndex aFaces     = shapesOf(aBox, TopAbs_FACE);
  const ShapeIndex aResult    = shapesOf(aFillet.Shape(), TopAbs_FACE);
  int              aNbDeleted = 0, aNbKept = 0;
  for (int i = 1; i <= aFaces.Extent(); ++i)
  {
    if (aFillet.IsDeleted(aFaces(i)))
    {
      ++aNbDeleted;
      EXPECT_TRUE(aFillet.Modified(aFaces(i)).IsEmpty());
      continue;
    }
    if (aResult.Contains(aFaces(i)))
    {
      ++aNbKept;
      continue;
    }
    const NCollection_List<TopoDS_Shape> aNow = aFillet.Modified(aFaces(i));
    ASSERT_EQ(aNow.Extent(), 1);
    EXPECT_TRUE(aResult.Contains(aNow.First()));
  }
  EXPECT_EQ(aNbDeleted, 1);
  EXPECT_EQ(aNbKept, 1);
  const ShapeIndex anEdges = shapesOf(aBox, TopAbs_EDGE);
  for (int i = 1; i <= anEdges.Extent(); ++i)
  {
    if (std::abs(middleOf(TopoDS::Edge(anEdges(i))).Z() - 12.) < 1.e-9)
    {
      const NCollection_List<TopoDS_Shape> aNew = aFillet.Generated(anEdges(i));
      ASSERT_EQ(aNew.Extent(), 1);
      EXPECT_TRUE(aResult.Contains(aNew.First()));
    }
  }
  // The fillets of the two long edges, both tangent to the top that is gone, are tangent on the
  // ridge.
  const ShapeIndex aNewEdges = shapesOf(aFillet.Shape(), TopAbs_EDGE);
  int              aNbRidges = 0;
  for (int i = 1; i <= aNewEdges.Extent(); ++i)
  {
    const TopoDS_Edge& anEdge = TopoDS::Edge(aNewEdges(i));
    if (std::abs(middleOf(anEdge).Z() - 12.) < 1.e-7)
    {
      ++aNbRidges;
      EXPECT_GE(BRep_Tool::MaxContinuity(anEdge), GeomAbs_G1);
    }
  }
  EXPECT_EQ(aNbRidges, 1);
}

TEST(BRepFilletAPI_ConsumedFacesTest, HollowBoxWithAHole_VoidAndHoleStay)
{
  const TopoDS_Shape aBox  = BRepPrimAPI_MakeBox(gp_Pnt(0., 0., 0.), 30., 20., 10.).Shape();
  const TopoDS_Shape aBall = BRepPrimAPI_MakeSphere(gp_Pnt(8., 10., 5.), 2.).Shape();
  const TopoDS_Shape aDrill =
    BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(20., 10., -1.), gp::DZ()), 2., 12.).Shape();
  const TopoDS_Shape aBody = BRepAlgoAPI_Cut(BRepAlgoAPI_Cut(aBox, aBall).Shape(), aDrill).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBody);
  addEdges(aFillet, aBody, 5., [](const gp_Pnt& theP) {
    return theP.X() < 1.e-9 || theP.X() > 30. - 1.e-9 || theP.Y() < 1.e-9 || theP.Y() > 20. - 1.e-9;
  });
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(),
              2000. + 25. * M_PI * 30. + 4. / 3. * M_PI * 125. - 4. / 3. * M_PI * 8. - 40. * M_PI,
              20);
  EXPECT_EQ(shapesOf(aFillet.Shape(), TopAbs_SHELL).Extent(), 2);
}

TEST(BRepFilletAPI_ConsumedFacesTest, ContactOfTwoCurves_RidgeOfUnequalRadii)
{
  // One long top edge in two pieces: 0 to 8 and 8 to 20.
  BRepBuilderAPI_MakePolygon aPolygon;
  for (const gp_Pnt& aP : {gp_Pnt(0., 0., 0.),
                           gp_Pnt(8., 0., 0.),
                           gp_Pnt(20., 0., 0.),
                           gp_Pnt(20., 10., 0.),
                           gp_Pnt(0., 10., 0.)})
  {
    aPolygon.Add(aP);
  }
  aPolygon.Close();
  const TopoDS_Shape aBox =
    BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(aPolygon.Wire()).Face(), gp_Vec(0., 0., 12.))
      .Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., atHeight(12.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  EXPECT_TRUE(BRepCheck_Analyzer(aFillet.Shape()).IsValid());
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(aFillet.Shape(), aProps, 1.e-9);
  EXPECT_NEAR(aProps.Mass(), 1400. + 125. * M_PI + 1000. / 3., 1.e-4);
}

TEST(BRepFilletAPI_ConsumedFacesTest, BoxTopAboutTheOrigin_RidgeEndsInOneVertex)
{
  // The ridge along the origin of the face's plane: the contacts lie 1e-15 to either side of it,
  // and the vertices joined at its ends are as far apart as their tolerances allow.
  BRepBuilderAPI_MakePolygon aPolygon;
  for (const gp_Pnt& aP :
       {gp_Pnt(-10., -5., 0.), gp_Pnt(10., -5., 0.), gp_Pnt(10., 5., 0.), gp_Pnt(-10., 5., 0.)})
  {
    aPolygon.Add(aP);
  }
  aPolygon.Close();
  const BRepBuilderAPI_MakeFace aFace(gp_Pln(gp::Origin(), gp::DZ()), aPolygon.Wire());
  const TopoDS_Shape       aBox = BRepPrimAPI_MakePrism(aFace.Face(), gp_Vec(0., 0., 12.)).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., atHeight(12.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(), 1400. + 125. * M_PI + 1000. / 3., 9);
}

TEST(BRepFilletAPI_ConsumedFacesTest, BoxesAnywhere_AllEdgesAtHalfTheHeight)
{
  // Away from the origin the contacts of neighbouring blends miss each other by the rounding of the
  // coordinates, on either side: a strip some 1e-14 wide is left, or taken twice.
  for (const double aX : {0., 17.3, 95., 100., -240.7, 1000.3})
  {
    for (const double aY : {0., -5., 33.3})
    {
      for (const double aZ : {0., 11.1})
      {
        for (const double aSize : {7.3, 10., 20.})
        {
          for (const double aLonger : {0., 15.})
          {
            SCOPED_TRACE(testing::Message() << aSize << " + " << aLonger << " at (" << aX << ", "
                                            << aY << ", " << aZ << ")");
            const TopoDS_Shape aBox =
              BRepPrimAPI_MakeBox(gp_Pnt(aX, aY, aZ), aSize + aLonger, aSize, aSize).Shape();
            const double             aR = aSize / 2.;
            BRepFilletAPI_MakeFillet aFillet(aBox);
            addEdges(aFillet, aBox, aR, [](const gp_Pnt&) { return true; });
            aFillet.Build();
            ASSERT_TRUE(aFillet.IsDone());
            expectSolid(aFillet.Shape(),
                        M_PI * aR * aR * aLonger + 4. / 3. * M_PI * aR * aR * aR,
                        aLonger > 0. ? 12 : 8);
          }
        }
      }
    }
  }
}

TEST(BRepFilletAPI_ConsumedFacesTest, BoxBeyondHalfItsHeight_NamesContoursThatExist)
{
  for (const double aRadius : {5.001, 5.1, 6., 9.})
  {
    SCOPED_TRACE(aRadius);
    const TopoDS_Shape       aBox = BRepPrimAPI_MakeBox(10., 10., 10.).Shape();
    BRepFilletAPI_MakeFillet aFillet(aBox);
    addEdges(aFillet, aBox, aRadius, [](const gp_Pnt&) { return true; });
    try
    {
      aFillet.Build();
    }
    catch (const Standard_Failure&)
    {
    }
    EXPECT_FALSE(aFillet.IsDone() && BRepCheck_Analyzer(aFillet.Shape()).IsValid());
    for (int i = 1; i <= aFillet.NbFaultyContours(); ++i)
    {
      const int aContour = aFillet.FaultyContour(i);
      ASSERT_GE(aContour, 1);
      ASSERT_LE(aContour, aFillet.NbContours());
      EXPECT_GE(aFillet.NbEdges(aContour), 1);
    }
  }
}

TEST(BRepFilletAPI_ConsumedFacesTest, PegSidesAndTop_AtHalfTheWidth)
{
  // The sides' fillets end on the bottom side by side: their arcs on it meet end to end.
  for (const gp_Pnt& aCorner :
       {gp_Pnt(0., 0., 0.), gp_Pnt(100., -5., 11.1), gp_Pnt(-240.7, 33.3, 0.)})
  {
    for (const double aLength : {10., 20.})
    {
      for (const double aHeight : {8., 30.})
      {
        for (const double aRadius : {5., 5.001})
        {
          SCOPED_TRACE(testing::Message() << aLength << " x 10 x " << aHeight << " at "
                                          << aCorner.X() << ", radius " << aRadius);
          const TopoDS_Shape aPeg = BRepPrimAPI_MakeBox(aCorner, aLength, 10., aHeight).Shape();
          BRepFilletAPI_MakeFillet aFillet(aPeg);
          addEdges(aFillet, aPeg, aRadius, [&](const gp_Pnt& theMiddle) {
            return theMiddle.Z() > aCorner.Z() + Precision::Confusion();
          });
          aFillet.Build();
          ASSERT_EQ(aRadius == 5., aFillet.IsDone());
          if (aFillet.IsDone())
          {
            // An oblong of the straight sides' height under half a capsule.
            const double aStraight = aLength - 10.;
            expectSolid(aFillet.Shape(),
                        (aStraight * 10. + M_PI * 25.) * (aHeight - 5.)
                          + M_PI * 25. / 2. * aStraight + 2. / 3. * M_PI * 125.,
                        aStraight > 0. ? 13 : 9);
          }
        }
      }
    }
  }
}

TEST(BRepFilletAPI_ConsumedFacesTest, RingTopMeetsWhereverItsRimsStart)
{
  for (const double aTurn : {0., 1., M_PI / 2.})
  {
    const TopoDS_Shape aBody = BRepPrimAPI_MakeCylinder(10., 8.).Shape();
    const gp_Ax2       anAxes(gp_Pnt(0., 0., -1.),
                              gp::DZ(),
                              gp_Dir(std::cos(aTurn), std::sin(aTurn), 0.));
    const TopoDS_Shape aRing =
      BRepAlgoAPI_Cut(aBody, BRepPrimAPI_MakeCylinder(anAxes, 4., 10.).Shape()).Shape();
    BRepFilletAPI_MakeFillet aFillet(aRing);
    addEdges(aFillet, aRing, 3., [](const gp_Pnt& theP) {
      return std::abs(theP.Z() - 8.) < 1.e-9;
    });
    aFillet.Build();
    ASSERT_TRUE(aFillet.IsDone()) << aTurn;
    // Pappus: the section's half disc on a 6 by 5 rectangle, both centred at radius 7.
    expectSolid(aFillet.Shape(), 2. * M_PI * 7. * (30. + 4.5 * M_PI), 5);
  }
}

TEST(BRepFilletAPI_ConsumedFacesTest, ShortEdgeFarFromTheBlends_Kept)
{
  // A ledge 0.5 wide whose ends have a tolerance beyond their length: given so, not a remainder.
  BRepBuilderAPI_MakePolygon aPolygon;
  for (const gp_Pnt& aP : {gp_Pnt(0., 0., 0.),
                           gp_Pnt(0., 10.5, 0.),
                           gp_Pnt(0., 10.5, 6.),
                           gp_Pnt(0., 10., 6.),
                           gp_Pnt(0., 10., 12.),
                           gp_Pnt(0., 0., 12.)})
  {
    aPolygon.Add(aP);
  }
  aPolygon.Close();
  const TopoDS_Shape aBody =
    BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(aPolygon.Wire()).Face(), gp_Vec(20., 0., 0.))
      .Shape();
  BRep_Builder     aBuilder;
  const ShapeIndex anEdges = shapesOf(aBody, TopAbs_EDGE);
  for (int i = 1; i <= anEdges.Extent(); ++i)
  {
    const TopoDS_Edge& anEdge = TopoDS::Edge(anEdges(i));
    if (std::abs(middleOf(anEdge).Y() - 10.25) < 1.e-9
        && std::abs(middleOf(anEdge).Z() - 6.) < 1.e-9)
    {
      aBuilder.UpdateEdge(anEdge, 1.);
      const ShapeIndex aVertices = shapesOf(anEdge, TopAbs_VERTEX);
      aBuilder.UpdateVertex(TopoDS::Vertex(aVertices(1)), 1.);
      aBuilder.UpdateVertex(TopoDS::Vertex(aVertices(2)), 1.);
    }
  }
  ASSERT_TRUE(BRepCheck_Analyzer(aBody).IsValid());
  BRepFilletAPI_MakeFillet aFillet(aBody);
  addEdges(aFillet, aBody, 5., atHeight(12.));
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(aFillet.Shape(), aProps, 1.e-9);
  EXPECT_NEAR(aProps.Mass(), 60. + 1400. + 125. * M_PI + 1000. / 3., 1.e-3);
}

TEST(BRepFilletAPI_ConsumedFacesTest, TwoSolidsInOneCompound_RightOrRefused)
{
  BRep_Builder    aBuilder;
  TopoDS_Compound aBoth;
  aBuilder.MakeCompound(aBoth);
  aBuilder.Add(aBoth, BRepPrimAPI_MakeBox(gp_Pnt(0., 0., 0.), 10., 10., 10.).Shape());
  aBuilder.Add(aBoth, BRepPrimAPI_MakeBox(gp_Pnt(50., 0., 0.), 10., 10., 10.).Shape());
  BRepFilletAPI_MakeFillet aFillet(aBoth);
  addEdges(aFillet, aBoth, 5., THE_ALL);
  // The reconstruction cannot place one of them against the other's shell that touches itself:
  // refused, not thrown.
  ASSERT_NO_THROW(aFillet.Build());
  if (!aFillet.IsDone())
  {
    return;
  }
  EXPECT_EQ(shapesOf(aFillet.Shape(), TopAbs_SOLID).Extent(), 2);
  EXPECT_TRUE(BRepCheck_Analyzer(aFillet.Shape()).IsValid());
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(aFillet.Shape(), aProps, 1.e-9);
  EXPECT_NEAR(aProps.Mass(), 8. / 3. * M_PI * 125., 1.e-4);
}

TEST(BRepFilletAPI_ConsumedFacesTest, Chamfers_MeetInAnApexOrOnARidge)
{
  const TopoDS_Shape        aSquare = BRepPrimAPI_MakeBox(10., 10., 20.).Shape();
  BRepFilletAPI_MakeChamfer anApex(aSquare);
  addEdges(anApex, aSquare, 5., atHeight(20.));
  anApex.Build();
  ASSERT_TRUE(anApex.IsDone());
  expectSolid(anApex.Shape(), 1500. + 500. / 3., 9);

  const TopoDS_Shape        aBox = BRepPrimAPI_MakeBox(20., 10., 12.).Shape();
  BRepFilletAPI_MakeChamfer aRidge(aBox);
  addEdges(aRidge, aBox, 5., atHeight(12.));
  aRidge.Build();
  ASSERT_TRUE(aRidge.IsDone());
  expectSolid(aRidge.Shape(), 1400. + 250. + 500. / 3., 9);

  const TopoDS_Shape        aDisc = BRepPrimAPI_MakeCylinder(10., 6.).Shape();
  BRepFilletAPI_MakeChamfer aRims(aDisc);
  addEdges(aRims, aDisc, 3., atHeights(0., 6.));
  aRims.Build();
  ASSERT_TRUE(aRims.IsDone());
  expectSolid(aRims.Shape(), 2. * M_PI * (100. + 49. + 70.), 4);
}

TEST(BRepFilletAPI_ConsumedFacesTest, TurnedAndMoved_SameResult)
{
  gp_Trsf aTurn, aMove;
  aTurn.SetRotation(gp_Ax1(gp_Pnt(3., -7., 11.), gp_Dir(1., 2., -3.)), 0.7);
  aMove.SetTranslation(gp_Vec(123.4, -56.7, 89.1));
  const TopoDS_Shape aBox =
    BRepBuilderAPI_Transform(BRepPrimAPI_MakeBox(30., 20., 10.).Shape(), aMove * aTurn).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  addEdges(aFillet, aBox, 5., THE_ALL);
  aFillet.Build();
  ASSERT_TRUE(aFillet.IsDone());
  expectSolid(aFillet.Shape(), 2000. + 25. * M_PI * 30. + 4. / 3. * M_PI * 125., 18);
}
