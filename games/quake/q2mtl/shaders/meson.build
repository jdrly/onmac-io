xcrun = find_program('xcrun')
metal_args = ['-sdk', 'macosx', 'metal', '-std=metal3.1', '-O2', '-Werror', '-I', meson.current_source_dir()]

q2m_air = []
foreach src : ['q2m_world', 'q2m_util']
  q2m_air += custom_target(src + '.air',
    input: src + '.metal',
    output: src + '.air',
    depend_files: files('q2m_common.h'),
    command: [xcrun, metal_args, '-c', '@INPUT@', '-o', '@OUTPUT@'],
  )
endforeach

q2m_metallib = custom_target('q2pro.metallib',
  input: q2m_air,
  output: 'q2pro.metallib',
  command: [xcrun, '-sdk', 'macosx', 'metallib', '@INPUT@', '-o', '@OUTPUT@'],
  build_by_default: true,
)
