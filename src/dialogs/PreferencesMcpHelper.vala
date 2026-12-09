/*
 * Local MCP Server preferences tab controller for PreferencesDialog.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Manages Local MCP Server toggle, port, read-only mode, client snippets,
     * exposed tools list, and recent tool activity in PreferencesDialog.
     */
    public class PreferencesMcpHelper : GLib.Object {
        private struct ToolInfo {
            public string name;
            public string description;
            public bool is_write;
        }

        private const ToolInfo[] TOOLS = {
            { "list_requests", "Search and filter captured webhooks (method, path, provider, event_type, query)", false },
            { "get_request", "Get full details for a captured webhook with optional secret redaction", false },
            { "wait_for_request", "Wait for the next matching incoming webhook up to 60s", false },
            { "diff_requests", "Compare metadata, headers, query params, and JSON body of two requests", false },
            { "verify_signature", "Verify a captured webhook signature against saved profiles", false },
            { "list_mock_rules", "List configured mock and chaos response rules", false },
            { "infer_schema", "Infer JSON Schema from captured payloads", false },
            { "generate_types", "Generate typed structs (TS, Python, Go, Rust, Vala)", false },
            { "get_tunnel_status", "Get active tunnel provider status and public URL", false },
            { "list_tunnel_providers", "List tunnel providers, availability, versions, and config", false },
            { "get_forwarding_status", "Get forwarding state, default URLs, and routing rules", false },
            { "replay_request", "Replay a captured webhook to a target URL", true },
            { "send_request", "Send an ad-hoc HTTP request to a target URL", true },
            { "clear_requests", "Clear all live captured requests from the window", true },
            { "upsert_mock_rule", "Create or update a mock or chaos response rule", true },
            { "delete_mock_rule", "Delete a mock response rule by ID", true },
            { "switch_tunnel_provider", "Switch the active tunnel provider when stopped", true },
            { "configure_tunnel_provider", "Configure ngrok or Tailscale options without exposing secrets", true },
            { "start_tunnel", "Start the active or requested tunnel provider", true },
            { "stop_tunnel", "Stop the currently active tunnel", true }
        };

        private unowned Adw.PreferencesDialog dialog;
        private WebhookServer webhook_server;
        private McpHttpServer? mcp_server;
        private GLib.Settings? settings;

        private unowned Adw.SwitchRow autostart_switch;
        private unowned Adw.ActionRow status_row;
        private unowned Label status_label;
        private unowned Button toggle_button;
        private unowned SpinButton port_spin;
        private unowned Adw.SwitchRow readonly_switch;
        private unowned Adw.ActionRow endpoint_row;
        private unowned Button copy_url_button;
        private unowned Button copy_http_config_button;
        private unowned Button clear_activity_button;
        private unowned ListBox activity_list;
        private unowned Adw.ExpanderRow tools_expander;

        private Gee.ArrayList<Label> write_tool_badges;
        private ulong status_hid = 0;
        private ulong activity_hid = 0;
        private ulong cleared_hid = 0;

        public PreferencesMcpHelper(
            Adw.PreferencesDialog dialog,
            WebhookServer webhook_server,
            McpHttpServer? mcp_server,
            GLib.Settings? settings,
            Adw.SwitchRow autostart_switch,
            Adw.ActionRow status_row,
            Label status_label,
            Button toggle_button,
            SpinButton port_spin,
            Adw.SwitchRow readonly_switch,
            Adw.ActionRow endpoint_row,
            Button copy_url_button,
            Button copy_http_config_button,
            Button clear_activity_button,
            ListBox activity_list,
            Adw.ExpanderRow tools_expander
        ) {
            this.dialog = dialog;
            this.webhook_server = webhook_server;
            this.mcp_server = mcp_server;
            this.settings = settings;
            this.autostart_switch = autostart_switch;
            this.status_row = status_row;
            this.status_label = status_label;
            this.toggle_button = toggle_button;
            this.port_spin = port_spin;
            this.readonly_switch = readonly_switch;
            this.endpoint_row = endpoint_row;
            this.copy_url_button = copy_url_button;
            this.copy_http_config_button = copy_http_config_button;
            this.clear_activity_button = clear_activity_button;
            this.activity_list = activity_list;
            this.tools_expander = tools_expander;
            this.write_tool_badges = new Gee.ArrayList<Label>();

            this._load_state();
            this._build_tools_list();
            this._connect_signals();
            this._sync_status_ui();
            this._sync_tools_readonly_ui();
            this._reload_activity();
        }

        private void _load_state() {
            if (this.settings != null) {
                this.settings.bind("mcp-autostart", this.autostart_switch, "active", SettingsBindFlags.DEFAULT);
                this.settings.bind("mcp-port", this.port_spin, "value", SettingsBindFlags.DEFAULT);
                this.settings.bind("mcp-read-only", this.readonly_switch, "active", SettingsBindFlags.DEFAULT);
            } else if (this.mcp_server != null) {
                this.autostart_switch.set_active(false);
                this.port_spin.set_value(this.mcp_server.port);
                this.readonly_switch.set_active(this.mcp_server.read_only);
            }
        }

        private void _build_tools_list() {
            foreach (var t in TOOLS) {
                var row = new Adw.ActionRow();
                row.set_title(t.name);
                row.set_subtitle(t.description);
                if (t.is_write) {
                    var badge = new Label(_("Blocked in read-only"));
                    badge.set_valign(Align.CENTER);
                    badge.add_css_class("caption");
                    badge.add_css_class("dim-label");
                    row.add_suffix(badge);
                    this.write_tool_badges.add(badge);
                }
                this.tools_expander.add_row(row);
            }
        }

        private void _connect_signals() {
            this.port_spin.value_changed.connect(() => this._sync_endpoint_row());
            this.readonly_switch.notify["active"].connect(() => this._sync_tools_readonly_ui());
            this.toggle_button.clicked.connect(this._on_toggle_mcp_clicked);

            this.copy_url_button.clicked.connect(() => {
                string url = @"http://127.0.0.1:$((int) this.port_spin.get_value())/mcp";
                this._copy_and_toast(url, _("Copied MCP endpoint URL"));
            });
            this.copy_http_config_button.clicked.connect(() => {
                this._copy_and_toast(this._build_http_config(), _("Copied HTTP MCP client config"));
            });
            this.clear_activity_button.clicked.connect(() => {
                if (this.mcp_server != null) {
                    this.mcp_server.clear_activity();
                }
            });

            if (this.mcp_server != null) {
                this.status_hid = this.mcp_server.status_changed.connect(() => {
                    Idle.add(() => {
                        this._sync_status_ui();
                        return Source.REMOVE;
                    });
                });
                this.activity_hid = this.mcp_server.activity_logged.connect((entry) => {
                    Idle.add(() => {
                        this._reload_activity();
                        return Source.REMOVE;
                    });
                });
                this.cleared_hid = this.mcp_server.activity_cleared.connect(() => {
                    Idle.add(() => {
                        this._reload_activity();
                        return Source.REMOVE;
                    });
                });
                this.dialog.closed.connect(this._disconnect_server_signals);
            }
        }

        private void _disconnect_server_signals() {
            if (this.mcp_server == null) return;
            if (this.status_hid != 0) {
                this.mcp_server.disconnect(this.status_hid);
                this.status_hid = 0;
            }
            if (this.activity_hid != 0) {
                this.mcp_server.disconnect(this.activity_hid);
                this.activity_hid = 0;
            }
            if (this.cleared_hid != 0) {
                this.mcp_server.disconnect(this.cleared_hid);
                this.cleared_hid = 0;
            }
        }

        private void _on_toggle_mcp_clicked() {
            if (this.mcp_server == null) return;
            if (this.mcp_server.is_running) {
                this.mcp_server.stop();
                return;
            }
            int p = (int) this.port_spin.get_value();
            int forbidden = this.webhook_server.get_is_running() ? this.webhook_server.get_port() : -1;
            try {
                this.mcp_server.start(p, forbidden);
            } catch (Error e) {
                this.dialog.add_toast(new Adw.Toast(@"MCP server unavailable: $(e.message)"));
            }
        }

        private void _sync_status_ui() {
            this._sync_endpoint_row();
            this.status_label.remove_css_class("success");
            this.status_label.remove_css_class("error");
            this.status_label.remove_css_class("dim-label");

            bool running = this.mcp_server != null && this.mcp_server.is_running;
            this.toggle_button.set_icon_name(running ? "media-playback-stop-symbolic" : "media-playback-start-symbolic");
            this.toggle_button.set_tooltip_text(running ? _("Stop MCP Server") : _("Start MCP Server"));
            this.toggle_button.set_sensitive(this.mcp_server != null);

            if (this.mcp_server != null && this.mcp_server.last_error != null) {
                this.status_label.set_label(_("Error"));
                this.status_label.add_css_class("error");
                this.status_row.set_subtitle(this.mcp_server.last_error);
                this.status_row.set_tooltip_text(this.mcp_server.last_error);
            } else if (this.mcp_server != null && this.mcp_server.is_running) {
                this.status_label.set_label(_("Running"));
                this.status_label.add_css_class("success");
                this.status_row.set_subtitle(@"Listening on $(this.mcp_server.get_endpoint_url()) · Localhost only");
                this.status_row.set_tooltip_text(null);
            } else {
                this.status_label.set_label(_("Stopped"));
                this.status_label.add_css_class("dim-label");
                this.status_row.set_subtitle(_("Localhost only — never exposed via tunnels"));
                this.status_row.set_tooltip_text(null);
            }
        }

        private void _sync_endpoint_row() {
            int p = (this.mcp_server != null && this.mcp_server.is_running)
                ? this.mcp_server.port
                : (int) this.port_spin.get_value();
            this.endpoint_row.set_subtitle(@"http://127.0.0.1:$p/mcp");
        }

        private void _sync_tools_readonly_ui() {
            bool ro = this.readonly_switch.get_active();
            foreach (var badge in this.write_tool_badges) {
                badge.set_visible(ro);
            }
            this.tools_expander.set_subtitle(
                ro ? _("11 tools available (read-only mode)") : _("20 tools available")
            );
        }

        private void _reload_activity() {
            Widget? child = this.activity_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.activity_list.remove(child);
                child = next;
            }

            if (this.mcp_server == null || this.mcp_server.recent_activity.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No MCP tool calls yet"));
                empty_row.set_subtitle(_("Tool invocations from connected agents appear here"));
                this.activity_list.append(empty_row);
                this.clear_activity_button.set_sensitive(false);
                return;
            }

            this.clear_activity_button.set_sensitive(true);
            foreach (var entry in this.mcp_server.recent_activity) {
                var row = new Adw.ActionRow();
                row.set_title(@"$(entry.tool_name)");
                row.set_subtitle(@"$(entry.timestamp_str) · $(entry.summary)");
                var icon = new Image.from_icon_name(
                    entry.success ? "emblem-ok-symbolic" : "dialog-warning-symbolic"
                );
                icon.set_valign(Align.CENTER);
                icon.add_css_class(entry.success ? "success" : "warning");
                row.add_suffix(icon);
                this.activity_list.append(row);
            }
        }

        private string _build_http_config() {
            int p = (int) this.port_spin.get_value();
            return "{\n  \"mcpServers\": {\n    \"sonar\": {\n      \"url\": \"http://127.0.0.1:%d/mcp\"\n    }\n  }\n}\n".printf(p);
        }

        private void _copy_and_toast(string text, string message) {
            var display = Gdk.Display.get_default();
            if (display != null) {
                display.get_clipboard().set_text(text);
            }
            this.dialog.add_toast(new Adw.Toast(message));
        }
    }
}
