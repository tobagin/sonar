# Core Feature Completion & Component Modularization Specification

## ADDED Requirements

### Requirement: Re-enabled Analytics, Templates, Export, and Signature UI
The application MUST expose existing backend capabilities in the user interface: `StatisticsDialog`, a `TemplatesDialog` for browsing/editing/deleting/replaying saved templates, a multi-format export picker (`HAR`, `CSV`, `cURL`, `JSON` for all, filtered, or starred requests), and webhook signature verification UI with GNOME Keyring secret management and status badges.

#### Scenario: User opens Statistics and Templates dialogs
- **WHEN** the user activates the Statistics button or opens Templates (`Ctrl+Shift+T` or menu)
- **THEN** `StatisticsDialog` SHALL open with live request and history metrics instead of a disabled toast
- **AND** `TemplatesDialog` SHALL allow listing, editing, deleting, and firing saved `RequestTemplate` entries

#### Scenario: User exports requests in any supported format
- **WHEN** the user triggers Export from the main view or history view
- **THEN** the export dialog SHALL allow selecting `JSON`, `HAR`, `CSV`, or `cURL` format and scope (all, current filter, or starred) using `ExportUtils`

#### Scenario: Webhook signature verification badge and secret configuration
- **WHEN** a webhook arrives with a GitHub, Stripe, or configured custom HMAC header and a matching secret profile exists in GNOME Keyring
- **THEN** `SignatureValidator` SHALL evaluate the payload and attach a Verified or Invalid signature badge to the request row and detail view
- **AND** users SHALL also be able to manually test any request's signature against a secret in the request inspector

### Requirement: Modular Component Architecture and File Size Compliance
`MainWindow.vala` MUST delegate filtering, history, comparison, and tunnel UI coordination to refactored components in `src/components/` (`FilterManager`, `HistoryView`, `ComparisonManager`, `TunnelController`) using safe post-construction lifecycle patterns, keeping `MainWindow.vala` and every Vala source file at or below 500 lines.

#### Scenario: Safe component initialization without circular construction crash
- **WHEN** `MainWindow` initializes `FilterManager`, `HistoryView`, `ComparisonManager`, and `TunnelController` after `Object(...)` construction completes
- **THEN** no GObject circular-reference recursion SHALL occur
- **AND** every `.vala` source file in `src/` SHALL contain `<= 500` lines

### Requirement: Resolution of Core Regressions
The application MUST fix existing regressions across history management, filtering, persistence, comparison, and server port configuration.

#### Scenario: History deletion, search, and live filter dropdowns work reliably
- **WHEN** the user deletes a request in History, searches or filters History by method, or toggles live filters including the time-range dropdown
- **THEN** `RequestStorage.remove_from_history` SHALL persist deletion to disk, History search/method filters SHALL filter rows live, live filter dropdown models SHALL be populated, and time-range comparison SHALL use `request.timestamp.to_unix()` instead of invalid pointer casting

#### Scenario: Starred state, forwarding settings, live port change, and rich comparison
- **WHEN** the user stars a request, updates forwarding settings, changes the listening port in Preferences, or compares two requests
- **THEN** starred state and forwarding configuration SHALL persist across restarts
- **AND** changing `forwarded-port` SHALL restart `WebhookServer` cleanly on the new port without requiring an app restart
- **AND** selecting two requests for comparison SHALL open the rich side-by-side comparison dialog showing headers and formatted bodies with highlighted differences
