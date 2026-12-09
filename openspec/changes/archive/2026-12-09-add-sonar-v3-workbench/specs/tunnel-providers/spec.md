# Pluggable Tunnel Providers Specification

## ADDED Requirements

### Requirement: Unified TunnelProvider Abstraction
`TunnelManager` MUST manage tunnels through a common `TunnelProvider` interface exposing provider capabilities, status transitions (`status_changed`, `retry_progress`), public URLs, and safe subprocess lifecycle management.

#### Scenario: Switching tunnel providers cleanly stops active tunnel
- **WHEN** the user switches the active tunnel provider in Preferences or the header control while a tunnel is active
- **THEN** `TunnelManager` SHALL stop the active provider process cleanly before activating the newly selected provider

### Requirement: Multi-Provider Support (Cloudflared, Ngrok, Tailscale, Local)
Sonar MUST support four tunnel providers: `CloudflaredProvider` (zero-account quick HTTPS tunnels via bundled `cloudflared tunnel --url`), `NgrokProvider` (supporting static `--url` domains, region selection, and saved named profiles), `TailscaleProvider` (`tailscale funnel` with clear sandbox/CLI availability diagnostics), and `LocalProvider` (displaying local loopback and detected LAN URLs with zero external dependencies).

#### Scenario: Zero-signup Cloudflare Quick Tunnel
- **WHEN** the user selects `Cloudflare Quick Tunnel` and clicks Start Tunnel
- **THEN** `CloudflaredProvider` SHALL spawn `cloudflared tunnel --url http://127.0.0.1:<port> --no-autoupdate`, parse the generated `https://*.trycloudflare.com` URL from process output, and surface it in the banner without requiring any auth token

#### Scenario: Ngrok static domain and profile configuration
- **WHEN** the user configures an ngrok static domain (`--url`) or region in a tunnel profile and starts `NgrokProvider`
- **THEN** `NgrokProvider` SHALL pass the configured `--url` and `--region` flags to `ngrok` and report the active endpoint URL

#### Scenario: Tailscale Funnel diagnostic when unavailable in sandbox
- **WHEN** the user checks or starts `TailscaleProvider` in an environment where `tailscale` or `tailscaled.sock` is inaccessible
- **THEN** `TailscaleProvider` SHALL report a clear diagnostic message explaining host setup or socket access rather than hanging or crashing

#### Scenario: Local / LAN mode works offline without tunnel binary
- **WHEN** `LocalProvider` is selected
- **THEN** Sonar SHALL immediately display `http://127.0.0.1:<port>` and available LAN IPv4 addresses as copyable endpoints without starting an external tunnel subprocess
