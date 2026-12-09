# Configure tests (headless core tests only require sonar_core_dep)
test_env = ['GSETTINGS_SCHEMA_DIR=' + join_paths(meson.project_build_root(), 'data')]

import_export_test = executable('test-import-export',
  ['test_import_export.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Import/Export', import_export_test, env: test_env)

mock_server_test = executable('test-mock-server',
  ['test_mock_server.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Mock Server', mock_server_test, env: test_env)

security_test = executable('test-security',
  ['test_security.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Security', security_test, env: test_env)

signature_test = executable('test-signature-validation',
  ['test_signature_validation.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Signature Validation', signature_test, env: test_env)

phase1_test = executable('test-core-phase1',
  ['test_core_phase1.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Phase 1 Core', phase1_test, env: test_env)

phase2_test = executable('test-phase2-workbench',
  ['test_phase2_workbench.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Phase 2 Workbench', phase2_test, env: test_env)

phase4_test = executable('test-phase4-tunnels',
  ['test_phase4_tunnels.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Phase 4 Tunnels', phase4_test, env: test_env)

phase5_test = executable('test-phase5-automation',
  ['test_phase5_automation.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Phase 5 Automation', phase5_test, env: test_env)

phase6_test = executable('test-phase6-privacy-protocols',
  ['test_phase6_privacy_protocols.vala'],
  dependencies: [sonar_core_dep],
  vala_args: vala_args,
)
test('Phase 6 Privacy Protocols', phase6_test, env: test_env)
