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
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BezierCurve.hxx>
#include <NCollection_Array1.hxx>
#include <NCollection_IndexedMap.hxx>
#include <Standard_Failure.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>

#include <cmath>

namespace
{
// A prism 3 high on the outline (0, 0), (6, -3), (10, 0), (20, 0), (20, 12), (0, 12), whose
// edge from (6, -3) to (10, 0) is a cubic Bezier with its last two poles at (10, 0): its first
// derivative vanishes there, while its tangent - that of its second derivative - is defined and
// meets the following line at 45 deg. The curve and the wall it sweeps are valid; the wall's
// DU ^ DV vanishes along the vertical line through that end.
TopoDS_Shape makePrism(TopoDS_Face& theBase)
{
  NCollection_Array1<gp_Pnt> aPoles(1, 4);
  aPoles(1) = gp_Pnt(6.0, -3.0, 0.0);
  aPoles(2) = gp_Pnt(7.0, -3.0, 0.0);
  aPoles(3) = gp_Pnt(10.0, 0.0, 0.0);
  aPoles(4) = gp_Pnt(10.0, 0.0, 0.0);

  BRepBuilderAPI_MakeWire aWire;
  aWire.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(0.0, 0.0, 0.0), gp_Pnt(6.0, -3.0, 0.0)).Edge());
  aWire.Add(BRepBuilderAPI_MakeEdge(new Geom_BezierCurve(aPoles)).Edge());
  aWire.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(10.0, 0.0, 0.0), gp_Pnt(20.0, 0.0, 0.0)).Edge());
  aWire.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(20.0, 0.0, 0.0), gp_Pnt(20.0, 12.0, 0.0)).Edge());
  aWire.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(20.0, 12.0, 0.0), gp_Pnt(0.0, 12.0, 0.0)).Edge());
  aWire.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(0.0, 12.0, 0.0), gp_Pnt(0.0, 0.0, 0.0)).Edge());
  theBase = BRepBuilderAPI_MakeFace(aWire.Wire(), true).Face();
  return BRepPrimAPI_MakePrism(theBase, gp_Vec(0.0, 0.0, 3.0)).Shape();
}

// Fillets every top edge of the prism with theRadius and checks the result.
void checkTopFillet(const double theRadius)
{
  TopoDS_Face        aBase;
  const TopoDS_Shape aPrism = makePrism(aBase);
  ASSERT_TRUE(BRepCheck_Analyzer(aPrism).IsValid());

  BRepFilletAPI_MakeFillet                                      aFillet(aPrism);
  NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> anEdges;
  TopExp::MapShapes(aPrism, TopAbs_EDGE, anEdges);
  int aNbEdges = 0;
  for (int anIndex = 1; anIndex <= anEdges.Extent(); ++anIndex)
  {
    const TopoDS_Edge anEdge = TopoDS::Edge(anEdges(anIndex));
    BRepAdaptor_Curve aCurve(anEdge);
    if (std::abs(aCurve.Value(aCurve.FirstParameter()).Z() - 3.0) < 1.e-9
        && std::abs(aCurve.Value(aCurve.LastParameter()).Z() - 3.0) < 1.e-9)
    {
      EXPECT_NO_THROW(aFillet.Add(theRadius, anEdge));
      ++aNbEdges;
    }
  }
  ASSERT_EQ(aNbEdges, 6);
  EXPECT_NO_THROW(aFillet.Build());
  ASSERT_TRUE(aFillet.IsDone());
  EXPECT_TRUE(BRepCheck_Analyzer(aFillet.Shape()).IsValid());

  GProp_GProps aBefore, anAfter;
  BRepGProp::VolumeProperties(aPrism, aBefore);
  BRepGProp::VolumeProperties(aFillet.Shape(), anAfter);
  EXPECT_LT(anAfter.Mass(), aBefore.Mass());
}
} // namespace

// The fillet takes the tangent of an edge whose first derivative vanishes at a vertex from its
// first non-null derivative, and the wall's normal along its singular line from its limit.
TEST(BRepFilletAPI_MakeFilletTest, Build_ZeroFirstDerivativeAtVertex_ValidFillet)
{
  checkTopFillet(0.5);
}
