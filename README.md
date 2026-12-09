# Sonar

A modern desktop webhook inspector for developers.

<div align="center">

![Sonar Application](data/screenshots/main-window-tunnel-started.png)

<a href="https://flathub.org/en/apps/io.github.tobagin.sonar"><img src="https://flathub.org/api/badge" height="110" alt="Get it on Flathub"></a>
<a href="https://ko-fi.com/tobagin"><img src="data/kofi_button.png" height="82" alt="Support me on Ko-Fi"></a>

</div>

## 🎉 Version 3.0.0 - Webhook Workbench, Multi-Tunnels & Built-in MCP

**Sonar 3.0.0** transforms Sonar into a full local-first webhook workbench with zero-signup tunnels, rule-based mocking, schema codegen, privacy redaction, WebSocket/SSE capture, system tray background operation, and a built-in local MCP server.

### 🆕 What's New in 3.0.0

- **Workbench Inspector & Replay**: Responsive `Adw.NavigationSplitView`, syntax-highlighted payloads, collapsible JSON tree, JWT/Base64/form decoding, editable composer replay, and batch replay.
- **Pluggable Tunnel Providers**: Zero-account **Cloudflare** (`cloudflared`), **ngrok** with static domains/regions/profiles, sandboxed **Tailscale Funnel** (with browser sign-in and auth key support), offline **Local / LAN Only** mode, and a header-bar provider switcher.
- **Mock & Chaos Engine**: Ordered conditional rules, dynamic payload interpolation, async response delays, and failure-then-success retry sequences.
- **Path-Based Forwarding & Schema Codegen**: Forward `/stripe/*` or custom globs to distinct local ports with response/latency inspection, detect JSON schema drift, and generate TypeScript, Python, Go, Rust, or Vala types.
- **Built-in Local MCP Server & System Tray**: Expose 20 MCP tools (webhook search/wait/diff/signature verification, forwarding inspection, mock/chaos rules, replay/ad-hoc send, schema/codegen, tunnel provider switching/configuration/start/stop, and secret redaction) over localhost Streamable HTTP (`http://127.0.0.1:8765/mcp`, toggled via `Ctrl+Shift+M`), and keep tunnels and MCP active with **Run / Start in Background** (`--background`) and system tray controls.
- **Privacy, Collections & Protocols**: Sensitive data redaction mode, named collections & tags, automatic history retention (preserving starred items), configurable background notifications, Light/Dark/System themes, and WebSocket/SSE inspection.

For detailed release notes and version history, see [CHANGELOG.md](CHANGELOG.md).

## Features

### Core Features
- **Native Experience**: Built with Vala, GTK4, and Libadwaita for a native GNOME feel.
- **Request Inspection**: Detailed breakdown of HTTP headers, payload, and query params.
- **Search & Filter**: Powerful filtering by method, content-type, and full-text search.

### User Experience
- **Request Replay**: Resend any captured webhook to custom URLs.
- **Templates**: Save requests as reusable templates for testing.
- **Keyboard Shortcuts**: Comprehensive shortcuts for productivity (`Ctrl+?`).
- **Dark Mode**: Fully supports system-wide dark theme preference.

### Security
- **Encrypted Storage**: Credentials never stored in plain text.
- **DoS Protection**: Built-in rate limiting traversal protection.
- **Safe Forwarding**: SSRF prevention and signature validation.

## Building from Source

### Flatpak (Recommended)

#### Development Version
```bash
# Clone the repository
git clone https://github.com/tobagin/sonar.git
cd sonar

# Build and install development version
./scripts/build.sh --dev --install
flatpak run io.github.tobagin.sonar.Devel
```

### From Source

**Requirements:** Vala, GTK4, Libadwaita, GtkSourceView 5, Blueprint Compiler, libsoup 3.0, json-glib, libgee, libsecret, Meson.

```bash
git clone https://github.com/tobagin/sonar.git
cd sonar
meson setup builddir
meson compile -C builddir
meson install -C builddir
```


## Usage

### Basic Usage

Launch Sonar from your applications menu or run:
```bash
flatpak run io.github.tobagin.sonar.Devel
```

