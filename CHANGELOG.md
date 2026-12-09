# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [3.0.0] - 2026-12-09

### Added
- **Workbench Inspector**: Adaptive `Adw.NavigationSplitView` desktop/mobile layout, theme-synced `GtkSourceView` syntax highlighting, collapsible `JsonTreeView`, automatic URL-form/Base64/JWT decoder (`PayloadDecoder`), editable `RequestComposerDialog` with `{{uuid}}`/`{{timestamp}}` template expansion, and `BulkReplayDialog`.
- **Provider & Signature Intelligence**: `ProviderDetector` badges for GitHub, Stripe, Shopify, Slack, Linear, Discord, and Twilio plus Keyring-backed HMAC `SignatureProfile` management and manual verification.
- **Mock & Chaos Engine**: Ordered conditional `MockRule` engine with glob/regex path, header, and JSON matchers, `MockTemplateEngine` interpolation, non-blocking async delays, and chaos retry sequences.
- **Pluggable Tunnel Providers**: Unified `TunnelProvider` interface with zero-signup `CloudflaredProvider` (`cloudflared` 2026.12.0), sandboxed `TailscaleProvider` + `TailscaleDaemon` (`tailscale`/`tailscaled` 1.106.4 with browser sign-in and auth key support), offline `LocalProvider` (loopback + LAN IPv4), `NgrokProvider` (`ngrok` 3.39.13 with static domains/regions/profiles), and a header-bar provider switcher with guided provider setup.
- **Forwarding, Schema Codegen & Local MCP Server**: Ordered `ForwardRule` path-routing and downstream `ForwardResult` latency/status capture, `SchemaAnalyzer` drift detection, `CodeGenerator` (TypeScript, Python, Go, Rust, Vala), and a built-in localhost-only Streamable HTTP `McpHttpServer` (`http://127.0.0.1:8765/mcp`) exposing 20 tools (webhook search/wait/diff/signature verification, forwarding inspection, mock/chaos rules, replay/ad-hoc send, schema/codegen, tunnel provider switching/configuration/start/stop, and optional secret redaction) integrated into Preferences with read-only mode, live tool activity feed, and client config copy.
- **Desktop Polish, Tray Background Mode & Protocols**: Pure-GDBus `StatusNotifierItem` (`TrayManager`) with a symbolic tray icon, provider selector submenu, quick tunnel/MCP controls, default-on Run in Background plus Start in Background (`--background`), `Ctrl+Shift+M` MCP toggle shortcut, `PrivacyRedactor` masking for UI/exports/MCP, `RequestCollection` + color tags + retention policies preserving starred requests, configurable background `GNotification` alerts, Light/Dark/System `ThemeManager`, and `libsoup-3.0` WebSocket (`/ws`) + `text/event-stream` SSE frame capture and inspection.

### Changed
- **Platform & Build**: Updated dependency baseline for GNOME 51 SDK (`gtk4 >= 4.16`, `libadwaita-1 >= 1.8`, `gio-2.0 >= 2.84`, `gtksourceview-5 >= 5.12`), split headless `libsonar-core` from `libsonar-ui`, migrated `appstream-util` to `appstreamcli validate --no-net`, migrated `MockResponseDialog` to `Adw.Dialog`, and wired GitHub Actions CI.
- **UI/UX Refinements**: Reorganized Preferences (`General`, `Tunnel`, `Forwarding`, `Desktop`, `Privacy`, `MCP`), list-and-dialog CRUD editors, unified modal dialogs with top-right close button and bottom action headerbar, top stopped-tunnel Start Tunnel banner (when requests are present), bottom active-tunnel stop banner, provider switching locked while a tunnel is active, local port-in-use detection with automatic free-port suggestion, and updated About dialog (`Thiago Fernandes`, `John Peter Sa` translator credit, and v3.0.0 acknowledgements).

### Fixed
- **Core Regressions & Test Hygiene**: Restored live `StatisticsDialog` and multi-format `ExportDialog` (JSON/HAR/CSV/cURL), fixed History delete/search/time filters and live server port rebinding, fixed nested object type references in `CodeGenerator`, fixed window close quitting instead of minimizing to the tray when Run in Background is enabled, fixed stale security/signature test assertions, and eliminated all Vala compiler warnings.

### Security
- **Privacy & Credentials**: Added opt-in sensitive data redaction across UI inspection and exports while keeping shared secrets and ngrok tokens stored exclusively in GNOME Keyring via `libsecret-1`.

## [2.6.1] - 2026-11-27

### Changed
- **Dependencies**: Refreshed the bundled ngrok binary to 3.39.13.
- **Packaging**: Removed the redundant bundled `libsecret` Flatpak module to use `libsecret` 0.21.8.2 provided directly by the GNOME 51 runtime/SDK.
- **CI**: Updated `actions/checkout` from v4 to v7 in the Flathub release workflow.

## [2.6.0] - 2026-10-01

