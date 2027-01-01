project('ferro-capture-linux', version: '0.4.2', meson_version: '>= 0.60')

install_data(
  'ferro_capture_gtk4.py',
  'ferro_capture_state.py',
  'ferro_capture_v04.py',
  'ferro_capture_cli.py',
  'storage_providers.py',
  'hotkeys_and_tray.py',
  install_dir: get_option('bindir'),
  install_mode: 'rwxr-xr-x',
)

install_data(
  'README.md',
  install_dir: get_option('datadir') / 'doc' / 'ferro-capture',
)
