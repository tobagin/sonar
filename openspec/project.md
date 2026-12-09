# Project Context

## Purpose
Sonar is a modern desktop webhook inspector for developers. It provides a native GTK4/Libadwaita application with a built-in localhost Streamable HTTP MCP server and system tray background mode for capturing, inspecting, mocking, replaying, and forwarding webhook requests during development.

**Key Goals:**
- Simplify webhook debugging and testing during development
- Support pluggable public tunnel providers (`ngrok`, `cloudflared`, `tailscale`) plus local/LAN capture
- Offer real-time webhook capture with syntax-highlighted inspection, provider detection, and signature verification
- Deliver a native GNOME experience with modern GTK4 and Libadwaita
- Support rule-based mocking, editable request replay, schema inference, codegen, and a built-in localhost Streamable HTTP MCP server + system tray background mode

## Tech Stack

**Core Technologies:**
- **Vala** (`0.56.19+`, `--target-glib=2.84`) - Primary programming language
- **GTK4** (`>= 4.16`) - UI toolkit for the native desktop interface
- **Libadwaita** (`>= 1.8`) - GNOME design patterns and modern adaptive UI components
- **GtkSourceView 5** (`>= 5.12`) - Syntax-highlighted payload and response editors/viewers
- **Blueprint** (`blueprint-compiler`) - Modern UI definition language (compiles to GTK XML)
- **Meson** (`>= 1.0.0`) - Build system

**Key Libraries:**
- **libsoup 3.0** (`>= 3.4`) - HTTP/WebSocket server and client library
- **json-glib 1.0** (`>= 1.8`) - JSON parsing and serialization
- **libgee 0.8** (`>= 0.20`) - Collection library for data structures
- **GIO 2.0** (`>= 2.84`) - Input/output, GSettings, and application framework
- **libsecret-1** (`>= 0.21`) - GNOME Keyring encrypted credential storage

**Architecture Separation (`src/meson.build`):**
- **`libsonar-core`**: Headless static library containing models, managers, tunnel providers, validation/export/import/signature/schema utilities (no GTK dependency)
- **`libsonar-ui`**: Desktop UI library depending on `libsonar-core`, GTK4, Libadwaita, and GtkSourceView 5 (`MainWindow`, components, dialogs, row/inspector widgets)
- **`sonar`**: Desktop GTK4/Libadwaita application binary with built-in localhost HTTP MCP server and system tray integration

**Distribution:**
- **Flatpak** - Primary distribution method (sandboxed via Flathub)
- **GNOME Platform 51** - Runtime environment (`org.gnome.Platform//51` / `org.gnome.Sdk//51`)
- **ngrok** (`3.39.13`) & **cloudflared** (`2026.12.0`) - Bundled tunnel binaries

## Project Conventions

### Code Style
- **File Size Limit**: No Vala source file should exceed 500 lines of code
- **Compiler Hygiene**: Builds MUST compile with zero Vala compiler warnings
- **Modular Organization**: Code organized by feature/responsibility in `src/models/`, `src/managers/`, `src/components/`, `src/dialogs/`, and `src/utils/`
- **Naming**: Follow `openspec/specs/vala-naming` (PascalCase filenames matching primary class, `snake_case` methods, `PascalCase` classes)
- **Documentation**: Public methods and classes should have doc comments
- **UI Files**: Use Blueprint (`.blp`) files in `data/ui/`, compiled via `data/ui/meson.build`

### Architecture Patterns
- **GNOME Application Pattern**: Follows `Adw.Application`, `Adw.ApplicationWindow`, and `Adw.Dialog` best practices
- **Headless/UI Separation**: Core logic never imports `Gtk`, `Adw`, or `GtkSource`
- **Model-View Separation**: Data models and storage separated from UI components
- **Signal-Based Communication**: GLib/GTK signals and post-construction component initialization to prevent GObject circular references
- **Persistent Storage**: Atomic JSON file storage in `$XDG_DATA_HOME/sonar/` and `GSettings`
- **Encrypted Secrets**: Auth tokens and webhook secrets stored via `libsecret` in GNOME Keyring

### Testing Strategy
- **Unit & Integration Tests**: Written in Vala using GLib Test (`GLib.Test`) and executed with `meson test` (`tests/meson.build`)
- **Test Isolation**: All storage/config tests pass temporary directories so host user data is never mutated
- **Metadata Validation**: `desktop-file-validate`, `glib-compile-schemas --strict`, and `appstreamcli validate --no-net`
- **Flatpak SDK Verification**: Build and test inside `org.gnome.Sdk//51` (`--share=network` for loopback HTTP tests)

### Git Workflow
- **Main Branch**: `main` (stable releases)
- **Development Profile**: `-Dprofile=development` (`io.github.tobagin.sonar.Devel`)
- **Build Scripts**: `./scripts/build.sh` (production Flatpak) and `./scripts/build.sh --dev` (development Flatpak)
- **CI**: `.github/workflows/ci.yml` runs Meson configure, compile, and `meson test` on pushes and PRs

## Constraints
- **File Size**: Every `.vala` file `<= 500` lines
- **Flatpak Sandboxing**: Network access via `--share=network`, secrets via `--talk-name=org.freedesktop.secrets`, files via portals
- **License**: GPL-3.0-or-later