### Changed
- **Runtime**: Updated to the GNOME 51 Platform/SDK.
- **Dependencies**: Updated libsecret to 0.21.8 and refreshed the bundled ngrok binary to 3.39.11.

## [2.5.0] - 2026-06-03

### Changed
- **Runtime**: Updated to the GNOME 50 Platform/SDK.
- **Dependencies**: Refreshed the bundled ngrok binary to the latest stable release.

## [2.4.0] - 2026-01-20

### Added
- **Mobile Support**: New adaptive layout with responsive behavior for smaller screens.
- **Mobile Improvements**: Added dedicated stop tunnel and history buttons for mobile view.

### Changed
- **UI**: Refined request row layout for better touch accessibility and responsiveness.
- **UI**: Improved action buttons layout in request details.

## [2.3.2] - 2026-01-12

### Changed
- **Metadata**: Improved AppStream metadata with branding colors and simplified summary.
- **Documentation**: Simplified README, added Flathub/Ko-fi badges, and renamed installation section.

## [2.3.1] - 2026-01-07

### Fixed
- **Root Path Capture**: Fixed an issue where webhooks sent to the root path (`/`) were ignored by the server.

### Changed
- **UI Layout**: Moved request body content to be immediately visible under the "Body" section header for better accessibility.
- **UI Contrast**: Updated "Copy as cURL" and "Save as Template" buttons to use high-contrast styles.

### Added
- **Translations**: Added Brazilian Portuguese (pt_BR) translation (Thanks to @johnpetersa19) - PR #3
- **Documentation**: Updated application screenshots in README and AppStream metadata.

## [2.3.0] - 2026-01-07

### Added
- **✨ New Icons**: Fresh new application icons (Thanks to @oiimrosabel).
- **Mock Responses**: Intercept incoming requests and return custom status codes, bodies, and headers.
- **Import**: Support for importing requests from JSON and HAR files.
- **Editor**: Advanced GtkSourceView editor for mock responses with JSON syntax highlighting, line numbers, and "Solarized Light" theme.
- **Security**: Smart handling of ngrok auth tokens (strips `ngrok config add-authtoken` command on paste).

### Changed
- **UI**: Refined Mock Response dialog with rounded corners and card-style editor.
- **Shortcuts**: Added `Ctrl+M` shortcut for opening the Mock Response dialog.

## [2.2.2] - 2025-12-12

### Fixed
- Fixed 500 Internal Server Error when accessing the root URL
- Improved landing page layout with centered logo and better spacing
- Refined webhook inspector terminology in documentation

## [2.2.1] - 2025-10-20

### Fixed
- Fixed screenshot URLs in metainfo after directory reorganization (screenshots moved to data/screenshots)

## [2.2.0] - 2025-10-20

### Added
- **Security Hardening**: Secure credential storage using libsecret (GNOME Keyring)
- **Security**: DoS protection with configurable rate limiting (100 req/s, burst 200)
- **Security**: SSRF prevention with URL validation and private IP filtering
- **Security**: Comprehensive input validation for all webhook data
- **Security**: Webhook signature validation for GitHub, Stripe, and custom HMAC
- **Performance**: O(1) request indexing for instant lookups
- **Performance**: Batched UI updates (100ms intervals) for smooth 60fps rendering
- **Performance**: JSON parsing cache to avoid redundant parsing
- **Performance**: Async disk I/O to prevent UI freezing
- **Export**: HAR (HTTP Archive) format export
- **Export**: CSV export with customizable fields
- **Export**: Enhanced cURL export with proper authentication headers
- **Export**: Selective export (export specific requests)
- **Feature**: Request filtering by method, content-type, time, and starred status
- **Feature**: Request comparison to see differences between webhooks
- **Reliability**: Exponential backoff retry for tunnel connection (3 attempts)
- **Testing**: Comprehensive test suite with 4 automated test scripts
- **Testing**: Security testing suite for validation and rate limiting
- **Testing**: Performance benchmarking tools
- **Documentation**: Complete testing guide (TESTING_GUIDE.md)
- **Documentation**: Quick start testing guide (QUICK_START_TESTING.md)

### Changed
- Webhook server now starts automatically on application launch
- Improved memory management with LRU eviction strategies
- Enhanced error handling with detailed validation messages
- Better tunnel status UI with retry feedback

### Fixed
- Subprocess assertion error when checking ngrok process status
- Path validation false positives from buggy null byte detection
- GLib-GIO-CRITICAL warnings in tunnel management
- Circular reference crash in component initialization

### Security
- Migrated from plaintext credential storage to encrypted GNOME Keyring
- Added rate limiting to prevent DoS attacks
- Implemented SSRF protection for webhook forwarding
- Added timing-safe signature comparison to prevent timing attacks
- URL-encoded control character validation

## [2.1.0] - 2025-10-09

