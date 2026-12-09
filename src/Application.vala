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
        
        public Application() {
            Object(
                application_id: Config.APP_ID,
                flags: ApplicationFlags.DEFAULT_FLAGS
            );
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

            // Apply persisted forwarding settings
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

            // Watch port changes for live server rebinding
            if (this.settings != null) {
                this.settings.changed["forwarded-port"].connect(() => {
                    this._restart_server_on_configured_port();
                });
                this.settings.changed["retention-days"].connect(this._apply_retention_settings);
                this.settings.changed["retention-max-count"].connect(this._apply_retention_settings);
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
            }
            
            this.window.present();
            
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
            this.server.stop();
            this.tunnel_manager.kill_all();
            base.shutdown();
        }
        
        private void _setup_actions() {
            // Quit action
            var quit_action = new SimpleAction("quit", null);
            quit_action.activate.connect(() => {
                this.quit();
            });
            this.add_action(quit_action);
            this.set_accels_for_action("app.quit", {"<primary>q"});
            
            // About action
            var about_action = new SimpleAction("about", null);
            about_action.activate.connect(this._on_about_action);
            this.add_action(about_action);
            
            // Preferences action
            var preferences_action = new SimpleAction("preferences", null);
            preferences_action.activate.connect(this._on_preferences_action);
            this.add_action(preferences_action);
            this.set_accels_for_action("app.preferences", {"<primary>comma"});
            
            // Clear requests action
            var clear_requests_action = new SimpleAction("clear-requests", null);
            clear_requests_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.clear_requests();
                }
            });
            this.add_action(clear_requests_action);
            this.set_accels_for_action("app.clear-requests", {"<primary>l"});
            
            // Copy URL action
            this.copy_url_action = new SimpleAction("copy-url", null);
            this.copy_url_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.copy_tunnel_url();
                }
            });
            this.add_action(this.copy_url_action);
            this.set_accels_for_action("app.copy-url", {"<primary>u"});
            
            // Initially disable copy URL action until tunnel is running
            this.copy_url_action.set_enabled(false);
            
            // Toggle tunnel action
            var toggle_tunnel_action = new SimpleAction("toggle-tunnel", null);
            toggle_tunnel_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.toggle_tunnel();
                }
            });
            this.add_action(toggle_tunnel_action);
            this.set_accels_for_action("app.toggle-tunnel", {"<primary>t"});
            
            // Refresh action
            var refresh_action = new SimpleAction("refresh", null);
            refresh_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.refresh_ui();
                }
            });
            this.add_action(refresh_action);
            this.set_accels_for_action("app.refresh", {"F5"});

            // Mock response action
            var mock_response_action = new SimpleAction("mock-response", null);
            mock_response_action.activate.connect(() => {
                this._on_mock_response_action();
            });
            this.add_action(mock_response_action);
            this.set_accels_for_action("app.mock-response", {"<primary>m"});
            
            // Toggle fullscreen action
            var fullscreen_action = new SimpleAction("toggle-fullscreen", null);
            fullscreen_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.toggle_fullscreen();
                }
            });
            this.add_action(fullscreen_action);
            this.set_accels_for_action("app.toggle-fullscreen", {"F11"});
            
            // View history action
            var view_history_action = new SimpleAction("view-history", null);
            view_history_action.activate.connect(() => {
                if (this.window != null) {
                    this.window.view_history();
                }
            });
            this.add_action(view_history_action);
            this.set_accels_for_action("app.view-history", {"<primary>h"});
            this.set_accels_for_action("app.about", {"F1"});

            // Statistics action
            var stats_action = new SimpleAction("statistics", null);
            stats_action.activate.connect(() => {
                if (this.window != null) {
                    var dialog = new StatisticsDialog(this.storage);
                    dialog.present(this.window);
                }
            });
            this.add_action(stats_action);
            this.set_accels_for_action("app.statistics", {"<primary><shift>s"});

            // Templates action
            var templates_action = new SimpleAction("templates", null);
            templates_action.activate.connect(() => {
                if (this.window != null) {
                    var dialog = new TemplatesDialog(this.storage, this.server.get_port());
                    dialog.notify_message.connect((msg) => this.window.show_toast(msg));
                    dialog.present(this.window);
                }
            });
            this.add_action(templates_action);
            this.set_accels_for_action("app.templates", {"<primary><shift>t"});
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
                var preferences = new PreferencesDialog(this.window, this.tunnel_manager, this.server, this.storage);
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