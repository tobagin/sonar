# Design: Sonar v3.0 Workbench

## Context

Sonar is a native Vala, GTK4, and Libadwaita webhook inspector packaged as a Flatpak targeting the GNOME 51 Platform/SDK (`gtk4` 4.24.1, `libadwaita-1` 1.10.0, `gio-2.0` 2.90.1, `json-glib-1.0` 1.10.8, `libsoup-3.0` 3.8.0, `gee-0.8` 0.20.8, `libsecret-1` 0.21.8.2, `gtksourceview-5` 5.22.0, `valac` 0.56.19, `meson` 1.12.0, `blueprint-compiler` 0.22.2).

Three structural issues currently block adding advanced capabilities cleanly:
1. `src/meson.build` compiles all UI and backend files into a single static library (`libsonar-core`) linked against GTK4/Libadwaita, preventing a headless CLI binary or clean GUI-free test execution.
2. `MainWindow.vala` (850 lines) violates the project's 500-line file cap because `src/components/` (`ComparisonManager`, `FilterManager`, `HistoryView`, `TunnelController`) were bypassed after a historical GObject construction circular-reference crash.
3. Several implemented utilities (`StatisticsDialog`, `ExportUtils`, `SignatureValidator`, `RequestTemplate`) and regressions (history deletion/filtering, `timestamp` cast, forwarding persistence, live port changes) need wiring and repair before extending the data model.

All new and modified `.vala` source files MUST obey `openspec/specs/vala-naming/spec.md` (PascalCase matching class name) and `<= 500` lines per file, and stay within `openspec/specs/directory-structure/spec.md`.

## Goals / Non-Goals

- **Goals**:
  - Establish a clean headless (`libsonar-core`) vs. desktop (`libsonar-ui`) library boundary so both `sonar` and `sonar-cli` share identical parsing, validation, storage, mocking, forwarding, tunneling, and schema inference logic.
  - Modernize dependency minimums, Flatpak packaging (`ngrok` 3.39.13 + `cloudflared` 2026.12.0), AppStream validation (`appstreamcli`), compiler hygiene (zero warnings), and automated CI checks.
  - Deliver all 6 feature pillars cleanly across backward-compatible JSON models, Keyring secrets, and Libadwaita HIG patterns.
- **Non-Goals**:
  - Cloud-hosted multi-user team sync, external SaaS accounts, or proprietary backend servers (Sonar stays local-first).
  - Arbitrary scripting engines (e.g., embedded JS runtimes) for mock or transform pipelines in v3.0; declarative rules and template interpolation satisfy dynamic behavior safely.
  - gRPC/MQTT protocol brokers beyond HTTP, WebSocket, and SSE.

## Decisions

### 1. Headless `libsonar-core` vs. `libsonar-ui` Split
- **Decision**: Separate `src/meson.build` into two static libraries:
  - `libsonar-core`: `gio-2.0`, `json-glib-1.0`, `libsoup-3.0`, `gee-0.8`, `libsecret-1`, `math` — contains `Config.vala`, `src/models/`, `src/managers/`, non-widget `src/utils/` (`ExportUtils`, `ImportUtils`, `RequestIndex`, `SignatureValidator`, `ValidationUtils`, `ProviderDetector`, `SchemaAnalyzer`, `CodeGenerator`, `PrivacyRedactor`), and `src/cli/` consumer executable `sonar-cli`.
  - `libsonar-ui`: depends on `libsonar-core` plus `gtk4`, `libadwaita-1`, `gtksourceview-5`, and `ui_resources` — contains `MainWindow`, `src/components/`, `src/dialogs/`, and `src/utils/RequestRow.vala` + inspection widgets.
- **Alternatives considered**: Keeping one `libsonar-core` library with GTK linked. Rejected because CI/headless `sonar-cli` commands (`capture`, `assert`, `mcp`) must run in terminal/container environments without a display server or GTK initialization.

