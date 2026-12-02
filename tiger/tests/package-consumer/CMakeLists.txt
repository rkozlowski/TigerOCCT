# A consumer of a TigerOCCT package: finds it through upstream's CMake package
# configuration, exactly as Tiger3dForge does, and links the shipped toolkits.
cmake_minimum_required(VERSION 3.21)
project(TigerOcctPackageConsumer LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(OpenCASCADE CONFIG REQUIRED)
message(STATUS "OpenCASCADE ${OpenCASCADE_VERSION} from ${OpenCASCADE_DIR}")

add_executable(tigerocct-package-consumer main.cpp)
target_link_libraries(tigerocct-package-consumer PRIVATE TKFillet TKPrim TKOffset TKMesh TKBO TKTopAlgo TKBRep TKG3d TKMath TKernel)
