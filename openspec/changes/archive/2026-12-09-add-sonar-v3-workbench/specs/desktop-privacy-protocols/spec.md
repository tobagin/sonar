# Desktop Polish, Privacy & Protocol Extensions Specification

## ADDED Requirements

### Requirement: Desktop Notifications, Privacy Redaction, and Theme Control
Sonar MUST provide configurable `GNotification` desktop alerts on incoming requests, a Sensitive Data Redaction mode (`PrivacyRedactor`) that masks tokens, authorization headers, secrets, and PII in the UI and optionally on export, and an explicit Light/Dark/System appearance selector backed by `Adw.StyleManager` and synchronized with `GtkSource.View` style schemes.

#### Scenario: Sensitive fields masked when redaction mode is active
- **WHEN** Privacy Redaction mode is enabled in the UI or export options
- **THEN** sensitive headers (`Authorization`, `Cookie`, `X-Api-Key`, webhook signature secrets) and matching JSON/body secret patterns SHALL be masked in the inspector and redacted exports while preserving unredacted local replay capability if explicitly chosen

#### Scenario: Theme preference updates UI and GtkSourceView schemes live
- **WHEN** the user switches Appearance between System, Light, and Dark in Preferences
- **THEN** `Adw.StyleManager` SHALL update the window color scheme immediately and `GtkSource.View` buffers SHALL switch to an appropriate matching light or dark syntax scheme

### Requirement: Collections, Color Tags, and History Retention Policies
Users MUST be able to organize requests into named collections and color-coded tags, filter by collection or tag, and configure automatic history retention policies (maximum count and maximum age in days) enforced on startup and request ingestion.

#### Scenario: Retention policy prunes expired history automatically
- **WHEN** history retention is configured to `7` days and `RequestStorage` runs cleanup on startup or ingestion
- **THEN** unstarred requests older than `7` days SHALL be pruned from `history.json` while preserving starred or pinned items unless explicitly cleared

### Requirement: WebSocket and Server-Sent Events (SSE) Inspection
`WebhookServer` MUST capture incoming WebSocket upgrade connections via `libsoup-3.0` (`add_websocket_handler`), record directional frames (`IN`/`OUT`, text/binary payload, timestamp), and parse `text/event-stream` SSE payloads into structured events in the request inspector.

#### Scenario: Capturing and inspecting WebSocket frames
- **WHEN** a client connects to the local server over WebSocket and sends or receives messages
- **THEN** `WebhookServer` SHALL record a `WEBSOCKET` entry in `RequestStorage` with its ordered `ws_frames`
- **AND** the inspector SHALL display the connection lifecycle and individual WebSocket frames in chronological order