### 2. Modular Components & Safe Lifecycle (`<= 500` Lines)
- **Decision**: Refactor `src/components/` (`FilterManager`, `HistoryView`, `ComparisonManager`, `TunnelController`) to avoid passing partially constructed `MainWindow` pointers into GObject `construct` or heavy constructor side effects:
  - Pass `unowned Gtk.Window` or concrete callbacks/signals where needed, and instantiate components only after `Object(application: app)` completes inside `MainWindow` post-construction setup.
  - Extract inspection sub-widgets (e.g., `RequestInspectorPanel`, `JsonTreeView`, `CodeHighlighter`) so `MainWindow.vala` and `RequestRow.vala` each remain `<= 500` lines.
- **Alternatives considered**: Leaving everything inline in `MainWindow.vala`. Rejected due to the 500-line specification rule and duplicated filtering/history code.

### 3. Platform & Packaging Modernization
- **Decision**:
  - Raise `meson.build` minimum floors to GNOME 51 baseline (`gtk4 >= 4.16`, `libadwaita-1 >= 1.8`, `gio-2.0 >= 2.84`, `--target-glib=2.84`, `json-glib-1.0 >= 1.8`, `libsoup-3.0 >= 3.4`, `gee-0.8 >= 0.20`, `libsecret-1 >= 0.21`, `gtksourceview-5 >= 5.12`) while preserving existing Flatpak runtime `'51'`.
  - Migrate `MockResponseDialog` from `Adw.Window` to `Adw.Dialog` for consistent Libadwaita adaptive presentation.
  - Replace `appstream-util` with `appstreamcli validate --no-net` in `data/meson.build`.
  - Bundle `cloudflared` (`2026.12.0` amd64/arm64 static binary) alongside `ngrok` (`3.39.13`) in both Flatpak manifests (`packaging/io.github.tobagin.sonar.yml` and `packaging/io.github.tobagin.sonar.devel.yml`).
  - Wire `test_security.vala` and `test_signature_validation.vala` alongside `test_import_export.vala`, `test_mock_server.vala`, and new core unit test targets in `tests/meson.build`, fixing compilation errors/warnings (e.g., outdated `ValidationUtils` call signatures in `test_security.vala`).
  - Add `.github/workflows/ci.yml` running Meson build + tests inside GNOME 51 SDK container or Flatpak environment.

### 4. Backward-Compatible Data Model Evolution
- **Decision**: Keep all existing JSON storage files in `$XDG_DATA_HOME/sonar/` (`history.json`, `templates.json`, `mock_config.json`) compatible on load:
  - Add optional fields to `WebhookRequest` (`provider`, `event_type`, `signature_status`, `signature_details`, `forward_results[]`, `tags[]`, `collection_id`, `protocol`, `ws_frames[]`, `sse_events[]`) with non-null safe defaults on deserialization when omitted from legacy v2.x files.
  - Store new auxiliary configs in dedicated JSON files (`mock_rules.json`, `forward_rules.json`, `signature_profiles.json`, `collections.json`, `tunnel_profiles.json`, `schemas.json`), while continuing to store actual secret values (ngrok tokens, HMAC webhook secrets) exclusively in GNOME Keyring via `SecurityManager`.
  - When loading legacy `mock_config.json` with single-response fields (`enabled`, `status_code`, `content_type`, `body`) and no `mock_rules.json`, automatically migrate into the new `MockConfig` model (`global_fallback` + `rules[]`) without losing user settings.

### 5. Pluggable Tunnel Provider Architecture
- **Decision**: Define `public interface TunnelProvider : GLib.Object` (start, stop, get_status, get_public_url, capability metadata, `status_changed`, `retry_progress`) managed by `TunnelManager`:
  - `NgrokProvider`: wraps `ngrok` CLI + local `:4040` API, adding `--url` (static domain), `--region`, and named profiles.
  - `CloudflaredProvider`: spawns `cloudflared tunnel --url http://127.0.0.1:<port> --no-autoupdate` and parses the `https://*.trycloudflare.com` endpoint from stdout/stderr without requiring an account or token.
  - `TailscaleProvider`: checks `tailscale` availability (accounting for Flatpak sandbox boundaries) and executes `tailscale funnel --bg <port>` / status inspection with actionable diagnostics if `tailscale` is unavailable inside the sandbox or daemon not running.
  - `LocalProvider`: zero external binary; exposes `http://127.0.0.1:<port>` and detected LAN IPv4 addresses immediately, paired with live `WebhookServer` stop/restart when the `forwarded-port` setting changes.

