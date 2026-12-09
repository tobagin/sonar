# Add Sonar v3.0 Workbench

## Why

Sonar v2.6.1 provides a fast native Vala/GTK4/Libadwaita foundation, but several built capabilities remain disconnected from the UI (`StatisticsDialog`, `RequestTemplate` management, `ExportUtils` multi-format export, `SignatureValidator` verification), `MainWindow.vala` exceeds the 500-line file limit at 850 lines due to disabled `src/components/`, and modern webhook workflows require multi-provider tunneling, rule-based mocking, interactive replay, schema/type inference, protocol inspection, and automation via CLI/MCP. At the same time, the build baseline, Flatpak tooling, and unit test suite need to be modernized to align with GNOME Platform/SDK 51 and current upstream tools.

## What Changes

- **Phase 0 — Platform & Dependency Modernization**:
  - **BREAKING (Architecture)**: Split `src/meson.build` into headless `libsonar-core` (non-GTK models, managers, utils, tunnel providers, mock rules, schema/codegen, redaction) and `libsonar-ui` (GTK4/Libadwaita/GtkSourceView views, components, dialogs) so `sonar-cli` and unit tests compile and run headless without GUI dependencies.
  - Bump dependency floors to the GNOME 51 SDK baseline (`gtk4 >= 4.16`, `libadwaita-1 >= 1.8`, `gio-2.0 >= 2.84`, `--target-glib=2.84`, `json-glib-1.0 >= 1.8`, `libsoup-3.0 >= 3.4`, `gee-0.8 >= 0.20`, `libsecret-1 >= 0.21`, `gtksourceview-5 >= 5.12`), migrate `MockResponseDialog` from `Adw.Window` to `Adw.Dialog`, replace deprecated `appstream-util` with `appstreamcli validate --no-net`, bundle `cloudflared` (`2026.12.0`) alongside `ngrok` (`3.39.13`) in Flatpak manifests, wire all unit tests in `tests/meson.build` with zero compiler warnings, add `.github/workflows/ci.yml`, and update `openspec/project.md`.
- **Phase 1 — Unlock Core Capabilities & Modularize UI**:
  - Re-enable `StatisticsDialog`, add a `TemplatesDialog` to browse/edit/delete/replay saved templates, expose HAR/CSV/cURL/JSON export options with selective/starred export, and add UI + Keyring secret management and badges for `SignatureValidator`.
  - Refactor and re-enable `src/components/` (`FilterManager`, `HistoryView`, `ComparisonManager`, `TunnelController`) using safe post-construction patterns so `MainWindow.vala` drops from 850 lines to `<= 500` lines, and resolve regressions (history deletion, history search/method filtering, populated live filter dropdowns, `timestamp.to_unix()` comparison fix, persisted starred & forwarding state, live server port rebinding, rich side-by-side comparison diff).
- **Phase 2 — Workbench Inspector & Editable Replay**:
  - Introduce an adaptive `Adw.NavigationSplitView` desktop workbench alongside responsive mobile navigation.
  - Upgrade request inspection with theme-synced `GtkSource.View`, collapsible JSON tree view, structured headers/query parameter tables, and automatic `ProviderDetector` badges (`GitHub`, `Stripe`, `Shopify`, `Slack`, `Linear`, `Discord`, `Twilio`) plus form/base64/JWT decoding.
  - Add `RequestComposerDialog` for editing method/headers/query/body prior to replay, dynamic variable substitution (`{{timestamp}}`, `{{uuid}}`, `{{random}}`), sequential bulk replay, and a full response inspector (status, latency, headers, body).
- **Phase 3 — Rule-Based Mock & Chaos Engine**:
  - Extend `MockManager` and `MockResponseDialog` from a single global override into an ordered mock rules engine supporting path glob/regex, method, header, and JSON field matching, custom response headers, artificial delay simulation, retry/failure chaos sequences (e.g., fail N times then 200), dynamic response templates (`{{uuid}}`, `{{timestamp}}`, `{{req.*}}`), optional forwarding alongside mock responses, and automatic migration from legacy `mock_config.json`.
- **Phase 4 — Pluggable Tunnel Providers**:
  - Abstract `TunnelManager` behind a `TunnelProvider` interface implementing `NgrokProvider` (static `--url` domain, region, named profiles), `CloudflaredProvider` (`cloudflared tunnel --url` zero-signup quick tunnels), `TailscaleProvider` (`tailscale funnel` with availability/sandbox diagnostics), and `LocalProvider` (zero-tunnel local/LAN URL inspection and live port rebinding).
- **Phase 5 — Forwarding Inspector, CLI & Local MCP Server, Schema Codegen**:
  - Capture downstream forwarding status/latency per target in `WebhookRequest`, add persisted path-based forwarding routing rules, build headless `sonar-cli` (`capture`, `replay`, `export`, `assert`, `mcp` JSON-RPC 2.0 stdio server), and add JSON Schema inference, schema drift detection, and typed code generation (`TypeScript`, `Python`, `Go`, `Rust`, `Vala`).
- **Phase 6 — Desktop Polish, Privacy & Protocol Extensions**:
  - Add configurable `GNotification` desktop alerts, Sensitive Data Redaction mode (UI + optional export masking), `libsoup-3.0` WebSocket & SSE capture/frame inspection, configurable history retention/auto-expiry policies, color-coded tags & collections, and a Light/Dark/System theme switcher (`Adw.StyleManager`) synchronized with `GtkSource.View`.

## Impact

- **Affected Specs**:
  - `platform-tooling` (added)
  - `core-completion` (added)
  - `workbench-inspector` (added)
  - `mock-rules-engine` (added)
  - `tunnel-providers` (added)
  - `forwarding-automation` (added)
  - `desktop-privacy-protocols` (added)
- **Affected Code**:
  - Build, packaging, CI & docs: `meson.build`, `src/meson.build`, `data/meson.build`, `tests/meson.build`, `packaging/io.github.tobagin.sonar.yml`, `packaging/io.github.tobagin.sonar.devel.yml`, `.github/workflows/ci.yml`, `openspec/project.md`
  - Schemas, UI & resources: `data/io.github.tobagin.sonar.gschema.xml.in`, `data/ui/*.blp`, `data/ui/meson.build`, `data/ui/sonar.gresource.xml.in`
  - Core & UI Vala modules: `src/Application.vala`, `src/MainWindow.vala`, `src/models/Models.vala`, `src/managers/*`, `src/components/*`, `src/dialogs/*`, `src/utils/*`, new `src/cli/*`, `tests/*`
- **Compatibility**:
  - Existing `history.json`, `templates.json`, `mock_config.json`, GSettings keys, and `libsecret` GNOME Keyring credentials migrate automatically without data loss.
