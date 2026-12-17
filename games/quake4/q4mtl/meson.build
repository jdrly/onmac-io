# SPDX-License-Identifier: GPL-3.0-or-later
# Native Metal 3 renderer module (renderer-mtl_<arch>) for openQ4.

renderer_mtl_sources = renderer_mtl_shared_sources + files(
  'q4m_module.cpp',
  'q4m_backend.cpp',
  'q4m_cmdlist.cpp',
  'q4m_state.cpp',
  'q4m_frontend_glue.cpp',
  'q4m_glcompat.cpp',
  'q4m_glimp.cpp',
  'q4m_hooks.cpp',
  'q4m_image.cpp',
  'q4m_interaction.cpp',
  'q4m_programs.cpp',
  'q4m_testscene.cpp',
  'q4m_variants.cpp',
)

renderer_mtl_defines = [
  '-DOPENQ4_RENDERER_MODULE',
  '-DOPENQ4_RENDERER_MTL_MODULE',
  '-DOPENQ4_RENDERER_NONGL_MODULE',
  '-DOPENQ4_RENDERER_BACKEND_NAME="metal"',
  '-DOPENQ4_RENDERER_BACKEND_DESC="openQ4 native Metal 3 renderer module"',
]

renderer_mtl_module_args = engine_cpp_args + renderer_mtl_defines
renderer_mtl_objcpp_args = engine_objcpp_args + renderer_mtl_defines + ['-fobjc-arc']

if q4m_backend == 'null'
  renderer_mtl_sources += files('q4m_null.cpp')
  renderer_mtl_module_args += ['-DQ4M_BACKEND_NULL=1']
  renderer_mtl_objcpp_args += ['-DQ4M_BACKEND_NULL=1']
elif host_system == 'darwin'
  renderer_mtl_sources += files(
    'q4m_device.mm',
    'q4m_buffers.mm',
    'q4m_texture.mm',
    'q4m_pipeline.mm',
    'q4m_rendertarget.mm',
    'q4m_post.mm',
    'q4m_encode.mm',
    'q4m_present.mm',
  )
else
  error('q4m_backend=metal requires macOS (darwin); use -Dq4m_backend=null on Linux.')
endif

renderer_mtl_c_args = engine_c_args
renderer_mtl_link_args = []
renderer_mtl_link_depends = []
renderer_mtl_deps = [dependency('threads', required: true)]

if host_system == 'linux'
  if cpp.has_argument('-fno-semantic-interposition')
    renderer_mtl_module_args += ['-fno-semantic-interposition']
  endif
  if cc.has_argument('-fno-semantic-interposition')
    renderer_mtl_c_args += ['-fno-semantic-interposition']
  endif
  renderer_mtl_deps += [
    cc.find_library('dl', required: false),
    cc.find_library('m', required: false),
  ]
  renderer_mtl_link_args += linux_module_link_hardening_args
  if cpp.has_link_argument('-Wl,-z,defs')
    renderer_mtl_link_args += '-Wl,-z,defs'
  endif
  renderer_mtl_link_args += '-Wl,--version-script=' + renderer_mtl_export_map[0].full_path()
  renderer_mtl_link_depends += renderer_mtl_export_map
elif host_system == 'darwin'
  renderer_mtl_link_args += [
    '-Wl,-exported_symbols_list,' + renderer_mtl_export_map[0].full_path(),
    '-Wl,-dead_strip',
    '-Wl,-headerpad_max_install_names',
    '-Wl,-install_name,@loader_path/' + renderer_mtl_binary_name + '.dylib',
  ]
  renderer_mtl_link_depends += renderer_mtl_export_map
  renderer_mtl_deps += [
    dependency(
      'appleframeworks',
      modules: ['Metal', 'MetalFX', 'QuartzCore', 'Foundation', 'CoreGraphics', 'CoreVideo'],
      required: true,
    ),
  ]
endif

if host_system == 'darwin'
  subdir('shaders')
  renderer_mtl_module_target = shared_library(
    renderer_mtl_binary_name,
    renderer_mtl_sources,
    include_directories: engine_include_dirs,
    cpp_args: renderer_mtl_module_args,
    objcpp_args: renderer_mtl_objcpp_args,
    c_args: renderer_mtl_c_args,
    cpp_pch: game_module_pch_headers,
    link_with: [renderer_idlib_library, imagetools_library, render_geo_library],
    dependencies: renderer_mtl_deps,
    link_args: renderer_mtl_link_args,
    link_depends: renderer_mtl_link_depends,
    gnu_symbol_visibility: 'hidden',
    name_prefix: '',
    name_suffix: 'dylib',
    install: true,
    install_dir: install_root_dir,
  )
else
  renderer_mtl_module_target = shared_module(
    renderer_mtl_binary_name,
    renderer_mtl_sources,
    include_directories: engine_include_dirs,
    cpp_args: renderer_mtl_module_args,
    c_args: renderer_mtl_c_args,
    cpp_pch: game_module_pch_headers,
    link_with: [renderer_idlib_library, imagetools_library, render_geo_library],
    dependencies: renderer_mtl_deps,
    link_args: renderer_mtl_link_args,
    link_depends: renderer_mtl_link_depends,
    gnu_symbol_visibility: 'hidden',
    name_prefix: '',
    install: true,
    install_dir: install_root_dir,
  )
endif
