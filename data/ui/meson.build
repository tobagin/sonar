# Blueprint compiler
blueprint_compiler = find_program('blueprint-compiler', required: true)

# Compile blueprints
blueprints = []

# Compile main_window.blp
main_window_ui = custom_target(
  'main_window.ui',
  input: files('main_window.blp'),
  output: 'main_window.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += main_window_ui

# Compile request_row.blp
request_row_ui = custom_target(
  'request_row.ui',
  input: files('request_row.blp'),
  output: 'request_row.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += request_row_ui

# Compile preferences.blp
preferences_ui = custom_target(
  'preferences.ui',
  input: files('preferences.blp'),
  output: 'preferences.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += preferences_ui

# Compile shortcuts_dialog.blp
shortcuts_dialog_ui = custom_target(
  'shortcuts_dialog.ui',
  input: files('shortcuts_dialog.blp'),
  output: 'shortcuts_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += shortcuts_dialog_ui

# Compile statistics_dialog.blp
statistics_dialog_ui = custom_target(
  'statistics_dialog.ui',
  input: files('statistics_dialog.blp'),
  output: 'statistics_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += statistics_dialog_ui

# Compile mock_response_dialog.blp
mock_response_dialog_ui = custom_target(
  'mock_response_dialog.ui',
  input: files('mock_response_dialog.blp'),
  output: 'mock_response_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += mock_response_dialog_ui

# Compile export_dialog.blp
export_dialog_ui = custom_target(
  'export_dialog.ui',
  input: files('export_dialog.blp'),
  output: 'export_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += export_dialog_ui

# Compile templates_dialog.blp
templates_dialog_ui = custom_target(
  'templates_dialog.ui',
  input: files('templates_dialog.blp'),
  output: 'templates_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += templates_dialog_ui

# Compile signature_verifier_dialog.blp
signature_verifier_dialog_ui = custom_target(
  'signature_verifier_dialog.ui',
  input: files('signature_verifier_dialog.blp'),
  output: 'signature_verifier_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += signature_verifier_dialog_ui

# Compile signature_profile_dialog.blp
signature_profile_dialog_ui = custom_target(
  'signature_profile_dialog.ui',
  input: files('signature_profile_dialog.blp'),
  output: 'signature_profile_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += signature_profile_dialog_ui

# Compile forward_url_dialog.blp
forward_url_dialog_ui = custom_target(
  'forward_url_dialog.ui',
  input: files('forward_url_dialog.blp'),
  output: 'forward_url_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += forward_url_dialog_ui

# Compile forward_rule_dialog.blp
forward_rule_dialog_ui = custom_target(
  'forward_rule_dialog.ui',
  input: files('forward_rule_dialog.blp'),
  output: 'forward_rule_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += forward_rule_dialog_ui

# Compile collection_dialog.blp
collection_dialog_ui = custom_target(
  'collection_dialog.ui',
  input: files('collection_dialog.blp'),
  output: 'collection_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += collection_dialog_ui

# Compile tunnel_profile_dialog.blp
tunnel_profile_dialog_ui = custom_target(
  'tunnel_profile_dialog.ui',
  input: files('tunnel_profile_dialog.blp'),
  output: 'tunnel_profile_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += tunnel_profile_dialog_ui

# Compile ngrok_config_dialog.blp
ngrok_config_dialog_ui = custom_target(
  'ngrok_config_dialog.ui',
  input: files('ngrok_config_dialog.blp'),
  output: 'ngrok_config_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += ngrok_config_dialog_ui

# Compile tailscale_config_dialog.blp
tailscale_config_dialog_ui = custom_target(
  'tailscale_config_dialog.ui',
  input: files('tailscale_config_dialog.blp'),
  output: 'tailscale_config_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += tailscale_config_dialog_ui

# Compile request_inspector.blp
request_inspector_ui = custom_target(
  'request_inspector.ui',
  input: files('request_inspector.blp'),
  output: 'request_inspector.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += request_inspector_ui

# Compile request_composer_dialog.blp
request_composer_dialog_ui = custom_target(
  'request_composer_dialog.ui',
  input: files('request_composer_dialog.blp'),
  output: 'request_composer_dialog.ui',
  command: [
    blueprint_compiler,
    'compile',
    '--output', '@OUTPUT@',
    '@INPUT@'
  ]
)
blueprints += request_composer_dialog_ui

# Get configuration data from parent
conf_data = get_variable('conf_data')

# Generate GResource XML from template  
gresource_xml = configure_file(
  input: 'sonar.gresource.xml.in',
  output: 'sonar.gresource.xml',
  configuration: conf_data
)

# Create GResource
ui_resources = gnome.compile_resources(
  'sonar-resources',
  gresource_xml,
  source_dir: meson.current_source_dir(),
  dependencies: blueprints,
)

# Make ui_resources available to parent
set_variable('ui_resources', ui_resources)