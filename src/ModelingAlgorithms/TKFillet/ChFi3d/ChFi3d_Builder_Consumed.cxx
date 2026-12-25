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

// Added by TigerOCCT on 2026-12-24.

#include <BRepAdaptor_Curve.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepGProp.hxx>
#include <BRepLib.hxx>
#include <BRepTools_ReShape.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <ChFi3d_Builder.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GeomAPI_ProjectPointOnCurve.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_Map.hxx>
#include <NCollection_Sequence.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopOpeBRepBuild_HBuilder.hxx>
#include <TopOpeBRepDS_CurvePointInterference.hxx>
#include <TopOpeBRepDS_HDataStructure.hxx>
#include <TopOpeBRepDS_SurfaceCurveInterference.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Iterator.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Solid.hxx>

#include <algorithm>
#include <cmath>

namespace
{
using ShapeMap = NCollection_Map<TopoDS_Shape, TopTools_ShapeMapHasher>;

double edgeLength(const TopoDS_Edge& theEdge)
{
  if (BRep_Tool::Degenerated(theEdge))
  {
    return 0.;
  }
  return GCPnts_AbscissaPoint::Length(BRepAdaptor_Curve(theEdge));
}

//! Whether the point lies on the edge within the tolerance.
bool isOn(const gp_Pnt& thePoint, const TopoDS_Edge& theEdge, const double theTol)
{
  double                        aFirst = 0., aLast = 0.;
  const occ::handle<Geom_Curve> aCurve = BRep_Tool::Curve(theEdge, aFirst, aLast);
  if (aCurve.IsNull())
  {
    return false;
  }
  if (aCurve->Value(aFirst).Distance(thePoint) <= theTol
      || aCurve->Value(aLast).Distance(thePoint) <= theTol)
  {
    return true;
  }
  const GeomAPI_ProjectPointOnCurve aProjection(thePoint, aCurve, aFirst, aLast);
  return aProjection.NbPoints() > 0 && aProjection.LowerDistance() <= theTol;
}

//! Whether the edge lies all along on others of the list: nothing is between them.
bool isDoubled(const NCollection_Sequence<TopoDS_Edge>& theEdges, const int theIndex)
{
  const TopoDS_Edge&      anEdge = theEdges(theIndex);
  const BRepAdaptor_Curve aCurve(anEdge);
  const double            aLength = GCPnts_AbscissaPoint::Length(aCurve);
  // The middle first: it is seldom on another by chance.
  for (const int i : {8, 4, 12, 2, 6, 10, 14, 1, 3, 5, 7, 9, 11, 13, 15, 0, 16})
  {
    const gp_Pnt aPoint =
      i == 16
        ? aCurve.Value(aCurve.LastParameter())
        : aCurve.Value(
            GCPnts_AbscissaPoint(aCurve, i / 16. * aLength, aCurve.FirstParameter()).Parameter());
    bool isFound = false;
    for (int j = 1; j <= theEdges.Length() && !isFound; ++j)
    {
      isFound = j != theIndex
                && isOn(aPoint,
                        theEdges(j),
                        BRep_Tool::Tolerance(anEdge) + BRep_Tool::Tolerance(theEdges(j))
                          + Precision::Confusion());
    }
    if (!isFound)
    {
      return false;
    }
  }
  return true;
}

//! What is left of an edge once every contact on it has cut away its side: from the last point that
//! keeps what follows it to the first that keeps what precedes it.
struct Remainder
{
  double First      = 0.;
  double Last       = 0.;
  bool   IsFirstCut = false;
  bool   IsLastCut  = false;
};

Remainder remainderOf(const TopoDS_Edge& theEdge, const TopOpeBRepDS_DataStructure& theDStr)
{
  Remainder aLeft;
  BRep_Tool::Range(theEdge, aLeft.First, aLeft.Last);
  for (NCollection_List<occ::handle<TopOpeBRepDS_Interference>>::Iterator anIt(
         theDStr.ShapeInterferences(theEdge));
       anIt.More();
       anIt.Next())
  {
    const occ::handle<TopOpeBRepDS_CurvePointInterference> aCPI =
      occ::down_cast<TopOpeBRepDS_CurvePointInterference>(anIt.Value());
    if (aCPI.IsNull())
    {
      continue;
    }
    const TopAbs_Orientation aKeepSide = aCPI->Transition().Orientation(TopAbs_IN);
    if (aKeepSide == TopAbs_FORWARD)
    {
      aLeft.IsFirstCut = true;
      aLeft.First      = std::max(aLeft.First, aCPI->Parameter());
    }
    else if (aKeepSide == TopAbs_REVERSED)
    {
      aLeft.IsLastCut = true;
      aLeft.Last      = std::min(aLeft.Last, aCPI->Parameter());
    }
  }
  return aLeft;
}

//! Whether the remainder is no longer than the edge's tolerance, whichever of its ends comes first.
bool isNothing(const TopoDS_Edge& theEdge, const Remainder& theLeft)
{
  const BRepAdaptor_Curve aCurve(theEdge);
  const double            aTol = BRep_Tool::Tolerance(theEdge) + Precision::Confusion();
  return theLeft.Last <= theLeft.First
           ? aCurve.Value(theLeft.First).Distance(aCurve.Value(theLeft.Last)) <= aTol
           : GCPnts_AbscissaPoint::Length(aCurve, theLeft.First, theLeft.Last) <= aTol;
}

//! Whether the contacts leave nothing of the edge.
bool isConsumed(const TopoDS_Edge& theEdge, const occ::handle<TopOpeBRepDS_HDataStructure>& theDS)
{
  const TopOpeBRepDS_DataStructure& aDStr = theDS->DS();
  if (!aDStr.HasShape(theEdge))
  {
    return false;
  }
  const Remainder aLeft = remainderOf(theEdge, aDStr);
  return (aLeft.IsFirstCut || aLeft.IsLastCut) && isNothing(theEdge, aLeft);
}

//! Whether a face has no width: twice its area over its perimeter within the tolerance of its
//! edges.
bool hasNoWidth(const TopoDS_Face& theFace)
{
  double aPerimeter = 0., aTol = Precision::Confusion();
  for (TopExp_Explorer anExp(theFace, TopAbs_EDGE); anExp.More(); anExp.Next())
  {
    const TopoDS_Edge& anEdge = TopoDS::Edge(anExp.Current());
    aPerimeter += edgeLength(anEdge);
    aTol = std::max(aTol, BRep_Tool::Tolerance(anEdge));
  }
  if (aPerimeter <= aTol)
  {
    return true;
  }
  GProp_GProps aProps;
  BRepGProp::SurfaceProperties(theFace, aProps);
  return 2. * std::abs(aProps.Mass()) / aPerimeter <= 2. * aTol;
}
} // namespace

