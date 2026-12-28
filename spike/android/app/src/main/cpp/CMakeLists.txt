cmake_minimum_required(VERSION 3.18)
project(spike C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(SIMPLEX_LAYOUT_TESTS OFF CACHE BOOL "" FORCE)

set(SPIKE ${CMAKE_CURRENT_SOURCE_DIR}/../../../../..)
add_subdirectory(${SPIKE}/../apps/layout simplex_layout)

add_library(simplex_gen_hs SHARED IMPORTED)
set_target_properties(simplex_gen_hs PROPERTIES IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/libs/${ANDROID_ABI}/libsimplex_gen_hs.so)

add_library(spike SHARED native.c ${SPIKE}/gen/gen.c)
target_include_directories(spike PRIVATE ${SPIKE}/stream ${SPIKE}/gen)
target_compile_options(spike PRIVATE -O2 -Wall -Wextra)
target_link_libraries(spike simplex_layout simplex_gen_hs log)
set_target_properties(spike PROPERTIES LINKER_LANGUAGE CXX)