### Added
- Advanced filtering by HTTP method (GET, POST, PUT, DELETE, etc.)
- Filter by content-type (JSON, XML, form-data, etc.)
- Filter by time range (5min, 15min, 30min, 1hr, 24hr)
- Full-text search in request path and body
- Request bookmarking/starring functionality
- Filter view to show only starred requests
- Request replay capability to resend webhooks to custom URLs
- Side-by-side request comparison feature
- Request templates for saving and reusing webhook patterns
- Automatic webhook forwarding to multiple URLs
- Enhanced export as cURL command with proper escaping
- Export as raw HTTP request format

### Changed
- Improved request inspection UI with bookmarking controls
- Enhanced copy functionality with multiple format support

## [2.0.3] - 2025-10-08

### Changed
- Redesigned keyboard shortcuts dialog with cleaner, more organized layout
- Improved shortcuts presentation using native Libadwaita components
- Reorganized main menu for better user experience
- Grouped related actions together logically
- Moved frequently used actions to the top

### Fixed
- Simplified shortcuts dialog implementation
- Reduced code complexity and improved maintainability
- Better resource management and performance

## [2.0.2] - 2025-09-18

### Fixed
- Fixed metainfo validation error causing build failures
- Removed template release entry that caused ordering issues
- Better appstream compliance
- Enhanced build process reliability

## [2.0.1] - 2025-09-18

### Changed
- Updated runtime version to 49 for improved compatibility
- Enhanced metainfo with additional configuration items
- Better system integration
- Enhanced stability
- Improved runtime performance

## [2.0.0] - 2025-08-25

### Changed
- **BREAKING:** Complete rewrite from Python to Vala
- Dramatically improved performance and startup times
- Eliminated Python runtime dependency - now a truly native GTK4 application
- Reduced memory footprint and system resource usage
- Enhanced stability and reliability through compile-time type checking
- Migrated to Meson build system for better performance and maintainability

### Added
- Comprehensive preferences dialog with advanced configuration options
- Keyboard shortcuts dialog with customizable key bindings
- Detailed request statistics and analytics dashboard
- Enhanced main window with improved layout and responsiveness
- Better integration with GNOME desktop environment
- Proper GSettings integration for persistent configuration
- Improved error handling and user feedback mechanisms
- Enhanced request processing and display performance
- Automated Flatpak packaging with GitHub Actions
- Real-time performance metrics and monitoring
- Enhanced request history with filtering and search capabilities
- Improved data visualization and reporting

### Removed
- Python runtime dependency
- Python-based implementation

### Security
- Compile-time type checking provides better safety guarantees

## [1.0.8] - 2025-07-21

### Changed
- Migrated authentication token storage to GSettings
- Better configuration management
- Improved version handling

## [1.0.7] - 2025-07-18

### Fixed
- Python version installation path issues
- Internationalization (i18n) configuration
- Appdata processing and validation
- Version management and build-time generation

### Changed
- Improved Flatpak manifest management
- Better version synchronization across build files

## [1.0.6] - 2025-07-18

### Changed
- Centralized version management with meson.build as source of truth
- Improved build-time version generation

### Fixed
- Template processing for appdata.xml.in

## [1.0.5] - 2025-07-15

### Changed
- Replaced filesystem=home permission with portal permissions for better security
- Improved sandboxing and security posture

### Fixed
- Replaced unavailable chart-line-symbolic icon with standard dialog-information-symbolic
- File picker now uses Flatpak portal for exports

## [1.0.0] - 2025-07-15

### Added
- Initial release of Sonar
- Native GTK4 application for webhook inspection
- Integration with ngrok for public URL tunneling
- Real-time webhook capture and inspection
- Detailed view of HTTP headers, body content, and metadata
- Quick copy functionality for request data
- Libadwaita interface with GNOME design patterns
- Persistent request history with JSON storage
- Support for multiple content types (JSON, XML, form-data)

[2.4.0]: https://github.com/tobagin/sonar/compare/v2.3.2...v2.4.0
[2.3.2]: https://github.com/tobagin/sonar/compare/v2.3.1...v2.3.2
[2.3.1]: https://github.com/tobagin/sonar/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/tobagin/sonar/compare/v2.2.2...v2.3.0
[2.2.2]: https://github.com/tobagin/sonar/compare/v2.2.1...v2.2.2
[2.2.1]: https://github.com/tobagin/sonar/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/tobagin/sonar/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/tobagin/sonar/compare/v2.0.3...v2.1.0
[2.0.3]: https://github.com/tobagin/sonar/compare/v2.0.2...v2.0.3
[2.0.2]: https://github.com/tobagin/sonar/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/tobagin/sonar/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/tobagin/sonar/compare/v1.0.8...v2.0.0
[1.0.8]: https://github.com/tobagin/sonar/compare/v1.0.7...v1.0.8
[1.0.7]: https://github.com/tobagin/sonar/compare/v1.0.6...v1.0.7
[1.0.6]: https://github.com/tobagin/sonar/compare/v1.0.5...v1.0.6
[1.0.5]: https://github.com/tobagin/sonar/compare/v1.0.0...v1.0.5
[1.0.0]: https://github.com/tobagin/sonar/releases/tag/v1.0.0
