cmake_minimum_required(VERSION 3.22)
project(da3dalus_simulation LANGUAGES CXX)

option(BUILD_EXTENSION "Build the Godot extension (fetches godot-cpp)" ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

include(FetchContent)
# A cached override that points to a deleted folder would stop the build: fetch the dependency instead.
foreach(override FETCHCONTENT_SOURCE_DIR_JSON FETCHCONTENT_SOURCE_DIR_GODOT-CPP)
  if(${override} AND NOT IS_DIRECTORY "${${override}}")
    message(STATUS "${override} is missing (${${override}}), fetching it")
    unset(${override} CACHE)
  endif()
endforeach()
FetchContent_Declare(json URL https://github.com/nlohmann/json/releases/download/v3.12.0/json.tar.xz DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
FetchContent_MakeAvailable(json)

add_library(flight_core STATIC flight_core/src/aircraft.cpp flight_core/src/atmosphere.cpp flight_core/src/simulator.cpp flight_core/src/terrain_flow.cpp)
target_include_directories(flight_core PUBLIC flight_core/include)
target_link_libraries(flight_core PUBLIC nlohmann_json::nlohmann_json)

# C interface for the Python tools (trim, validation).
add_library(flight_core_c SHARED flight_core/src/c_api.cpp)
target_link_libraries(flight_core_c PRIVATE flight_core)

enable_testing()
add_executable(flight_core_tests flight_core/tests/test_flight_core.cpp)
target_link_libraries(flight_core_tests PRIVATE flight_core)
add_test(NAME flight_core_tests COMMAND flight_core_tests)

if(BUILD_EXTENSION)
  FetchContent_Declare(godot-cpp GIT_REPOSITORY https://github.com/godotengine/godot-cpp.git GIT_TAG godot-4.5-stable GIT_SHALLOW TRUE)
  set(GODOTCPP_TARGET template_release CACHE STRING "")
  set(GODOTCPP_DISABLE_EXCEPTIONS OFF CACHE BOOL "" FORCE)  # aircraft files are checked with exceptions
  FetchContent_MakeAvailable(godot-cpp)
  add_library(flight_extension SHARED extension/flight_simulator.cpp extension/register_types.cpp)
  target_link_libraries(flight_extension PRIVATE flight_core godot::cpp)
  set_target_properties(flight_extension PROPERTIES LIBRARY_OUTPUT_DIRECTORY ${CMAKE_SOURCE_DIR}/game/bin OUTPUT_NAME flight_extension)
endif()