//=================================================================================================

void ChFi3d_Builder::OrderMeetingCuts()
{
  TopOpeBRepDS_DataStructure& aDStr = myDS->ChangeDS();
  for (int aShapeIndex = 1; aShapeIndex <= aDStr.NbShapes(); ++aShapeIndex)
  {
    const TopoDS_Shape aShape = aDStr.Shape(aShapeIndex);
    if (aShape.IsNull() || aShape.ShapeType() != TopAbs_EDGE
        || BRep_Tool::Degenerated(TopoDS::Edge(aShape)))
    {
      continue;
    }
    const TopoDS_Edge& anEdge = TopoDS::Edge(aShape);
    const Remainder    aLeft  = remainderOf(anEdge, aDStr);
    if (!aLeft.IsFirstCut || !aLeft.IsLastCut || aLeft.First < aLeft.Last
        || !isNothing(anEdge, aLeft))
    {
      continue;
    }
    const double aFirst = aLeft.Last;
    const double aLast  = std::max(aLeft.First, std::nextafter(aFirst, RealLast()));
    for (NCollection_List<occ::handle<TopOpeBRepDS_Interference>>::Iterator anIt(
           aDStr.ChangeShapeInterferences(anEdge));
         anIt.More();
         anIt.Next())
    {
      const occ::handle<TopOpeBRepDS_CurvePointInterference> aCPI =
        occ::down_cast<TopOpeBRepDS_CurvePointInterference>(anIt.Value());
      if (aCPI.IsNull())
      {
        continue;
      }
      const TopAbs_Orientation aKeepSide = aCPI->Transition().Orientation(TopAbs_IN);
      if (aKeepSide == TopAbs_FORWARD && aCPI->Parameter() == aLeft.First)
      {
        aCPI->Parameter(aFirst);
      }
      else if (aKeepSide == TopAbs_REVERSED && aCPI->Parameter() == aLeft.Last)
      {
        aCPI->Parameter(aLast);
      }
    }
  }
}

