# Implementation Tasks: Sonar v3.0 Workbench

All `.vala` files MUST use PascalCase naming matching their primary class and stay `<= 500` lines per `openspec/specs/vala-naming/spec.md` and `openspec/project.md`.

## 0. Platform & Dependency Modernization

- [x] 0.1 Bump `meson.build` dependency floors to GNOME 51 SDK baseline (`gtk4 >= 4.16`, `libadwaita-1 >= 1.8`, `gio-2.0 >= 2.84`, `--target-glib=2.84`, `json-glib-1.0 >= 1.8`, `libsoup-3.0 >= 3.4`, `gee-0.8 >= 0.20`, `libsecret-1 >= 0.21`, `gtksourceview-5 >= 5.12`)
- [x] 0.2 Split `src/meson.build` into headless `libsonar-core` (non-GTK models, managers, core utils) and `libsonar-ui` (GTK4/Libadwaita/GtkSourceView widgets, components, dialogs)
- [x] 0.3 Replace deprecated `appstream-util` with `appstreamcli validate --no-net` in `data/meson.build`
- [x] 0.4 Bundle `cloudflared` (`2026.12.0` x86_64/aarch64) alongside `ngrok` (`3.39.13`) in `packaging/io.github.tobagin.sonar.yml` and `packaging/io.github.tobagin.sonar.devel.yml`
- [x] 0.5 Migrate `src/dialogs/MockResponseDialog.vala` and `data/ui/mock_response_dialog.blp` from `Adw.Window` to `Adw.Dialog`
- [x] 0.6 Wire `tests/test_security.vala` and `tests/test_signature_validation.vala` into `tests/meson.build`, fix stale test signatures and compiler warnings across `src/` and `tests/`
- [x] 0.7 Add `.github/workflows/ci.yml` running Meson configure, compile, and tests in GNOME 51 SDK container, and update `openspec/project.md` to reflect GNOME 51, `libsonar-core`/`libsonar-ui`, and `sonar-cli`
- [x] 0.8 Verify Phase 0 build and full `meson test` suite inside `org.gnome.Sdk//51` (`--share=network`) with zero Vala compiler warnings

## 1. Core Completion & Component Modularization

- [x] 1.1 Refactor `src/components/FilterManager.vala`, `HistoryView.vala`, `ComparisonManager.vala`, and `TunnelController.vala` for safe post-construction attachment (eliminating circular `construct` issues) and wire them into `src/MainWindow.vala`
- [x] 1.2 Reduce `src/MainWindow.vala` to `<= 500` lines by delegating to `src/components/` and extracting window helper panes where needed
- [x] 1.3 Fix regressions: wire `RequestStorage.remove_from_history` in History delete flow, fix `timestamp.to_unix()` in live time filtering, populate live filter dropdown models, wire History search/method filters, persist starred status on change, persist forwarding settings in GSettings/config, and restart `WebhookServer` cleanly when `forwarded-port` changes
- [x] 1.4 Re-enable `StatisticsDialog` from `MainWindow` and `HistoryView` and fix dynamic refresh when requests are added or cleared
- [x] 1.5 Add `src/dialogs/TemplatesDialog.vala` + `data/ui/templates_dialog.blp` to browse, edit, delete, and replay saved `RequestTemplate` entries
- [x] 1.6 Wire `ExportUtils` (`JSON`, `HAR`, `CSV`, `cURL`) into a multi-format Export picker supporting all, filtered, or starred request scopes
- [x] 1.7 Add webhook signature profile management (metadata in `signature_profiles.json`, shared secrets in GNOME Keyring via `SecurityManager`) and integrate `SignatureValidator` badges + manual signature tester into the request inspector
- [x] 1.8 Verify Phase 1 build and add/pass Vala unit tests covering storage persistence, filtering, template CRUD, export scopes, and signature profile verification inside `org.gnome.Sdk//51`

## 2. Workbench Inspector & Editable Replay

- [x] 2.1 Convert `data/ui/main_window.blp` and `src/MainWindow.vala` to an adaptive `Adw.NavigationSplitView` desktop workbench with responsive compact/mobile fallback
- [x] 2.2 Create `src/utils/ProviderDetector.vala` to recognize `GitHub`, `Stripe`, `Shopify`, `Slack`, `Linear`, `Discord`, and `Twilio` headers/payloads and render provider/event badges
- [x] 2.3 Create modular inspection widgets (`src/components/RequestInspector.vala`, `src/components/JsonTreeView.vala`, `src/utils/PayloadDecoder.vala`) for structured headers/query tables, theme-synced `GtkSource.View` syntax highlighting, collapsible JSON tree view, and automatic URL-form/Base64/JWT decoding
- [x] 2.4 Create `src/dialogs/RequestComposerDialog.vala` + `data/ui/request_composer_dialog.blp` supporting editable method/URL/headers/query/body, template variable expansion (`{{timestamp}}`, `{{uuid}}`, `{{random}}`), sequential bulk replay, and full downstream response inspection (status, latency, headers, body)
- [x] 2.5 Verify Phase 2 build and add/pass Vala unit tests for `ProviderDetector`, `PayloadDecoder`, and template variable substitution inside `org.gnome.Sdk//51`

## 3. Rule-Based Mock & Chaos Engine

