# Test source files for TKTopAlgo
# Modified by TigerOCCT on 2026-12-04: adds the same-parameter regression test of tiger/docs/changes.md.
set(OCCT_TKTopAlgo_GTests_FILES_LOCATION "${CMAKE_CURRENT_LIST_DIR}")

set(OCCT_TKTopAlgo_GTests_FILES
  BRepBuilderAPI_Copy_Test.cxx
  BRepBuilderAPI_MakeEdge_Test.cxx
  BRepBuilderAPI_MakeFace_Test.cxx
  BRepBuilderAPI_MakeWire_Test.cxx
  BRepBuilderAPI_Transform_Test.cxx
  BRepCheck_Face_Test.cxx
  BRepClass3d_SolidClassifier_Test.cxx
  BRepExtrema_DistShapeShape_Test.cxx
  BRepGProp_Test.cxx
  Bisector_BisecAna_Test.cxx
  BRepLib_CheckCurveOnSurface_Test.cxx
  BRepLib_MakeWire_Test.cxx
  BRepLib_SameParameter_Test.cxx
  BRepOffsetAPI_ThruSections_Test.cxx
)
