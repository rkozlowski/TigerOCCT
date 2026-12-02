// Smoke test of a TigerOCCT package from a consumer's side: the headers compile, the shipped
// libraries link and load, and a fillet, an offset and a mesh give the expected results.
#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepGProp.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <Poly_Triangulation.hxx>
#include <Standard_Version.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopTools_ListOfShape.hxx>
#include <TopoDS.hxx>

#include <cmath>
#include <cstdio>
#include <numbers>

namespace
{
double Volume(const TopoDS_Shape& theShape)
{
  GProp_GProps aProps;
  BRepGProp::VolumeProperties(theShape, aProps);
  return aProps.Mass();
}

bool Check(bool theOk, const char* theWhat)
{
  std::printf("%s  %s\n", theOk ? "PASS" : "FAIL", theWhat);
  return theOk;
}
} // namespace

int main()
{
  std::printf("OCCT %s\n", OCC_VERSION_COMPLETE);
  bool anOk = true;

  // A 20 x 30 x 40 box with all twelve edges filleted at radius 2.
  const TopoDS_Shape aBox = BRepPrimAPI_MakeBox(20.0, 30.0, 40.0).Shape();
  BRepFilletAPI_MakeFillet aFillet(aBox);
  for (TopExp_Explorer anExp(aBox, TopAbs_EDGE); anExp.More(); anExp.Next())
  {
    aFillet.Add(2.0, TopoDS::Edge(anExp.Current()));
  }
  aFillet.Build();
  anOk &= Check(aFillet.IsDone(), "fillet built");
  if (!aFillet.IsDone())
  {
    return 1;
  }
  const TopoDS_Shape aRounded = aFillet.Shape();
  anOk &= Check(BRepCheck_Analyzer(aRounded).IsValid(), "filleted solid is valid");

  // Exact volume of a box with every edge rounded at radius r: the inner box, a slab of
  // thickness r on each face, a quarter cylinder along each edge and an eighth sphere per corner.
  const double a = 20.0, b = 30.0, c = 40.0, r = 2.0, pi = std::numbers::pi;
  const double anExpected = (a - 2 * r) * (b - 2 * r) * (c - 2 * r)
                            + 2 * r * ((a - 2 * r) * (b - 2 * r) + (b - 2 * r) * (c - 2 * r) + (a - 2 * r) * (c - 2 * r))
                            + pi * r * r * ((a - 2 * r) + (b - 2 * r) + (c - 2 * r))
                            + 4.0 / 3.0 * pi * r * r * r;
  const double aVolume = Volume(aRounded);
  std::printf("      volume %.6f, expected %.6f\n", aVolume, anExpected);
  anOk &= Check(std::abs(aVolume - anExpected) < 1e-6 * anExpected, "filleted volume matches the closed form");

  // A hollow box with 1 thick walls and no open face: a thick solid by offset.
  TopTools_ListOfShape aNoFaces;
  BRepOffsetAPI_MakeThickSolid aThick;
  aThick.MakeThickSolidByJoin(aBox, aNoFaces, -1.0, 1e-6);
  aThick.Build();
  anOk &= Check(aThick.IsDone() && BRepCheck_Analyzer(aThick.Shape()).IsValid(), "offset (thick solid) built and valid");

  // Mesh the filleted solid.
  BRepMesh_IncrementalMesh aMesh(aRounded, 0.05, false, 0.2, false);
  int aTriangles = 0;
  bool aAllFaces = true;
  for (TopExp_Explorer anExp(aRounded, TopAbs_FACE); anExp.More(); anExp.Next())
  {
    TopLoc_Location aLoc;
    const Handle(Poly_Triangulation) aTri = BRep_Tool::Triangulation(TopoDS::Face(anExp.Current()), aLoc);
    if (aTri.IsNull())
    {
      aAllFaces = false;
      continue;
    }
    aTriangles += aTri->NbTriangles();
  }
  std::printf("      %d triangles\n", aTriangles);
  anOk &= Check(aMesh.IsDone() && aAllFaces && aTriangles > 0, "every face meshed");

  std::printf("%s\n", anOk ? "ALL PASSED" : "FAILED");
  return anOk ? 0 : 1;
}
