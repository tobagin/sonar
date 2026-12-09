# Headless core library (no GTK/UI dependencies)
core_sources = [
  'models/Models.vala',
  'models/RequestTemplate.vala',
  'models/RequestStorage.vala',
  'models/SignatureProfile.vala',
  'models/MockRule.vala',
  'models/TunnelProfile.vala',
  'models/ForwardingModels.vala',
  'models/RequestCollection.vala',
  'models/ProtocolModels.vala',
  'managers/MockManager.vala',
  'managers/RateLimiter.vala',
  'managers/SecurityManager.vala',
  'managers/SignatureProfileManager.vala',
  'managers/Server.vala',
  'managers/CollectionManager.vala',
  'managers/NotificationManager.vala',
  'managers/TunnelProvider.vala',
  'managers/NgrokProvider.vala',
  'managers/CloudflaredProvider.vala',
  'managers/TailscaleDaemon.vala',
  'managers/TailscaleProvider.vala',
  'managers/LocalProvider.vala',
  'managers/Tunnel.vala',
  'managers/McpServer.vala',
  'managers/McpHttpServer.vala',
  'managers/McpToolsHelper.vala',
  'managers/McpDiffHelper.vala',
  'managers/McpTunnelHelper.vala',
  'managers/ForwardingManager.vala',
  'utils/ExportUtils.vala',
  'utils/ImportUtils.vala',
  'utils/LandingPage.vala',
  'utils/MockTemplateEngine.vala',
  'utils/PayloadDecoder.vala',
  'utils/PrivacyRedactor.vala',
  'utils/ProviderDetector.vala',
  'utils/RequestIndex.vala',
  'utils/RequestSanitizer.vala',
  'utils/SchemaAnalyzer.vala',
  'utils/CodeGenerator.vala',
  'utils/SignatureValidator.vala',
  'utils/TemplateVariables.vala',
  'utils/ValidationUtils.vala',
]

# UI library (GTK4 / Libadwaita / GtkSourceView)
ui_sources = [
  'MainWindow.vala',
  'components/ComparisonManager.vala',
  'components/FilterManager.vala',
  'components/ForwardingResultsTab.vala',
  'components/HistoryView.vala',
  'components/JsonTreeView.vala',
  'components/ProtocolStreamTab.vala',
  'components/RequestInspector.vala',
  'components/SchemaCodegenTab.vala',
  'components/TagsCollectionBar.vala',
  'components/TunnelController.vala',
  'managers/TrayManager.vala',
  'managers/TrayMenu.vala',
  'utils/RequestRow.vala',
  'utils/SourceViewHelper.vala',
  'utils/ThemeManager.vala',
  'dialogs/BulkReplayDialog.vala',
  'dialogs/AboutDialogHelper.vala',
  'dialogs/PreferencesDialog.vala',
  'dialogs/PreferencesMcpHelper.vala',
  'dialogs/PreferencesDesktopHelper.vala',
  'dialogs/PreferencesTunnelHelper.vala',
  'dialogs/PreferencesForwardingHelper.vala',
  'dialogs/ForwardRuleDialog.vala',
  'dialogs/CollectionDialog.vala',
  'dialogs/TunnelProfileDialog.vala',
  'dialogs/NgrokConfigDialog.vala',
  'dialogs/TailscaleConfigDialog.vala',
  'dialogs/MockResponseDialog.vala',
  'dialogs/RequestComposerDialog.vala',
  'dialogs/ShortcutsDialog.vala',
  'dialogs/StatisticsDialog.vala',
  'dialogs/ExportDialog.vala',
  'dialogs/TemplatesDialog.vala',
  'dialogs/ForwardUrlDialog.vala',
  'dialogs/SignatureProfileDialog.vala',
  'dialogs/SignatureVerifierDialog.vala',
]

# Application entry point
app_sources = [
  'Application.vala',
]

core_deps = [
  gio_dep,
  json_glib_dep,
  libsoup_dep,
  gee_dep,
  libsecret_dep,
  math_dep,
]

ui_deps = [
  gtk_dep,
  adw_dep,
  gtksource_dep,
  gdk_pixbuf_dep,
]

libsonar_core = static_library('sonar-core',
  core_sources,
  config_vala,
  dependencies: core_deps,
  vala_args: vala_args,
  c_args: c_args,
)

sonar_core_dep = declare_dependency(
  link_with: libsonar_core,
  dependencies: core_deps,
  include_directories: include_directories('.'),
)

libsonar_ui = static_library('sonar-ui',
  ui_sources,
  ui_resources,
  dependencies: [sonar_core_dep] + ui_deps,
  vala_args: vala_args,
  c_args: c_args,
)

sonar_ui_dep = declare_dependency(
  link_with: libsonar_ui,
  dependencies: [sonar_core_dep] + ui_deps,
  include_directories: include_directories('.'),
)

sonar_exe = executable(meson.project_name(),
  app_sources,
  ui_resources,
  dependencies: [sonar_ui_dep],
  install: true,
  vala_args: vala_args,
  c_args: c_args,
)
