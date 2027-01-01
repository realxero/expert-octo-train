cmake_minimum_required(VERSION 3.24)
project(lfr_voice LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# the rules, without Windows, the game or a voice model
find_package(Threads REQUIRED)
add_executable(voice_test tests/voice_test.cpp)
target_link_libraries(voice_test PRIVATE Threads::Threads)
enable_testing()
add_test(NAME voice COMMAND voice_test "${CMAKE_CURRENT_SOURCE_DIR}/words.txt")
if(MSVC)
    target_compile_options(voice_test PRIVATE /utf-8)
endif()

if(WIN32)
    # for the finished files, which tools/build-plugin.py makes
    set(VISE_SDK "" CACHE PATH "VISE's sdk folder")
    add_executable(voice_host_test tests/host_test.cpp)
    target_include_directories(voice_host_test PRIVATE "${VISE_SDK}/include")
    target_compile_definitions(voice_host_test PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
endif()
