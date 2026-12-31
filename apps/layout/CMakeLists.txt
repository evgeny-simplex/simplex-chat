cmake_minimum_required(VERSION 3.18)
project(simplex_layout C CXX)

option(SIMPLEX_LAYOUT_TESTS "test programs" ON)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 11)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

add_compile_options(-O2 -ffunction-sections -fdata-sections)
if(APPLE)
  add_link_options(-Wl,-dead_strip)
else()
  add_link_options(-Wl,--gc-sections)
endif()

add_library(simplex_layout-objects OBJECT src/simplex_layout.c src/layout.c src/solver-kiwi.cpp)
target_include_directories(simplex_layout-objects PUBLIC include PRIVATE src kiwi)

add_library(simplex_layout STATIC $<TARGET_OBJECTS:simplex_layout-objects>)
target_include_directories(simplex_layout PUBLIC include)

add_library(simplex_layout-shared SHARED $<TARGET_OBJECTS:simplex_layout-objects>)
set_target_properties(simplex_layout-shared PROPERTIES OUTPUT_NAME simplex_layout LINKER_LANGUAGE CXX)

if(NOT WIN32)
  target_link_libraries(simplex_layout PUBLIC m)
  target_link_libraries(simplex_layout-shared PRIVATE m)
endif()

if(SIMPLEX_LAYOUT_TESTS)
  foreach(test records conform api)
    add_executable(simplex_layout-${test} tests/${test}.c)
    target_include_directories(simplex_layout-${test} PRIVATE src)
    target_link_libraries(simplex_layout-${test} simplex_layout)
    set_target_properties(simplex_layout-${test} PROPERTIES LINKER_LANGUAGE CXX)
  endforeach()
endif()
