# Test source files for TKFillet
# Modified by TigerOCCT on 2026-12-03: adds the fillet regression tests of tiger/docs/changes.md.
set(OCCT_TKFillet_GTests_FILES_LOCATION "${CMAKE_CURRENT_LIST_DIR}")

set(OCCT_TKFillet_GTests_FILES
  BRepFilletAPI_ConsumedFaces_Test.cxx
  BRepFilletAPI_MakeChamfer_Test.cxx
  BRepFilletAPI_MakeFillet_Prolongation_Test.cxx
  BRepFilletAPI_MakeFillet_Test.cxx
  BRepFilletAPI_MakeFillet_ZeroDerivative_Test.cxx
  ChFi3d_Builder_0_Test.cxx
)