### 6. CLI & Local MCP Server (`sonar-cli`)
- **Decision**: Ship a second executable `sonar-cli` in `src/meson.build` using `GLib.OptionContext`:
  - Subcommands: `capture` (headless `WebhookServer` + optional tunnel + JSON/HAR/JSONL output), `replay` (send/modify stored request or template via `libsoup-3.0`), `export` (HAR/CSV/cURL/JSON from stored history), `assert` (verify captured payloads against JSON expectations / schema / HTTP counts for CI exit codes), and `mcp` (JSON-RPC 2.0 over stdin/stdout implementing MCP `initialize`, `tools/list`, `tools/call` for querying requests, inspecting headers/bodies, replaying requests, reading/updating mock rules, and inspecting inferred JSON schemas).
  - For cross-process coordination when the GUI is running, persist state atomically and optionally expose a loopback Unix domain socket (`$XDG_RUNTIME_DIR/sonar/control.sock`) so live captures and mock rule updates stay synchronized without corrupting files.

### 7. WebSocket & SSE Protocol Inspection
- **Decision**: Extend `WebhookServer` with `server.add_websocket_handler` (`libsoup-3.0`) to accept incoming WebSocket upgrades on configured or wildcard paths, logging a `WebhookRequest` with `protocol = "WEBSOCKET"` and appending directional `WebSocketFrame` records (timestamp, direction `IN`/`OUT`, opcode `TEXT`/`BINARY`, payload). For `text/event-stream` responses/requests, parse `event:`/`data:`/`id:` frames into structured `SseEvent` entries on the captured record.

## Risks / Trade-offs

- **Flatpak Sandbox & Tailscale**: `tailscale` requires communicating with the host `tailscaled` socket (`/var/run/tailscale/tailscaled.sock`), which a strict Flatpak sandbox blocks by default unless explicitly present on host/configured. → *Mitigation*: `TailscaleProvider` probes socket/binary availability cleanly and surfaces clear host-setup instructions rather than hanging or crashing, while `CloudflaredProvider` and `NgrokProvider` work out-of-the-box inside the sandbox.
- **Large History & New Auxiliary Fields**: Adding WebSocket frames, forwarding results, and schema tracking could bloat `history.json` and slow UI rendering. → *Mitigation*: Cap stored frames per connection, enforce retention/max-count policies (`RequestStorage`), keep `Json.Node` caching, and keep atomic async disk writes off the GTK main thread.
- **Scope Breadth Across 7 Phases**: Implementing all 6 feature pillars plus platform updates touches most modules in the repo. → *Mitigation*: Strictly execute phase-by-phase with green `meson compile` and `meson test` gates at the end of every phase.

## Migration Plan

1. Preserve existing `$XDG_DATA_HOME/sonar/` JSON files and GNOME Keyring entries untouched during Phase 0–1 upgrades.
2. Load legacy `WebhookRequest` entries seamlessly by defaulting newly added properties (`protocol = "HTTP"`, empty `tags`, `forward_results`, etc.) in `WebhookRequest.from_json`.
3. Auto-migrate single-rule `mock_config.json` to `mock_rules.json` on first load while keeping read compatibility.
4. Keep existing GSchema keys (`window-width`, `window-height`, `window-maximized`, `last-version-shown`, `forwarded-port`, `ngrok-auth-token`) intact and only append new keys with safe defaults.

## Open Questions

- Should `sonar-cli` be excluded or included in the main Flatpak `command:` PATH exports (`--command=sonar`, while `/app/bin/sonar-cli` is callable via `flatpak run --command=sonar-cli ...`)? Default assumption: install both `sonar` and `sonar-cli` to `bindir` (`/app/bin`) in Meson so native installs put both on `PATH` and Flatpak users can invoke `--command=sonar-cli`.
- For `test-mock-server` and future HTTP tests inside `flatpak run` CI sandboxes, note that `flatpak run --share=network` is needed for loopback sockets while `flatpak-builder` build sandboxes disable network by default; confirm test harness behavior during Phase 0.
