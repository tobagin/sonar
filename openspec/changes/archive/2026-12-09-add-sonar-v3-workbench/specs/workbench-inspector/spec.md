# Workbench Inspector & Editable Replay Specification

## ADDED Requirements

### Requirement: Adaptive Desktop Split-View Workbench
The main window MUST present an adaptive `Adw.NavigationSplitView` layout on wide viewports (live/filtered request list sidebar alongside a full request detail workbench pane) while collapsing cleanly into stacked navigation on narrow/mobile viewports.

#### Scenario: Switching between wide workbench and compact mobile layout
- **WHEN** the window width transitions across the responsive breakpoint
- **THEN** wide viewports SHALL display the request feed and full request inspector side by side via `Adw.NavigationSplitView`
- **AND** narrow viewports SHALL preserve touch-friendly stacked navigation and mobile action controls

### Requirement: Rich Syntax-Highlighted Inspector and Structured Views
The request inspector MUST render headers and query parameters in structured copyable key-value tables, render bodies using theme-synchronized `GtkSource.View` syntax highlighting, provide a collapsible JSON tree viewer for JSON payloads, and automatically decode URL-encoded form fields, Base64 segments, and JWT claims.

#### Scenario: Inspecting JSON, form, or JWT payloads
- **WHEN** a user selects a captured request in the inspector
- **THEN** JSON, XML, and HTML payloads SHALL render with `GtkSource.View` syntax highlighting matching the active color scheme
- **AND** JSON payloads SHALL offer a collapsible tree view alongside raw formatted source
- **AND** URL-encoded forms, Base64 fields, and JWT headers/claims SHALL be decoded into a human-readable inspection tab without altering the raw captured body

### Requirement: Automatic Webhook Provider and Event Detection
A core `ProviderDetector` utility MUST inspect incoming headers and payload shapes to identify common webhook providers (`GitHub`, `Stripe`, `Shopify`, `Slack`, `Linear`, `Discord`, `Twilio`) and surface a concise provider/event badge (e.g., `GitHub · push`, `Stripe · invoice.paid`) in the request list and inspector.

#### Scenario: Provider badge displayed for recognized webhook headers
- **WHEN** a request contains provider headers such as `X-GitHub-Event`, `Stripe-Signature`, `X-Shopify-Topic`, or `X-Slack-Signature`
- **THEN** `ProviderDetector` SHALL record the provider name and event type on `WebhookRequest`
- **AND** the UI SHALL display a provider and event badge on the row and in the detail header

### Requirement: Editable Request Composer and Response Inspector
The application MUST provide a `RequestComposerDialog` enabling users to modify HTTP method, target URL, headers, query parameters, and body before replaying or sending requests, substitute dynamic variables (`{{timestamp}}`, `{{uuid}}`, `{{random}}`), execute sequential bulk replays, and inspect the complete downstream HTTP response (status code, latency, response headers, and response body).

#### Scenario: Replaying an edited request and inspecting the response
- **WHEN** the user edits headers and body (including `{{uuid}}` or `{{timestamp}}` placeholders) in `RequestComposerDialog` and clicks Send
- **THEN** Sonar SHALL expand the template placeholders, dispatch the HTTP request asynchronously via `libsoup-3.0`, and display the returned status code, round-trip latency in milliseconds, response headers, and syntax-highlighted response body inside the dialog
- **AND** users SHALL be able to select multiple requests to replay sequentially with configurable delay
