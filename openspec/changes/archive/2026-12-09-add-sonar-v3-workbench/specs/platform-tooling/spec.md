# Platform & Tooling Modernization Specification

## ADDED Requirements

### Requirement: GNOME 51 SDK Baseline and Clean Compilation
The build configuration MUST enforce GNOME 51 platform dependency minimums (`gtk4 >= 4.16`, `libadwaita-1 >= 1.8`, `gio-2.0 >= 2.84`, `--target-glib=2.84`, `json-glib-1.0 >= 1.8`, `libsoup-3.0 >= 3.4`, `gee-0.8 >= 0.20`, `libsecret-1 >= 0.21`, `gtksourceview-5 >= 5.12`) and compile with zero Vala compiler warnings.

#### Scenario: Meson configure enforces GNOME 51 dependency floors
- **WHEN** Meson configures the project inside the `org.gnome.Sdk//51` environment
- **THEN** all declared dependency minimum versions SHALL resolve successfully
- **AND** compiling `libsonar-core`, `libsonar-ui`, `sonar`, `sonar-cli`, and test executables SHALL succeed with zero Vala compiler warnings

#### Scenario: Modernized Libadwaita dialog and AppStream validation
- **WHEN** `MockResponseDialog` is presented or `meson test` validates packaging metadata
- **THEN** `MockResponseDialog` SHALL inherit from `Adw.Dialog` rather than `Adw.Window`
- **AND** `data/meson.build` SHALL validate AppStream metadata using `appstreamcli validate --no-net` instead of deprecated `appstream-util`

### Requirement: Headless Core and UI Library Separation
The build system MUST separate non-GTK backend logic (`libsonar-core`) from GTK4/Libadwaita/GtkSourceView presentation code (`libsonar-ui`) so CLI tools and headless unit tests link without GUI dependencies.

#### Scenario: Headless binary links without GTK dependencies
- **WHEN** Meson builds `sonar-cli` and core unit test binaries
- **THEN** those targets SHALL link against `libsonar-core` only without linking `gtk4`, `libadwaita-1`, or `gtksourceview-5`

### Requirement: Bundled Tunnel Tooling and Automated CI
The Flatpak manifests (`io.github.tobagin.sonar.yml` and `io.github.tobagin.sonar.devel.yml`) MUST bundle updated `ngrok` (`3.39.13`) and `cloudflared` (`2026.12.0`) binaries for `x86_64` and `aarch64`, and the repository MUST include a GitHub Actions CI workflow that runs Meson build and tests, alongside updated `openspec/project.md` documentation.

#### Scenario: All unit tests wired and executed in CI
- **WHEN** `meson test` or the GitHub Actions CI workflow runs
- **THEN** all existing and newly added test suites (including `test_import_export.vala`, `test_mock_server.vala`, `test_security.vala`, and `test_signature_validation.vala`) SHALL compile and execute automatically
- **AND** `openspec/project.md` SHALL accurately document the GNOME 51 runtime, dual-library architecture, multi-tunnel providers, and `sonar-cli` binary
