cmake_minimum_required(VERSION 3.20)
project(BIStranslate VERSION 1.12.1)

# Set C++ standard
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Set output directory
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)

# Create the BIStranslate DLL
add_library(BIStranslate SHARED
    src/dllmain.cpp
    src/lua_interface.cpp
    src/translator_core.cpp
    src/volc_mt.cpp
    src/logging.cpp
    src/utils.cpp
    src/BIStranslate.def
)

# Include directories
target_include_directories(BIStranslate PRIVATE
    include
    third_party
)

# MinHook library setup - Force 32-bit for WoW compatibility
set(MINHOOK_LIB "${CMAKE_CURRENT_SOURCE_DIR}/third_party/MinHook.x86.lib")

# Link libraries - adding winhttp for translation functionality
target_link_libraries(BIStranslate PRIVATE
    kernel32
    user32
    shell32
    winhttp
)

# Add MinHook if available
if(EXISTS ${MINHOOK_LIB})
    target_link_libraries(BIStranslate PRIVATE ${MINHOOK_LIB})
    message(STATUS "Using MinHook library: ${MINHOOK_LIB}")
    add_compile_definitions(MINHOOK_AVAILABLE)
else()
    message(WARNING "MinHook library not found: ${MINHOOK_LIB}")
    message(WARNING "Download from: https://github.com/TsudaKageyu/minhook/releases")
endif()

# Compiler-specific settings
if(MSVC)
    # Set static runtime library for release builds so the DLL does not need
    # the VC++ redistributable on player machines.
    set_property(TARGET BIStranslate PROPERTY
        MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

    # Additional MSVC settings
    target_compile_options(BIStranslate PRIVATE
        /W4
        /permissive-
    )

    # Enable larger object files for complex translation logic
    target_compile_options(BIStranslate PRIVATE /bigobj)
endif()

# Debug configurations
set_target_properties(BIStranslate PROPERTIES
    DEBUG_POSTFIX "_d"
)

# Install rules
install(TARGETS BIStranslate
    RUNTIME DESTINATION bin
    LIBRARY DESTINATION lib
)