1.  **Start Tunnel**: Pick a provider from the header bar (Cloudflare needs no signup, or choose ngrok / Tailscale Funnel / Local / LAN Only) and click **Start Tunnel** (or **Start Endpoint** for Local).
2.  **Configure**: Copy the generated endpoint URL into your webhook provider or local test client.
3.  **Inspect**: Watch HTTP, WebSocket (`/ws`), and SSE requests arrive in real-time with automatic signature checks and payload decoding.

### Local MCP Server & Background Mode

Sonar includes a built-in, localhost-only Streamable HTTP MCP server (`127.0.0.1:8765/mcp` by default) exposing 20 tools for request search/wait/diff/signature verification, forwarding status, mock/chaos rules, replay and ad-hoc HTTP sends, JSON Schema & typed codegen, tunnel provider switching/configuration/start/stop, and secret redaction. Start or stop it from the main menu (**Start MCP Server** / **Stop MCP Server**), the system tray menu, `Ctrl+Shift+M`, or **Preferences -> MCP**:

```json
{
  "mcpServers": {
    "sonar": {
      "url": "http://127.0.0.1:8765/mcp"
    }
  }
}
```

- Enable **Start MCP on Startup** in **Preferences -> MCP**, customize its port, switch on **Read-Only Mode**, inspect live tool invocations, and copy the client configuration snippet in one click.
- **Run in Background** (enabled by default in **Preferences -> Desktop**) minimizes Sonar to the system tray when closing the window so active tunnels and the MCP endpoint stay online while you work. Enable **Start in Background** (or launch with `--background`) to start directly in the system tray, and use tray actions or `Ctrl+Q` / **Quit** to exit completely.

### Mocking Responses

1.  Open the menu and select **Mock Response** (or press `Ctrl+M`).
2.  Enable mocking and configure the desired status code and body.
3.  Incoming requests will now receive your simulated response.

### Keyboard Shortcuts

- `Ctrl+T` - Start/Stop Tunnel
- `Ctrl+Shift+M` - Start/Stop MCP Server
- `Ctrl+U` - Copy Public URL
- `Ctrl+L` - Clear Requests
- `Ctrl+H` - Toggle History
- `Ctrl+M` - Mock Response Dialog
- `Ctrl+,` - Preferences
- `F1` - About

## Architecture

Sonar is built using modern GNOME technologies:

- **Vala**: For high performance and type safety.
- **GTK4 / Libadwaita**: For the user interface.
- **libsoup 3**: For robust HTTP server/client capabilities.
- **JSON-GLib**: For efficient JSON parsing and generation.

## Privacy & Security

Sonar is designed to respect your privacy and security:

- **Local First**: All request data is stored locally on your machine.
- **Encrypted Secrets**: Auth tokens are stored in the system keyring.
- **Sandboxed**: Distributed as a Flatpak with strict permissions.

## Contributing

Contributions are welcome! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

- Reporting Bugs: [GitHub Issues](https://github.com/tobagin/sonar/issues)
- Discussions: [GitHub Discussions](https://github.com/tobagin/sonar/discussions)

## License

Sonar is licensed under the [GNU General Public License v3.0](LICENSE).

## Acknowledgments

- **Cloudflare (`cloudflared`)**, **ngrok**, and **Tailscale**: For providing tunnel provider backends.
- **The GNOME Project**: For **GTK4**, **Libadwaita**, **GtkSourceView**, **libsoup**, **libsecret**, **JSON-GLib**, and **Libgee**.
- **Vala** and **Blueprint Compiler**: For the programming language and declarative UI tooling.

## Screenshots

| Main Window | Tunnel Started | Received Requests |
|-------------|----------------|-------------------|
| ![Main Window](data/screenshots/main-window-start-tunnel.png) | ![Tunnel Started](data/screenshots/main-window-tunnel-started.png) | ![Received Requests](data/screenshots/received-requests.png) |

| History View | Clear Data | About Dialog |
|-------------|----------------|-------------|
| ![History](data/screenshots/history.png) | ![Clear Data](data/screenshots/clear-data.png) | ![About](data/screenshots/about.png) |

---

**Sonar** - A modern desktop webhook inspector for developers.