- [x] 3.1 Extend `src/managers/MockManager.vala` and `src/models/Models.vala` with ordered `MockRule` entries (path glob/regex, HTTP method, header matcher, JSON field matcher, custom response headers, delay ms / jitter, failure/retry chaos sequence counter, `allow_forwarding` flag) and automatic migration from legacy `mock_config.json`
- [x] 3.2 Implement `src/utils/MockTemplateEngine.vala` supporting `{{uuid}}`, `{{timestamp}}`, `{{req.method}}`, `{{req.path}}`, `{{req.header.<name>}}`, and `{{req.body.<json_path>}}` interpolation
- [x] 3.3 Update `src/managers/Server.vala` to evaluate ordered mock rules, apply non-blocking async delay before responding, update chaos counters, and honor `allow_forwarding`
- [x] 3.4 Redesign `src/dialogs/MockResponseDialog.vala` + `data/ui/mock_response_dialog.blp` (respecting `<= 500` line limit via sub-components if needed) to manage ordered rules, response headers, delay, chaos sequences, and global fallback
- [x] 3.5 Verify Phase 3 build and add/pass unit tests in `tests/test_mock_server.vala` for rule precedence, chaos retry sequences, async delay, template interpolation, and legacy config migration inside `org.gnome.Sdk//51`

## 4. Pluggable Tunnel Providers

- [x] 4.1 Define `TunnelProvider` interface in `src/managers/TunnelProvider.vala` and refactor `src/managers/Tunnel.vala` into a provider coordinator managing `TunnelProfile` configs
- [x] 4.2 Implement `src/managers/NgrokProvider.vala` supporting `--url` static domain, `--region`, and saved profiles alongside existing Keyring token storage
- [x] 4.3 Implement `src/managers/CloudflaredProvider.vala` wrapping `cloudflared tunnel --url` and parsing `trycloudflare.com` URLs without auth tokens
- [x] 4.4 Implement `src/managers/TailscaleProvider.vala` (`tailscale funnel`) with clear Flatpak/socket/daemon availability diagnostics and `src/managers/LocalProvider.vala` exposing loopback and LAN IPv4 addresses
- [x] 4.5 Update `src/dialogs/PreferencesDialog.vala`, `data/ui/preferences.blp`, and `src/components/TunnelController.vala` with provider selection, profile settings, and status diagnostics
- [x] 4.6 Verify Phase 4 build and add/pass unit tests covering `LocalProvider`, provider switching lifecycle, and URL/output parsers for `CloudflaredProvider`, `NgrokProvider`, and `TailscaleProvider` inside `org.gnome.Sdk//51`

## 5. Forwarding Inspector, CLI & Local MCP Server, Schema Codegen

- [x] 5.1 Extend `WebhookRequest` and `src/managers/Server.vala` with `ForwardResult` capture (target URL, HTTP status, latency ms, error) and ordered persisted `ForwardRule` path-routing (`forward_rules.json`)
- [x] 5.2 Surface downstream forwarding results and path-routing UI in `RequestInspector` and `PreferencesDialog`
- [x] 5.3 Implement `src/utils/SchemaAnalyzer.vala` (per-endpoint JSON Schema inference and breaking/additive drift detection) and `src/utils/CodeGenerator.vala` (TypeScript, Python, Go, Rust, Vala model output) with an inspector "Schema & Codegen" tab
- [x] 5.4 Implement `src/cli/CliMain.vala`, `src/cli/AssertCommand.vala`, and `src/cli/McpServer.vala` (JSON-RPC 2.0 stdio MCP server) plus `sonar-cli` executable target in `src/meson.build` supporting `capture`, `replay`, `export`, `assert`, and `mcp`
- [x] 5.5 Verify Phase 5 build (both `sonar` and `sonar-cli`) and add/pass unit tests for path-based forwarding, `SchemaAnalyzer` drift detection, `CodeGenerator`, `sonar-cli assert`, and `McpServer` JSON-RPC handling inside `org.gnome.Sdk//51`

## 6. Desktop Polish, Privacy & Protocols

- [x] 6.1 Add `GNotification` background alert dispatching with configurable filters in `Application.vala` and `PreferencesDialog`
- [x] 6.2 Implement `src/utils/PrivacyRedactor.vala` for sensitive header/token/PII masking across the request inspector and optional redacted exports
- [x] 6.3 Extend `src/models/Models.vala` and `RequestStorage` with named `RequestCollection` support, color-coded tags, filter integration, and configurable history retention/auto-expiry cleanup (preserving starred requests)
- [x] 6.4 Add Light/Dark/System theme switching (`Adw.StyleManager`) synchronized live with `GtkSource.View` style schemes and GSettings
- [x] 6.5 Extend `src/managers/Server.vala` and `src/models/Models.vala` with `libsoup-3.0` WebSocket capture (`add_websocket_handler` + `WebSocketFrame`) and `text/event-stream` SSE frame parsing + inspector timeline view
- [x] 6.6 Update `data/ui/shortcuts_dialog.blp`, `po/` translations/POTFILES if applicable, `README.md`, `CHANGELOG.md`, and `data/io.github.tobagin.sonar.metainfo.xml.in` for v3.0.0 readiness
- [x] 6.7 Run final full verification inside `org.gnome.Sdk//51`: `meson compile`, full `meson test` suite (`--share=network`), `sonar-cli --help` & MCP smoke test, file size check (`<= 500` lines per `.vala` file), and `appstreamcli validate --no-net`
