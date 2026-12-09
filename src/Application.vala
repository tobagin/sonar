/*
 * Main application class for Sonar webhook inspector.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {
    
    /**
     * The main Sonar application.
     */
    public class Application : Adw.Application {
        private MainWindow? window;
        private RequestStorage storage;
        private WebhookServer server;
        private TunnelManager tunnel_manager;
        private SimpleAction copy_url_action;
        private GLib.Settings? settings;
        private NotificationManager notification_manager;
        private McpHttpServer mcp_http_server;
        private TrayManager tray_manager;
        private bool is_quitting = false;
        private bool app_held = false;
        private bool launch_in_background = false;
        private bool initial_activation_done = false;
        
        public Application() {
            Object(
                application_id: Config.APP_ID,
                flags: ApplicationFlags.DEFAULT_FLAGS
            );
            this.add_main_option(
                "background", 'b', OptionFlags.NONE, OptionArg.NONE,
                _("Start minimized to the system tray"), null
            );
        }

        public override int handle_local_options(VariantDict options) {
            if (options.contains("background")) {
                this.launch_in_background = true;
            }
            return -1;
        }
        
        public override void startup() {
            base.startup();

            // Initialize core components
            this.storage = new RequestStorage();
            this.server = new WebhookServer(this.storage);
            this.tunnel_manager = new TunnelManager();

            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                this.settings = new GLib.Settings(Config.APP_ID);
            }

            // Load webhook signature secrets from keyring
            this.server.signature_manager.load_secrets_async.begin();

            // Apply persisted forwarding & desktop settings
            this._apply_forwarding_settings();
            ThemeManager.bind_settings(this.settings);
            this._apply_retention_settings();
            this.notification_manager = new NotificationManager(
                this, this.server, this.settings, () => this.window != null && this.window.is_active
            );

            // Start the webhook server on configured port
            int port = this.settings != null ? this.settings.get_int("forwarded-port") : 8000;
            try {
                this.server.start(port, "127.0.0.1");
                info(@"Webhook server started on http://127.0.0.1:$port");
            } catch (Error e) {
                critical("Failed to start webhook server: %s", e.message);
            }

            this.mcp_http_server = new McpHttpServer(
                this.storage, this.server.mock_manager, this.tunnel_manager, this.server
            );
            this._init_mcp_server();

            this.tray_manager = new TrayManager(this.tunnel_manager, this.mcp_http_server);
            this._connect_tray_signals();
            this.tray_manager.start(this.get_dbus_connection());

            // Watch port and MCP changes for live server rebinding
            if (this.settings != null) {
                this.settings.changed["forwarded-port"].connect(() => {
                    this._restart_server_on_configured_port();
                    this._on_mcp_port_settings_changed();
                });
                this.settings.changed["retention-days"].connect(this._apply_retention_settings);
                this.settings.changed["retention-max-count"].connect(this._apply_retention_settings);
                this.settings.changed["mcp-port"].connect(this._on_mcp_port_settings_changed);
                this.settings.changed["mcp-read-only"].connect(() => {
                    this.mcp_http_server.read_only = this.settings.get_boolean("mcp-read-only");
                });
                this.settings.changed["redaction-enabled"].connect(() => {
                    this.mcp_http_server.redact_default = this.settings.get_boolean("redaction-enabled");
                });
            }

            this._setup_actions();
            this._setup_resources();

            // Connect to tunnel status changes to update copy URL action
            this.tunnel_manager.status_changed.connect(this._on_tunnel_status_changed_for_actions);

            // Set initial state based on current tunnel status
            var initial_status = this.tunnel_manager.get_status();
            this._on_tunnel_status_changed_for_actions(initial_status);
        }
        
        public override void activate() {
            if (this.window == null) {
                this.window = new MainWindow(this, this.storage, this.server, this.tunnel_manager);
                this.window.close_request.connect(this._on_window_close_request);
                this.window.notify["visible"].connect(() => {
                    if (this.window != null && this.tray_manager != null) {
                        this.tray_manager.set_window_visible(this.window.visible);
                    }
                });
            }

            this.window.update_mcp_menu_label(this.mcp_http_server.is_running);

            bool run_bg = this.settings != null ? this.settings.get_boolean("run-in-background") : true;
            bool start_bg = this.settings != null && this.settings.settings_schema.has_key("start-in-background")
                ? this.settings.get_boolean("start-in-background")
                : false;
            bool hide_on_launch = !this.initial_activation_done && (this.launch_in_background || (run_bg && start_bg));
            this.initial_activation_done = true;

            if (hide_on_launch) {
                if (!this.app_held) { this.hold(); this.app_held = true; }
                this.window.set_visible(false);
                if (this.tray_manager != null) this.tray_manager.set_window_visible(false);
                return;
            }

            this.window.present();
            if (this.tray_manager != null) {
                this.tray_manager.set_window_visible(true);
            }
            
            // Check if this is a new version and show release notes automatically
            if (this._should_show_release_notes()) {
                // Small delay to ensure main window is fully presented
                Timeout.add(500, () => {
                    this._show_about_with_release_notes();
                    return false;
                });
            }
        }
        
        public override void shutdown() {
            info("Shutting down application...");
            if (this.tray_manager != null) {
                this.tray_manager.stop();
            }
            if (this.mcp_http_server != null) {
                this.mcp_http_server.stop();
            }
            this.server.stop();
            this.tunnel_manager.kill_all();
            base.shutdown();
        }
        
        private void _add_action(string name, owned SimpleActionActivateCallback cb, string? accel = null) {
            var act = new SimpleAction(name, null);
            act.activate.connect(() => cb(act, null));
            this.add_action(act);
            if (accel != null) {
                this.set_accels_for_action(@"app.$name", { accel });
            }
        }

        private void _setup_actions() {
            this._add_action("quit", (a, p) => this._quit_application(), "<primary>q");
            this._add_action("about", (a, p) => this._on_about_action(), "F1");
            this._add_action("preferences", (a, p) => this._on_preferences_action(), "<primary>comma");
            this._add_action("toggle-mcp", (a, p) => this._toggle_mcp_server(), "<primary><shift>m");
            this._add_action("clear-requests", (a, p) => {
                if (this.window != null) this.window.clear_requests();
            }, "<primary>l");

            this.copy_url_action = new SimpleAction("copy-url", null);
            this.copy_url_action.activate.connect(() => {
                if (this.window != null) this.window.copy_tunnel_url();
            });
            this.add_action(this.copy_url_action);
            this.set_accels_for_action("app.copy-url", {"<primary>u"});
            this.copy_url_action.set_enabled(false);

            this._add_action("toggle-tunnel", (a, p) => {
                if (this.window != null) this.window.toggle_tunnel();
            }, "<primary>t");
            this._add_action("refresh", (a, p) => {
                if (this.window != null) this.window.refresh_ui();
            }, "F5");
            this._add_action("mock-response", (a, p) => this._on_mock_response_action(), "<primary>m");
            this._add_action("toggle-fullscreen", (a, p) => {
                if (this.window != null) this.window.toggle_fullscreen();
            }, "F11");
            this._add_action("view-history", (a, p) => {
                if (this.window != null) this.window.view_history();
            }, "<primary>h");
            this._add_action("statistics", (a, p) => {
                if (this.window != null) new StatisticsDialog(this.storage).present(this.window);
            }, "<primary><shift>s");
            this._add_action("templates", (a, p) => {
                if (this.window != null) {
                    var dialog = new TemplatesDialog(this.storage, this.server.get_port());
                    dialog.notify_message.connect((msg) => this.window.show_toast(msg));
                    dialog.present(this.window);
                }
            }, "<primary><shift>t");
        }

        private void _apply_forwarding_settings() {
            if (this.settings == null) {
                return;
            }
            this.server.set_forwarding_enabled(this.settings.get_boolean("forwarding-enabled"));
            this.server.set_preserve_method(this.settings.get_boolean("forwarding-preserve-method"));
            this.server.set_forward_headers(this.settings.get_boolean("forwarding-headers"));

            var urls = new Gee.ArrayList<string>();
            foreach (var u in this.settings.get_strv("forwarding-urls")) {
                if (u.strip().length > 0) {
                    urls.add(u.strip());
                }
            }
            this.server.set_forward_urls(urls);
        }

        private void _apply_retention_settings() {
            if (this.settings == null) return;
            this.storage.set_retention_policy(
                this.settings.get_int("retention-days"),
                this.settings.get_int("retention-max-count")
            );
        }

        private void _connect_tray_signals() {
            this.tray_manager.toggle_window_requested.connect(() => {
                if (this.window != null && this.window.visible) {
                    if (!this.app_held) { this.hold(); this.app_held = true; }
                    this.window.set_visible(false);
                } else {
                    this.activate();
                }
            });
            this.tray_manager.toggle_tunnel_requested.connect(() => {
                if (this.window != null) this.window.toggle_tunnel();
            });
            this.tray_manager.copy_tunnel_url_requested.connect(() => {
                string? url = this.tunnel_manager.get_public_url();
                if (url != null) this._copy_text_clipboard(url);
            });
            this.tray_manager.provider_selected.connect((pid) => {
                if (!this.tunnel_manager.is_active()) {
                    this.tunnel_manager.set_active_provider(pid);
                }
            });
            this.tray_manager.toggle_mcp_requested.connect(this._toggle_mcp_server);
            this.tray_manager.copy_mcp_url_requested.connect(() => {
                this._copy_text_clipboard(this.mcp_http_server.get_endpoint_url());
            });
            this.tray_manager.preferences_requested.connect(() => {
                this.activate();
                this._on_preferences_action();
            });
            this.tray_manager.quit_requested.connect(this._quit_application);
        }

        private void _copy_text_clipboard(string text) {
            var display = Gdk.Display.get_default();
            if (display != null) display.get_clipboard().set_text(text);
        }

        private bool _on_window_close_request() {
            if (this.is_quitting) return false;
            bool run_bg = this.settings != null ? this.settings.get_boolean("run-in-background") : true;
            if (!run_bg) {
                this._quit_application();
                return false;
            }
            if (!this.app_held) { this.hold(); this.app_held = true; }
            if (this.window != null) this.window.set_visible(false);
            if (this.tray_manager != null) this.tray_manager.set_window_visible(false);
            return true;
        }

        private void _quit_application() {
            this.is_quitting = true;
            if (this.app_held) { this.release(); this.app_held = false; }
            if (this.tray_manager != null) this.tray_manager.stop();
            this.quit();
        }

        private void _init_mcp_server() {
            this.mcp_http_server.status_changed.connect(() => {
                Idle.add(() => {
                    if (this.window != null) {
                        this.window.update_mcp_menu_label(this.mcp_http_server.is_running);
                    }
                    return Source.REMOVE;
                });
            });
            if (this.settings == null) return;
            this.mcp_http_server.read_only = this.settings.get_boolean("mcp-read-only");
            this.mcp_http_server.redact_default = this.settings.get_boolean("redaction-enabled");
            if (this.settings.get_boolean("mcp-autostart")) {
                this._start_mcp_server(false);
            }
        }

        private void _on_mcp_port_settings_changed() {
            if (this.mcp_http_server.is_running) {
                this._start_mcp_server(true);
            }
        }

        private void _start_mcp_server(bool notify_toast) {
            int mcp_port = this.settings != null ? this.settings.get_int("mcp-port") : 8765;
            int webhook_port = this.server.get_is_running()
                ? this.server.get_port()
                : (this.settings != null ? this.settings.get_int("forwarded-port") : 8000);
            try {
                this.mcp_http_server.start(mcp_port, webhook_port);
                if (notify_toast && this.window != null && this.window.visible) {
                    this.window.show_toast(@"MCP server listening on $(this.mcp_http_server.get_endpoint_url())");
                }
            } catch (Error e) {
                warning("Failed to start local MCP server on port %d: %s", mcp_port, e.message);
                if (this.window != null && this.window.visible) {
                    this.window.show_toast(@"MCP server unavailable: $(e.message)");
                }
            }
        }

        private void _toggle_mcp_server() {
            if (this.mcp_http_server.is_running) {
                this.mcp_http_server.stop();
                if (this.window != null && this.window.visible) {
                    this.window.show_toast(_("MCP server stopped"));
                }
            } else {
                this._start_mcp_server(true);
            }
        }

        private void _restart_server_on_configured_port() {
            if (this.settings == null) {
                return;
            }
            int new_port = this.settings.get_int("forwarded-port");
            if (new_port == this.server.get_port() && this.server.get_is_running()) {
                return;
            }

            bool was_tunnel_active = this.tunnel_manager.is_active();
            if (was_tunnel_active) {
                this.tunnel_manager.stop();
            }

            this.server.stop();
            try {
                this.server.start(new_port, "127.0.0.1");
                info(@"Webhook server restarted on http://127.0.0.1:$new_port");
                if (this.window != null) {
                    this.window.show_toast(@"Listening on port $new_port");
                    this.window.refresh_ui();
                }
                if (was_tunnel_active) {
                    this.tunnel_manager.start_async.begin(new_port, "http");
                }
            } catch (Error e) {
                warning("Failed to restart server on port %d: %s", new_port, e.message);
                if (this.window != null) {
                    this.window.show_toast(@"Port $new_port unavailable: $(e.message)");
                }
            }
        }
        
        private void _setup_resources() {
            string[] resource_paths = {
                "/app/share/sonar/sonar-resources.gresource",
                "/usr/share/sonar/sonar-resources.gresource",
                GLib.Path.build_filename(Environment.get_current_dir(), "data", "sonar-resources.gresource")
            };

            foreach (var resource_path in resource_paths) {
                var file = File.new_for_path(resource_path);
                if (file.query_exists()) {
                    try {
                        var resource = Resource.load(resource_path);
                        resources_register(resource);
                        break;
                    } catch (Error e) {
                        continue;
                    }
                }
            }
        }

        private bool _should_show_release_notes() {
            if (this.settings == null) {
                return false;
            }
            string last_version = this.settings.get_string("last-version-shown");
            string current_version = Config.VERSION;

            if (last_version == "" || last_version != current_version) {
                this.settings.set_string("last-version-shown", current_version);
                return true;
            }
            return false;
        }

        private void _show_about_with_release_notes() {
            this._on_about_action();
            Timeout.add(300, () => {
                this._simulate_tab_navigation();
                Timeout.add(200, () => {
                    this._simulate_enter_activation();
                    return Source.REMOVE;
                });
                return Source.REMOVE;
            });
        }

        private void _simulate_tab_navigation() {
            if (this.window != null) {
                var focused = this.window.get_focus();
                if (focused != null && focused.get_parent() != null) {
                    focused.get_parent().child_focus(Gtk.DirectionType.TAB_FORWARD);
                }
            }
        }

        private void _simulate_enter_activation() {
            if (this.window != null) {
                var focused = this.window.get_focus();
                if (focused != null) {
                    if (focused is Gtk.Button) {
                        ((Gtk.Button) focused).activate();
                    } else {
                        focused.activate_default();
                    }
                }
            }
        }
        
        private void _on_about_action() {
            info("About action activated");
            if (this.window != null) {
                AboutDialogHelper.present(this.window);
            }
        }
        
        private void _on_tunnel_status_changed_for_actions(TunnelStatus status) {
            // Update copy URL action enabled state based on tunnel status
            this.copy_url_action.set_enabled(status.active && status.public_url != null);
        }
        
        private void _on_preferences_action() {
            if (this.window != null) {
                var preferences = new PreferencesDialog(
                    this.window, this.tunnel_manager, this.server, this.storage, this.mcp_http_server
                );
                preferences.present(this.window);
            }
        }

        private void _on_mock_response_action() {
            if (this.window != null) {
                var dialog = new MockResponseDialog(this.server.mock_manager);
                dialog.present(this.window);
            }
        }
    }
    
    /**
     * Main entry point.
     */
    public static int main(string[] args) {
        var app = new Sonar.Application();
        return app.run(args);
    }
}