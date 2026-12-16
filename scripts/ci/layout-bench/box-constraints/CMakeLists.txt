cmake_minimum_required(VERSION 3.20)
project(box_constraints C)

set(LB_OPT "-O2" CACHE STRING "optimization flag for GCC and Clang")
option(LB_PROBES "shared library for the size measure" OFF)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

include(CheckIPOSupported)
check_ipo_supported(RESULT LB_IPO OUTPUT LB_IPO_ERROR LANGUAGES C)
message(STATUS "interprocedural optimization: ${LB_IPO} ${LB_IPO_ERROR}")
set(CMAKE_INTERPROCEDURAL_OPTIMIZATION ${LB_IPO})

if(NOT MSVC)
  add_compile_options(${LB_OPT} -ffunction-sections -fdata-sections)
  if(APPLE)
    add_link_options(-Wl,-dead_strip)
  else()
    add_link_options(-Wl,--gc-sections)
  endif()
endif()

add_library(boxlayout STATIC layout.c)
target_include_directories(boxlayout PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
if(NOT MSVC)
  target_link_libraries(boxlayout PUBLIC m)
endif()

add_executable(box-constraints-bench bench.c)
target_link_libraries(box-constraints-bench boxlayout)

if(LB_PROBES)
  add_library(box-constraints-probe SHARED probe.c)
  target_link_libraries(box-constraints-probe boxlayout)
endif()
