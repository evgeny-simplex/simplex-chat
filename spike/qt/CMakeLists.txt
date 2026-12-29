cmake_minimum_required(VERSION 3.21)
project(simplex_qt_spike C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(SIMPLEX_LAYOUT_TESTS OFF CACHE BOOL "" FORCE)

set(SPIKE ${CMAKE_CURRENT_SOURCE_DIR}/..)
add_subdirectory(${SPIKE}/../apps/layout simplex_layout)

find_package(Threads REQUIRED)
find_package(Qt6 REQUIRED COMPONENTS Gui Qml Quick)

add_executable(simplex_qt_spike mount.cpp ${SPIKE}/stream/stream.c ${SPIKE}/gen/gen.c ${SPIKE}/gen/pin.c)
target_include_directories(simplex_qt_spike PRIVATE ${SPIKE}/stream ${SPIKE}/gen)
target_compile_options(simplex_qt_spike PRIVATE -O2 -Wall -Wextra)
target_link_libraries(simplex_qt_spike PRIVATE simplex_layout Qt6::Gui Qt6::Qml Qt6::Quick Threads::Threads)
if(WIN32)
  target_link_libraries(simplex_qt_spike PRIVATE psapi)
endif()