//=================================================================================================

bool ChFi3d_Builder::CloseConsumedFaces(const NCollection_Map<int>& theTouched)
{
  if (TopExp_Explorer(myShape, TopAbs_SHELL, TopAbs_SOLID).More())
  {
    // An open shell is no solid to close.
    return theTouched.IsEmpty();
  }
  const TopOpeBRepDS_DataStructure& aDStr = myDS->DS();
  // The faces of which the contacts leave nothing: the curves the blends touch such a face in are
  // the same curves twice, or have no length, and every edge of the face is blended or cut away
  // whole.
  ShapeMap aConsumed;
  for (int aShapeIndex = 1; aShapeIndex <= aDStr.NbShapes(); ++aShapeIndex)
  {
    const TopoDS_Shape aShape = aDStr.Shape(aShapeIndex);
    if (aShape.IsNull() || aShape.ShapeType() != TopAbs_FACE)
    {
      continue;
    }
    NCollection_Sequence<TopoDS_Edge> aContacts;
    bool                              isTouched = false;
    for (NCollection_List<occ::handle<TopOpeBRepDS_Interference>>::Iterator anIt(
           aDStr.ShapeInterferences(aShape));
         anIt.More();
         anIt.Next())
    {
      const occ::handle<TopOpeBRepDS_SurfaceCurveInterference> aSCI =
        occ::down_cast<TopOpeBRepDS_SurfaceCurveInterference>(anIt.Value());
      if (aSCI.IsNull() || aSCI->GeometryType() != TopOpeBRepDS_CURVE)
      {
        continue;
      }
      isTouched = true;
      for (NCollection_List<TopoDS_Shape>::Iterator anEdgeIt(myCoup->NewEdges(aSCI->Geometry()));
           anEdgeIt.More();
           anEdgeIt.Next())
      {
        const TopoDS_Edge& anEdge = TopoDS::Edge(anEdgeIt.Value());
        if (edgeLength(anEdge) > BRep_Tool::Tolerance(anEdge) + Precision::Confusion())
        {
          aContacts.Append(anEdge);
        }
      }
    }
    // A contact that is a point is no curve of the face; the edge it stands for is blended all the
    // same.
    for (TopExp_Explorer anExp(aShape, TopAbs_EDGE); anExp.More() && !isTouched; anExp.Next())
    {
      isTouched = myEVIMap.IsBound(anExp.Current());
    }
    if (!isTouched)
    {
      continue;
    }
    bool isLeft = false;
    for (TopExp_Explorer anExp(aShape, TopAbs_EDGE); anExp.More() && !isLeft; anExp.Next())
    {
      const TopoDS_Edge& anEdge = TopoDS::Edge(anExp.Current());
      isLeft =
        !BRep_Tool::Degenerated(anEdge) && !myEVIMap.IsBound(anEdge) && !isConsumed(anEdge, myDS);
    }
    for (int i = 1; i <= aContacts.Length() && !isLeft; ++i)
    {
      isLeft = !isDoubled(aContacts, i);
    }
    if (!isLeft)
    {
      aConsumed.Add(aShape);
    }
  }
  for (NCollection_Map<int>::Iterator anIt(theTouched); anIt.More(); anIt.Next())
  {
    if (!aConsumed.Contains(aDStr.Shape(anIt.Key())))
    {
      // Contacts meet, and something of the face is left.
      return false;
    }
  }

  // What the reconstruction made of them, and the blends between two such faces that have no width.
  ShapeMap aDropped;
  for (ShapeMap::Iterator anIt(aConsumed); anIt.More(); anIt.Next())
  {
    aDropped.Add(anIt.Value());
    for (const TopAbs_State aState : {TopAbs_IN, TopAbs_OUT, TopAbs_ON})
    {
      if (!myCoup->IsSplit(anIt.Value(), aState))
      {
        continue;
      }
      for (NCollection_List<TopoDS_Shape>::Iterator aSplitIt(myCoup->Splits(anIt.Value(), aState));
           aSplitIt.More();
           aSplitIt.Next())
      {
        aDropped.Add(aSplitIt.Value());
      }
    }
  }
  if (!aConsumed.IsEmpty())
  {
    for (int aSurface = 1; aSurface <= myDS->NbSurfaces(); ++aSurface)
    {
      for (NCollection_List<TopoDS_Shape>::Iterator aFaceIt(myCoup->NewFaces(aSurface));
           aFaceIt.More();
           aFaceIt.Next())
      {
        if (hasNoWidth(TopoDS::Face(aFaceIt.Value())))
        {
          aDropped.Add(aFaceIt.Value());
        }
      }
    }
  }
  bool isNeeded = false;
  for (TopExp_Explorer anExp(myShapeResult, TopAbs_FACE); anExp.More() && !isNeeded; anExp.Next())
  {
    isNeeded = aDropped.Contains(anExp.Current());
  }
  if (!isNeeded)
  {
    // The reconstruction left the consumed faces out by itself, or there are none.
    return theTouched.IsEmpty() || BRepCheck_Analyzer(myShapeResult).IsValid();
  }

  // The faces there are: the result's and the blends' own. Where the blends leave nothing of any
  // face the reconstruction may find no solid at all, and the given one stands in the result as it
  // was.
  NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> aCandidates;
  for (TopExp_Explorer anExp(myShapeResult, TopAbs_FACE); anExp.More(); anExp.Next())
  {
    aCandidates.Add(anExp.Current());
  }
  for (int aSurface = 1; aSurface <= myDS->NbSurfaces(); ++aSurface)
  {
    for (NCollection_List<TopoDS_Shape>::Iterator aFaceIt(myCoup->NewFaces(aSurface));
         aFaceIt.More();
         aFaceIt.Next())
    {
      aCandidates.Add(aFaceIt.Value());
    }
  }

  // The faces that stay, without edges of no length.
  occ::handle<BRepTools_ReShape> aReShape = new BRepTools_ReShape;
  // Only what the reconstruction made beside a face that is gone is a remainder: an edge of the
  // body is no longer than its tolerance because it was given, and stays.
  ShapeMap aBodyEdges, aBeside;
  for (TopExp_Explorer anExp(myShape, TopAbs_EDGE); anExp.More(); anExp.Next())
  {
    aBodyEdges.Add(anExp.Current());
  }
  for (ShapeMap::Iterator anIt(aDropped); anIt.More(); anIt.Next())
  {
    for (TopExp_Explorer anExp(anIt.Value(), TopAbs_VERTEX); anExp.More(); anExp.Next())
    {
      aBeside.Add(anExp.Current());
    }
  }
  // The vertices an edge of no length joins are one: each leads to the one it is replaced by.
  NCollection_IndexedDataMap<TopoDS_Shape, TopoDS_Shape, TopTools_ShapeMapHasher> anInto;
  const auto aVertexOf = [&](TopoDS_Shape theVertex) {
    for (int i = anInto.FindIndex(theVertex); i > 0; i = anInto.FindIndex(theVertex))
    {
      theVertex = anInto(i);
    }
    return theVertex;
  };
  const auto aJoin = [&](const TopoDS_Shape& theVertex1, const TopoDS_Shape& theVertex2) {
    const TopoDS_Shape aOne = aVertexOf(theVertex1.Oriented(TopAbs_FORWARD));
    const TopoDS_Shape aTwo = aVertexOf(theVertex2.Oriented(TopAbs_FORWARD));
    if (!aOne.IsSame(aTwo))
    {
      anInto.Add(aTwo, aOne);
    }
  };
  NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> aKept;
  for (int aCandidate = 1; aCandidate <= aCandidates.Extent(); ++aCandidate)
  {
    const TopoDS_Shape& aFace = aCandidates(aCandidate);
    if (aDropped.Contains(aFace))
    {
      continue;
    }
    aKept.Add(aFace);
    for (TopExp_Explorer anEdgeExp(aFace, TopAbs_EDGE); anEdgeExp.More(); anEdgeExp.Next())
    {
      const TopoDS_Edge& anEdge = TopoDS::Edge(anEdgeExp.Current());
      if (BRep_Tool::Degenerated(anEdge) || aBodyEdges.Contains(anEdge)
          || aReShape->IsRecorded(anEdge)
          || edgeLength(anEdge) > BRep_Tool::Tolerance(anEdge) + Precision::Confusion())
      {
        continue;
      }
      TopoDS_Vertex aV1, aV2;
      TopExp::Vertices(anEdge, aV1, aV2);
      if (!aBeside.Contains(aV1) && !aBeside.Contains(aV2))
      {
        continue;
      }
      aReShape->Remove(anEdge);
      aJoin(aV1, aV2);
    }
    // Where the reconstruction left such an edge out by itself, its two ends stand open in the
    // face's wire.
    NCollection_IndexedDataMap<TopoDS_Shape, int, TopTools_ShapeMapHasher> anEnds;
    for (TopExp_Explorer anEdgeExp(aFace, TopAbs_EDGE); anEdgeExp.More(); anEdgeExp.Next())
    {
      for (TopoDS_Iterator aVertexIt(anEdgeExp.Current()); aVertexIt.More(); aVertexIt.Next())
      {
        const int anIndex = anEnds.Add(aVertexIt.Value(), 0);
        ++anEnds.ChangeFromIndex(anIndex);
      }
    }
    for (int i = 1; i <= anEnds.Extent(); ++i)
    {
      for (int j = i + 1; j <= anEnds.Extent() && anEnds(i) % 2 != 0; ++j)
      {
        const TopoDS_Vertex& aV1 = TopoDS::Vertex(anEnds.FindKey(i));
        const TopoDS_Vertex& aV2 = TopoDS::Vertex(anEnds.FindKey(j));
        if (anEnds(j) % 2 != 0
            && BRep_Tool::Pnt(aV1).Distance(BRep_Tool::Pnt(aV2))
                 <= BRep_Tool::Tolerance(aV1) + BRep_Tool::Tolerance(aV2) + Precision::Confusion())
        {
          aJoin(aV1, aV2);
        }
      }
    }
  }
  // A void no blend touches is told from its place against the shell around it, which where that
  // shell touches itself the reconstruction gets wrong: it stays as it was.
  const auto isInDS = [&](const TopoDS_Shape& theShape) {
    for (TopExp_Explorer anExp(theShape, TopAbs_FACE); anExp.More(); anExp.Next())
    {
      if (aDStr.HasShape(anExp.Current()))
      {
        return true;
      }
    }
    return false;
  };
  for (TopExp_Explorer aSolidExp(myShape, TopAbs_SOLID); aSolidExp.More(); aSolidExp.Next())
  {
    if (!isInDS(aSolidExp.Current()))
    {
      continue;
    }
    for (TopExp_Explorer aShellExp(aSolidExp.Current(), TopAbs_SHELL); aShellExp.More();
         aShellExp.Next())
    {
      if (isInDS(aShellExp.Current()))
      {
        continue;
      }
      for (TopExp_Explorer aFaceExp(aShellExp.Current(), TopAbs_FACE); aFaceExp.More();
           aFaceExp.Next())
      {
        aKept.Add(aFaceExp.Current());
      }
    }
  }
  // The vertices that become one are a new one whose tolerance reaches all of them: an edge that
  // ended in any of them ends in it.
  NCollection_IndexedDataMap<TopoDS_Shape, double, TopTools_ShapeMapHasher> aReaches;
  for (int i = 1; i <= anInto.Extent(); ++i)
  {
    const TopoDS_Vertex& aLeft       = TopoDS::Vertex(anInto.FindKey(i));
    const TopoDS_Vertex  aKeptVertex = TopoDS::Vertex(aVertexOf(aLeft));
    double&              aReach =
      aReaches.ChangeFromIndex(aReaches.Add(aKeptVertex, BRep_Tool::Tolerance(aKeptVertex)));
    aReach = std::max(aReach,
                      BRep_Tool::Pnt(aLeft).Distance(BRep_Tool::Pnt(aKeptVertex))
                        + BRep_Tool::Tolerance(aLeft));
  }
  for (int i = 1; i <= aReaches.Extent(); ++i)
  {
    TopoDS_Vertex aNew;
    BRep_Builder().MakeVertex(aNew,
                              BRep_Tool::Pnt(TopoDS::Vertex(aReaches.FindKey(i))),
                              aReaches(i));
    aReShape->Replace(aReaches.FindKey(i), aNew);
    for (int j = 1; j <= anInto.Extent(); ++j)
    {
      if (aVertexOf(anInto.FindKey(j)).IsSame(aReaches.FindKey(i)))
      {
        aReShape->Replace(anInto.FindKey(j), aNew);
      }
    }
  }
  if (aKept.IsEmpty())
  {
    return false;
  }

  // Joined along the contacts they share: the edges left with one face, at their own tolerance.
  NCollection_Sequence<TopoDS_Shape>                                     aFaces;
  NCollection_IndexedDataMap<TopoDS_Shape, int, TopTools_ShapeMapHasher> aUses;
  for (int i = 1; i <= aKept.Extent(); ++i)
  {
    const TopoDS_Shape aFace = aReShape->Apply(aKept(i));
    if (aFace.IsNull() || aFace.ShapeType() != TopAbs_FACE)
    {
      return false;
    }
    aFaces.Append(aFace);
    for (TopExp_Explorer anExp(aFace, TopAbs_EDGE); anExp.More(); anExp.Next())
    {
      const int anIndex = aUses.Add(anExp.Current(), 0);
      ++aUses.ChangeFromIndex(anIndex);
    }
  }
  double aTol = Precision::Confusion();
  for (int i = 1; i <= aUses.Extent(); ++i)
  {
    const TopoDS_Edge& anEdge = TopoDS::Edge(aUses.FindKey(i));
    if (aUses(i) == 1 && !BRep_Tool::Degenerated(anEdge))
    {
      aTol = std::max(aTol, 2. * BRep_Tool::Tolerance(anEdge));
    }
  }
  // Contacts made of other pieces on either side are cut where the other's end, if they have to be.
  occ::handle<BRepBuilderAPI_Sewing> aSewer;
  bool                               isJoined = false;
  for (const bool isCutting : {false, true})
  {
    aSewer = new BRepBuilderAPI_Sewing(aTol, true, false, isCutting, false);
    for (int i = 1; i <= aFaces.Length(); ++i)
    {
      aSewer->Add(aFaces(i));
    }
    aSewer->Perform();
    isJoined = aSewer->NbFreeEdges() == 0 && aSewer->NbMultipleEdges() == 0
               && !aSewer->SewedShape().IsNull();
    if (isJoined)
    {
      break;
    }
  }
  if (!isJoined)
  {
    return false;
  }
  const BRepBuilderAPI_Sewing& aSewing = *aSewer;

  BRep_Builder    aBuilder;
  TopoDS_Compound aResult;
  aBuilder.MakeCompound(aResult);
  NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> aShells;
  TopExp::MapShapes(aSewing.SewedShape(), TopAbs_SHELL, aShells);
  // A face closed by itself, a spherical void's, is sewn to nothing and stands without a shell.
  for (TopExp_Explorer anExp(aSewing.SewedShape(), TopAbs_FACE, TopAbs_SHELL); anExp.More();
       anExp.Next())
  {
    TopoDS_Shell aShell;
    aBuilder.MakeShell(aShell);
    aBuilder.Add(aShell, anExp.Current());
    aShell.Closed(true);
    aShells.Add(aShell);
  }
  int aNbFaces = 0;
  for (int i = 1; i <= aShells.Extent(); ++i)
  {
    for (TopExp_Explorer anExp(aShells(i), TopAbs_FACE); anExp.More(); anExp.Next())
    {
      ++aNbFaces;
    }
  }
  if (aNbFaces != aKept.Extent())
  {
    return false;
  }
  if (aShells.IsEmpty())
  {
    return false;
  }
  // Each shell bounds a solid of its own or is a void in the smallest one around it, as it lies in
  // an even or an odd number of the others.
  NCollection_Sequence<TopoDS_Solid> aBalls;
  NCollection_Sequence<double>       aVolumes;
  for (int i = 1; i <= aShells.Extent(); ++i)
  {
    TopoDS_Solid aBall;
    aBuilder.MakeSolid(aBall);
    aBuilder.Add(aBall, aShells(i).Oriented(TopAbs_FORWARD));
    if (!BRepLib::OrientClosedSolid(aBall))
    {
      return false;
    }
    GProp_GProps aProps;
    BRepGProp::VolumeProperties(aBall, aProps);
    aBalls.Append(aBall);
    aVolumes.Append(aProps.Mass());
  }
  NCollection_Sequence<int> aDepths, anAround;
  for (int i = 1; i <= aBalls.Length(); ++i)
  {
    const TopExp_Explorer aVertexExp(aBalls(i), TopAbs_VERTEX);
    if (!aVertexExp.More())
    {
      return false;
    }
    int aDepth = 0, aSmallest = 0;
    for (int j = 1; j <= aBalls.Length(); ++j)
    {
      if (i == j)
      {
        continue;
      }
      BRepClass3d_SolidClassifier aClassifier(aBalls(j));
      aClassifier.Perform(BRep_Tool::Pnt(TopoDS::Vertex(aVertexExp.Current())),
                          Precision::Confusion());
      if (aClassifier.State() == TopAbs_IN)
      {
        ++aDepth;
        if (aSmallest == 0 || aVolumes(j) < aVolumes(aSmallest))
        {
          aSmallest = j;
        }
      }
      else if (aClassifier.State() != TopAbs_OUT)
      {
        return false;
      }
    }
    aDepths.Append(aDepth);
    anAround.Append(aSmallest);
  }
  for (int i = 1; i <= aBalls.Length(); ++i)
  {
    if (aDepths(i) % 2 == 0)
    {
      continue;
    }
    for (TopoDS_Iterator aShellIt(aBalls(i)); aShellIt.More(); aShellIt.Next())
    {
      aBuilder.Add(aBalls.ChangeValue(anAround(i)), aShellIt.Value().Reversed());
    }
  }
  for (int i = 1; i <= aBalls.Length(); ++i)
  {
    if (aDepths(i) % 2 == 0)
    {
      aBuilder.Add(aResult, aBalls(i));
    }
  }

  // Two blends tangent to one face are tangent to each other where it is gone.
  NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher>
    anEdgeFaces;
  TopExp::MapShapesAndAncestors(aResult, TopAbs_EDGE, TopAbs_FACE, anEdgeFaces);
  for (int i = 1; i <= anEdgeFaces.Extent(); ++i)
  {
    TopoDS_Edge anEdge = TopoDS::Edge(anEdgeFaces.FindKey(i));
    if (!BRep_Tool::Degenerated(anEdge) && anEdgeFaces(i).Extent() == 2)
    {
      BRepLib::EncodeRegularity(anEdge,
                                TopoDS::Face(anEdgeFaces(i).First()),
                                TopoDS::Face(anEdgeFaces(i).Last()),
                                Precision::Angular());
    }
  }
  if (!BRepCheck_Analyzer(aResult).IsValid())
  {
    return false;
  }

  // What became of each face and edge, for the history.
  myClosing.Clear();
  for (ShapeMap::Iterator anIt(aDropped); anIt.More(); anIt.Next())
  {
    myClosing.Bind(anIt.Value(), TopoDS_Shape());
  }
  NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> aFinal;
  TopExp::MapShapes(aResult, aFinal);
  for (int i = 1; i <= aKept.Extent(); ++i)
  {
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> aParts;
    TopExp::MapShapes(aKept(i), aParts);
    for (int j = 1; j <= aParts.Extent(); ++j)
    {
      const TopoDS_Shape& aPart = aParts(j);
      if (myClosing.IsBound(aPart) || aPart.ShapeType() == TopAbs_WIRE)
      {
        continue;
      }
      TopoDS_Shape aNow = aReShape->Value(aPart);
      if (!aNow.IsNull())
      {
        aNow = aNow.ShapeType() == TopAbs_VERTEX
                 ? aNow
                 : (aSewing.IsModifiedSubShape(aNow)
                      ? aSewing.ModifiedSubShape(aNow)
                      : (aSewing.IsModified(aNow) ? aSewing.Modified(aNow) : aNow));
      }
      const int anIndex = aNow.IsNull() ? 0 : aFinal.FindIndex(aNow);
      if (anIndex == 0 || !aFinal(anIndex).IsSame(aPart))
      {
        myClosing.Bind(aPart, anIndex == 0 ? TopoDS_Shape() : aFinal(anIndex));
      }
    }
  }
  myShapeResult = aResult;
  return true;
}

//=================================================================================================

bool ChFi3d_Builder::IsClosing(const TopoDS_Shape& theShape) const
{
  return myClosing.IsBound(theShape);
}

//=================================================================================================

void ChFi3d_Builder::Closing(NCollection_List<TopoDS_Shape>& theShapes) const
{
  if (myClosing.IsEmpty())
  {
    return;
  }
  NCollection_List<TopoDS_Shape> aNow;
  for (NCollection_List<TopoDS_Shape>::Iterator anIt(theShapes); anIt.More(); anIt.Next())
  {
    const TopoDS_Shape* aShape = myClosing.Seek(anIt.Value());
    if (aShape == nullptr)
    {
      aNow.Append(anIt.Value());
    }
    else if (!aShape->IsNull())
    {
      aNow.Append(*aShape);
    }
  }
  theShapes = aNow;
}
