q2m_metal_deps = dependency('appleframeworks', modules: ['Foundation', 'Metal'])
q2m_smoke_deps = dependency('appleframeworks', modules: ['Foundation', 'Metal', 'QuartzCore', 'CoreVideo', 'CoreGraphics'])

q2mshadercheck = executable('q2mshadercheck',
  files('q2mshadercheck.m', '../q2m_variants.c'),
  include_directories: include_directories('..'),
  dependencies: q2m_metal_deps,
  c_args: ['-Wall', '-Wextra', '-Werror'],
  objc_args: ['-fobjc-arc', '-Wall', '-Wextra', '-Werror'],
  link_depends: q2m_metallib,
  build_by_default: true,
)

q2m_smoke = executable('q2m_smoke',
  files(
    'q2m_smoke.m',
    '../q2m_device.m',
    '../q2m_encode.m',
    '../q2m_pipeline.m',
    '../q2m_present.m',
    '../q2m_resources.m',
    '../q2m_cmdlist.c',
    '../q2m_variants.c',
  ),
  include_directories: include_directories('..'),
  dependencies: q2m_smoke_deps,
  c_args: ['-Wall', '-Wextra', '-Werror'],
  objc_args: ['-fobjc-arc', '-Wall', '-Wextra', '-Werror'],
  link_depends: q2m_metallib,
  build_by_default: true,
)
