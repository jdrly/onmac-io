# SPDX-License-Identifier: GPL-3.0-or-later

q4m_xcrun = find_program('xcrun', required: true)
q4m_metal_args = [
  '-sdk', 'macosx', 'metal',
  '-std=metal3.1',
  '-fpreserve-invariance',
  '-O2',
  '-Werror',
  '-I', meson.current_source_dir(),
]

q4m_shader_sources = [
  'q4m_gui',
  'q4m_ambient',
  'q4m_interaction',
  'q4m_shadow',
  'q4m_fog',
  'q4m_blendlight',
  'q4m_softparticle',
  'q4m_material',
  'q4m_post',
  'q4m_debug',
  'q4m_playervis',
]

q4m_air_targets = []
foreach src : q4m_shader_sources
  q4m_air_targets += custom_target(
    src + '.air',
    input: src + '.metal',
    output: src + '.air',
    depend_files: files('q4m_common.h'),
    command: [q4m_xcrun, q4m_metal_args, '-c', '@INPUT@', '-o', '@OUTPUT@'],
  )
endforeach

q4m_metallib = custom_target(
  'q4mtl.metallib',
  input: q4m_air_targets,
  output: 'q4mtl.metallib',
  command: [q4m_xcrun, '-sdk', 'macosx', 'metallib', '@INPUT@', '-o', '@OUTPUT@'],
  build_by_default: true,
  install: true,
  install_dir: install_root_dir,
)
