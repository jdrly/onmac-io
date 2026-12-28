# CMakeLists.q1mtl.cmake - Native Metal renderer (q1mtl) build rules for ezQuake.
# License: GPL-2.0-or-later

set(Q1MTL_DIR "${SOURCE_DIR}/q1mtl")
set(Q1MTL_SHADER_DIR "${Q1MTL_DIR}/shaders")
set(Q1MTL_PREFIX_MAP "-ffile-prefix-map=${PROJECT_SOURCE_DIR}/=")

set(q1mtl_headers
        ${Q1MTL_DIR}/q1mtl_gltypes.h
        ${Q1MTL_DIR}/q1mtl_shared.h
        ${Q1MTL_DIR}/mtl_shaders.h
        ${Q1MTL_DIR}/mtl_common.h
        ${Q1MTL_DIR}/mtl_local.h
)

set(q1mtl_common_c_sources
        ${Q1MTL_DIR}/mtl_common.c
        ${Q1MTL_DIR}/mtl_shaders.c
)

if(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    set(q1mtl_objc_sources
            ${Q1MTL_DIR}/mtl_main.m
            ${Q1MTL_DIR}/mtl_device.m
            ${Q1MTL_DIR}/mtl_present.m
            ${Q1MTL_DIR}/mtl_sdl.m
            ${Q1MTL_DIR}/mtl_buffers.m
            ${Q1MTL_DIR}/mtl_texture.m
            ${Q1MTL_DIR}/mtl_texture_arrays.m
            ${Q1MTL_DIR}/mtl_lightmaps.m
            ${Q1MTL_DIR}/mtl_state.m
            ${Q1MTL_DIR}/mtl_pipeline.m
            ${Q1MTL_DIR}/mtl_world.m
            ${Q1MTL_DIR}/mtl_aliasmodel.m
            ${Q1MTL_DIR}/mtl_md3.m
            ${Q1MTL_DIR}/mtl_sprite3d.m
            ${Q1MTL_DIR}/mtl_draw.m
            ${Q1MTL_DIR}/mtl_framebuffer.m
            ${Q1MTL_DIR}/mtl_post.m
            ${Q1MTL_DIR}/mtl_misc.m
    )
    set(q1mtl_sources ${q1mtl_objc_sources} ${q1mtl_common_c_sources})

    set_source_files_properties(${q1mtl_objc_sources} PROPERTIES
            COMPILE_OPTIONS "-std=gnu11;-fobjc-arc;-Wall;-Wextra;-Werror;${Q1MTL_PREFIX_MAP}"
    )
    set_source_files_properties(${q1mtl_common_c_sources} PROPERTIES
            COMPILE_OPTIONS "-std=gnu11;-Wall;-Wextra;-Werror;${Q1MTL_PREFIX_MAP}"
    )

    find_library(FRAMEWORK_METAL Metal REQUIRED)
    find_library(FRAMEWORK_QUARTZCORE QuartzCore REQUIRED)
    find_library(FRAMEWORK_COREVIDEO CoreVideo REQUIRED)
    find_library(FRAMEWORK_COREGRAPHICS CoreGraphics REQUIRED)
    find_library(FRAMEWORK_FOUNDATION Foundation REQUIRED)

    target_link_libraries(ezquake PRIVATE
            ${FRAMEWORK_METAL}
            ${FRAMEWORK_QUARTZCORE}
            ${FRAMEWORK_COREVIDEO}
            ${FRAMEWORK_COREGRAPHICS}
    )

    set(Q1MTL_SHADER_OBJ_DIR "${CMAKE_BINARY_DIR}/q1mtl_shaders")
    set(Q1MTL_METALLIB "${CMAKE_BINARY_DIR}/q1mtl.metallib")
    set(Q1MTL_SHADER_COMMON_DEPS
            ${Q1MTL_DIR}/q1mtl_shared.h
            ${Q1MTL_SHADER_DIR}/q1_common.h
    )
    set(Q1MTL_SHADER_NAMES
            world
            alias
            sprite
            hud
            simple
            outline
            fxaa
            post
            lighting
    )
    set(Q1MTL_SHADER_AIRS "")

    foreach(shader_name IN LISTS Q1MTL_SHADER_NAMES)
        set(shader_src "${Q1MTL_SHADER_DIR}/${shader_name}.metal")
        set(shader_air "${Q1MTL_SHADER_OBJ_DIR}/${shader_name}.air")
        set(shader_deps ${shader_src} ${Q1MTL_SHADER_COMMON_DEPS})
        if(shader_name STREQUAL "post")
            list(APPEND shader_deps "${Q1MTL_SHADER_DIR}/fxaa.metal")
        endif()

        add_custom_command(
                OUTPUT "${shader_air}"
                COMMAND "${CMAKE_COMMAND}" -E make_directory "${Q1MTL_SHADER_OBJ_DIR}"
                COMMAND xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror
                        "-I${Q1MTL_DIR}" "-I${Q1MTL_SHADER_DIR}"
                        -c "${shader_src}" -o "${shader_air}"
                DEPENDS ${shader_deps}
                COMMENT "METAL ${shader_name}.metal -> ${shader_name}.air"
                VERBATIM
        )
        list(APPEND Q1MTL_SHADER_AIRS "${shader_air}")
    endforeach()

    add_custom_command(
            OUTPUT "${Q1MTL_METALLIB}"
            COMMAND xcrun -sdk macosx metallib ${Q1MTL_SHADER_AIRS} -o "${Q1MTL_METALLIB}"
            DEPENDS ${Q1MTL_SHADER_AIRS}
            COMMENT "METALLIB q1mtl.metallib"
            VERBATIM
    )

    add_custom_target(q1mtl_metallib ALL DEPENDS "${Q1MTL_METALLIB}")
    add_dependencies(ezquake q1mtl_metallib)

    add_custom_command(TARGET ezquake POST_BUILD
            COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_BUNDLE_CONTENT_DIR:ezquake>/Resources"
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different
                    "${Q1MTL_METALLIB}"
                    "$<TARGET_BUNDLE_CONTENT_DIR:ezquake>/Resources/q1mtl.metallib"
            VERBATIM
    )

    add_executable(q1mtlshadercheck
            ${Q1MTL_DIR}/tools/q1mtlshadercheck.m
            ${Q1MTL_DIR}/mtl_shaders.c
    )
    set_target_properties(q1mtlshadercheck PROPERTIES
            RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
    )
    target_include_directories(q1mtlshadercheck PRIVATE ${Q1MTL_DIR})
    target_compile_options(q1mtlshadercheck PRIVATE
            -std=gnu11 -Wall -Wextra -Werror ${Q1MTL_PREFIX_MAP}
    )
    set_source_files_properties(${Q1MTL_DIR}/tools/q1mtlshadercheck.m PROPERTIES
            COMPILE_OPTIONS "-fobjc-arc"
    )
    target_link_libraries(q1mtlshadercheck PRIVATE
            ${FRAMEWORK_METAL}
            ${FRAMEWORK_FOUNDATION}
    )
    add_dependencies(q1mtlshadercheck q1mtl_metallib)
else()
    set(q1mtl_sources
            ${Q1MTL_DIR}/mtl_null.c
            ${q1mtl_common_c_sources}
    )
    set_source_files_properties(${q1mtl_sources} PROPERTIES
            COMPILE_OPTIONS "-std=gnu11;-Wall;-Wextra;-Werror;${Q1MTL_PREFIX_MAP}"
    )
endif()

add_executable(mkq1fixture
        ${Q1MTL_DIR}/tools/mkq1fixture.c
)
set_target_properties(mkq1fixture PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
)
target_compile_options(mkq1fixture PRIVATE
        -std=c99 -Wall -Wextra -Werror ${Q1MTL_PREFIX_MAP}
)
target_link_libraries(mkq1fixture PRIVATE ${MATH})

add_executable(pngcheck
        ${Q1MTL_DIR}/tools/pngcheck.c
)
set_target_properties(pngcheck PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
)
target_compile_options(pngcheck PRIVATE
        -std=c99 -Wall -Wextra -Werror ${Q1MTL_PREFIX_MAP}
)
target_link_libraries(pngcheck PRIVATE Dep::zlib ${MATH})

target_sources(ezquake PRIVATE
        ${q1mtl_sources}
        ${q1mtl_headers}
)

target_include_directories(ezquake PRIVATE
        ${SOURCE_DIR}
        ${Q1MTL_DIR}
)

source_group(TREE ${SOURCE_DIR} PREFIX "Source Files/q1mtl" FILES ${q1mtl_sources})
source_group(TREE ${SOURCE_DIR} PREFIX "Header Files/q1mtl" FILES ${q1mtl_headers})
