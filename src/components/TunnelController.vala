/*
 * Tunnel controller component for managing tunnel state and UI.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Controls tunnel starting/stopping and status UI synchronization.
     */
    public class TunnelController : GLib.Object {
        private Banner status_banner;
        private StatusPage empty_page;
        private Button setup_token_button;
        private Box start_tunnel_container;
        private Button start_tunnel_button;
        private Gtk.Spinner tunnel_spinner;
        private Button copy_url_button;
        private Button stop_tunnel_button;
        private Banner stop_tunnel_banner;
        private Box tunnel_controls;
        private Label url_label;
        private TunnelManager tunnel_manager;
        private WebhookServer server;
        private RequestStorage storage;
        private string? pending_auth_url = null;
        private Cancellable? start_cancellable = null;
        private unowned MenuButton? provider_menu_button = null;
        private SimpleAction? provider_action = null;
        private unowned Gtk.Window? parent_window = null;

        public signal void show_error_dialog(string title, string message);
        public signal void port_in_use_detected(int busy_port, int suggested_port);
        public signal void copy_url_clicked();
        public signal void show_preferences_dialog();
        public signal void ui_state_changed();

        public TunnelController(Banner status_banner,
                               StatusPage empty_page,
                               Button setup_token_button,
                               Box start_tunnel_container,
                               Button start_tunnel_button,
                               Gtk.Spinner tunnel_spinner,
                               Button copy_url_button,
                               Button stop_tunnel_button,
                               Banner stop_tunnel_banner,
                               Box tunnel_controls,
                               Label url_label,
                               TunnelManager tunnel_manager,
                               WebhookServer server,
                               RequestStorage storage) {
            this.status_banner = status_banner;
            this.empty_page = empty_page;
            this.setup_token_button = setup_token_button;
            this.start_tunnel_container = start_tunnel_container;
            this.start_tunnel_button = start_tunnel_button;
            this.tunnel_spinner = tunnel_spinner;
            this.copy_url_button = copy_url_button;
            this.stop_tunnel_button = stop_tunnel_button;
            this.stop_tunnel_banner = stop_tunnel_banner;
            this.tunnel_controls = tunnel_controls;
            this.url_label = url_label;
            this.tunnel_manager = tunnel_manager;
            this.server = server;
            this.storage = storage;

            this._connect_signals();
        }

        private void _connect_signals() {
            this.setup_token_button.clicked.connect(this._open_active_provider_setup);
            this.start_tunnel_button.clicked.connect(this._on_start_tunnel_clicked);
            this.stop_tunnel_button.clicked.connect(this._on_stop_tunnel_clicked);
            this.stop_tunnel_banner.button_clicked.connect(this._on_stop_tunnel_clicked);
            this.copy_url_button.clicked.connect(() => copy_url_clicked());
            this.status_banner.button_clicked.connect(this._on_banner_button_clicked);
            this.tunnel_manager.status_changed.connect(this._on_tunnel_status_changed);
            this.tunnel_manager.provider_changed.connect((pid) => {
                Idle.add(() => {
                    this._probe_tailscale_if_needed();
                    this.update_ui_state();
                    return Source.REMOVE;
                });
            });
            var ts_prov = this.tunnel_manager.get_provider("tailscale") as TailscaleProvider;
            if (ts_prov != null) {
                ts_prov.auth_state_changed.connect((node_st) => {
                    Idle.add(() => {
                        this.update_ui_state();
                        return Source.REMOVE;
                    });
                });
            }
            this.tunnel_manager.retry_progress.connect(this._on_retry_progress);
            this.tunnel_manager.auth_action_required.connect(this._on_auth_action_required);
            this._probe_tailscale_if_needed();
        }

        public void bind_provider_switcher(MenuButton button, ActionMap actions, Gtk.Window parent) {
            this.provider_menu_button = button;
            this.parent_window = parent;

            this.provider_action = new SimpleAction.stateful(
                "tunnel-provider",
                VariantType.STRING,
                new Variant.string(this.tunnel_manager.get_active_provider_id())
            );
            this.provider_action.activate.connect((param) => {
                if (param != null) {
                    this.select_provider(param.get_string());
                }
            });
            actions.add_action(this.provider_action);

            var section = new GLib.Menu();
            foreach (var p in this.tunnel_manager.get_all_providers()) {
                var item = new GLib.MenuItem(p.get_display_name(), null);
                item.set_action_and_target_value("win.tunnel-provider", new Variant.string(p.get_provider_id()));
                section.append_item(item);
            }
            var menu = new GLib.Menu();
            menu.append_section(_("Tunnel Provider"), section);
            this.provider_menu_button.set_menu_model(menu);

            this._sync_provider_switcher();
        }

        private void _open_active_provider_setup() {
            string pid = this.tunnel_manager.get_active_provider_id();
            if (pid == "ngrok" && this.parent_window != null) {
                var cfg = new NgrokConfigDialog(this.tunnel_manager);
                cfg.configuration_changed.connect(() => this.update_ui_state());
                cfg.present(this.parent_window);
            } else if (pid == "tailscale" && this.parent_window != null) {
                var cfg = new TailscaleConfigDialog(this.tunnel_manager);
                cfg.configuration_changed.connect(() => this.update_ui_state());
                cfg.present(this.parent_window);
            } else {
                show_preferences_dialog();
            }
        }

        public void select_provider(string provider_id) {
            if (this.tunnel_manager.is_active() || this.start_cancellable != null) {
                this._sync_provider_switcher();
                return;
            }
            if (provider_id == this.tunnel_manager.get_active_provider_id()) {
                this._sync_provider_switcher();
                return;
            }
            this.pending_auth_url = null;
            this.tunnel_manager.set_active_provider(provider_id);
            this._sync_provider_switcher();
        }

        private void _sync_provider_switcher() {
            var provider = this.tunnel_manager.get_active_provider();
            bool locked = this.tunnel_manager.is_active() || this.start_cancellable != null;
            if (this.provider_menu_button != null) {
                this.provider_menu_button.set_label(provider.get_display_name());
                this.provider_menu_button.set_sensitive(!locked);
                this.provider_menu_button.set_tooltip_text(
                    locked ? _("Stop the active tunnel to switch providers") : _("Switch Tunnel Provider")
                );
            }
            if (this.provider_action != null) {
                this.provider_action.set_state(new Variant.string(provider.get_provider_id()));
                this.provider_action.set_enabled(!locked);
            }
        }

        private void _probe_tailscale_if_needed() {
            var ts_prov = this.tunnel_manager.get_provider("tailscale") as TailscaleProvider;
            if (ts_prov != null &&
                (ts_prov.get_daemon().has_saved_state() || ts_prov.get_daemon().is_socket_present()) &&
                !ts_prov.get_cached_node_status().is_logged_in &&
                !ts_prov.is_checking_status()) {
                ts_prov.refresh_status_async.begin(true);
            }
        }

        private void _on_auth_action_required(string url, string message) {
            if (this.start_cancellable == null) {
                return;
            }
            Idle.add(() => {
                if (this.start_cancellable == null) {
                    return Source.REMOVE;
                }
                this.pending_auth_url = url;
                try {
                    AppInfo.launch_default_for_uri(url, null);
                } catch (Error e) {
                    warning("Failed to launch Tailscale auth URL: %s", e.message);
                }
                this.status_banner.set_title(message);
                this.status_banner.set_button_label(_("Open Link"));
                this.status_banner.set_revealed(true);
                return Source.REMOVE;
            });
        }

        private void _on_retry_progress(int attempt, int max_attempts, int delay_ms) {
            Idle.add(() => {
                this.status_banner.set_title(@"Retrying tunnel start (attempt $attempt/$max_attempts)...");
                this.status_banner.set_revealed(true);
                return Source.REMOVE;
            });
        }

        private int _get_configured_port() {
            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                var settings = new GLib.Settings(Config.APP_ID);
                return settings.get_int("forwarded-port");
            }
            return this.server.get_port();
        }

        private void _on_start_tunnel_clicked() {
            this._start_tunnel_and_server.begin();
        }

        private async void _start_tunnel_and_server() {
            if (this.start_cancellable != null) {
                return;
            }
            int port = this._get_configured_port();

            if (!this.server.get_is_running()) {
                try {
                    this.server.start(port, "127.0.0.1");
                } catch (Error e) {
                    this.update_ui_state();
                    if (WebhookServer.is_address_in_use_error(e)) {
                        int suggested = WebhookServer.find_available_port(port + 1, "127.0.0.1");
                        port_in_use_detected(port, suggested);
                    } else {
                        show_error_dialog(_("Error"), _("Failed to start local server: ") + e.message);
                    }
                    return;
                }
            }

            this.pending_auth_url = null;
            this.start_cancellable = new Cancellable();
            this.update_ui_state();

            TunnelStatus? status = yield this.tunnel_manager.start_async(port, "http", this.start_cancellable);
            bool was_cancelled = this.start_cancellable != null && this.start_cancellable.is_cancelled();
            this.start_cancellable = null;
            this.pending_auth_url = null;
            this.update_ui_state();

            if (!was_cancelled && status != null && !status.active && status.error != null) {
                show_error_dialog(_("Tunnel Error"), status.error);
            }
        }

        public void switch_port_and_start(int new_port) {
            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                var settings = new GLib.Settings(Config.APP_ID);
                settings.set_int("forwarded-port", new_port);
            } else if (!this.server.get_is_running() || this.server.get_port() != new_port) {
                this.server.stop();
                try {
                    this.server.start(new_port, "127.0.0.1");
                } catch (Error e) {
                    this.update_ui_state();
                    show_error_dialog(_("Error"), _("Failed to start local server: ") + e.message);
                    return;
                }
            }
            this.update_ui_state();
            this._start_tunnel_and_server.begin();
        }

        private void _on_stop_tunnel_clicked() {
            if (this.start_cancellable != null) {
                this.start_cancellable.cancel();
            }
            // Stop only the tunnel; keep the local webhook server running
            this.tunnel_manager.stop();
            this.pending_auth_url = null;
            this.update_ui_state();
        }

        private bool _needs_tailscale_signin(TunnelProvider provider, bool tunnel_active) {
            if (provider.get_provider_id() != "tailscale" || tunnel_active) {
                return false;
            }
            var ts_prov = provider as TailscaleProvider;
            if (ts_prov != null && ts_prov.is_checking_status()) {
                return false;
            }
            return provider.get_availability() == TunnelAvailability.NOT_READY;
        }

        private void _on_banner_button_clicked() {
            if (this.pending_auth_url != null) {
                try {
                    AppInfo.launch_default_for_uri(this.pending_auth_url, null);
                } catch (Error e) {
                    warning("Failed to open auth URL: %s", e.message);
                }
                return;
            }
            var provider = this.tunnel_manager.get_active_provider();
            var tunnel_status = this.tunnel_manager.get_status();
            bool requires_token = provider.requires_auth_token();
            bool has_auth_token_error = requires_token && tunnel_status.error != null &&
                (tunnel_status.error.contains("No NGROK_AUTHTOKEN") ||
                 tunnel_status.error.contains("auth token"));
            bool needs_tailscale_signin = this._needs_tailscale_signin(provider, tunnel_status.active);

            if (has_auth_token_error || needs_tailscale_signin) {
                this._open_active_provider_setup();
            } else if (tunnel_status.active && tunnel_status.public_url != null) {
                copy_url_clicked();
            } else {
                this._on_start_tunnel_clicked();
            }
        }

        private void _on_tunnel_status_changed(TunnelStatus status) {
            Idle.add(() => {
                this.update_ui_state();
                return Source.REMOVE;
            });
        }

        public void update_ui_state() {
            var provider = this.tunnel_manager.get_active_provider();
            var tunnel_status = this.tunnel_manager.get_status();
            bool tunnel_active = tunnel_status.active;
            bool has_auth_token_error = provider.requires_auth_token() &&
                tunnel_status.error != null &&
                (tunnel_status.error.contains("No NGROK_AUTHTOKEN") ||
                 tunnel_status.error.contains("auth token"));
            bool needs_tailscale_signin = this._needs_tailscale_signin(provider, tunnel_active);
            bool needs_setup = has_auth_token_error || needs_tailscale_signin;
            bool has_requests = this.storage.count() > 0;

            bool operation_pending = this.start_cancellable != null;
            var ts_prov = provider as TailscaleProvider;
            bool tailscale_checking = provider.get_provider_id() == "tailscale" &&
                !tunnel_active &&
                ts_prov != null &&
                ts_prov.is_checking_status();
            this.tunnel_spinner.set_visible(operation_pending || tailscale_checking);
            this.tunnel_spinner.set_spinning(operation_pending || tailscale_checking);
            this.start_tunnel_button.set_sensitive(!operation_pending && !tailscale_checking);
            this.setup_token_button.set_label(
                needs_tailscale_signin ? _("Sign In to Tailscale") : _("Configure ngrok")
            );
            this.setup_token_button.set_visible(needs_setup && !operation_pending);
            this.start_tunnel_container.set_visible(!needs_setup && !tunnel_active);
            bool is_local = provider.get_provider_id() == "local";
            string start_label = is_local ? _("Start Endpoint") : _("Start Tunnel");
            this.start_tunnel_button.set_label(start_label);
            string stop_label = is_local ? _("Stop Endpoint") : _("Stop Tunnel");
            this.stop_tunnel_button.set_label(stop_label);
            this.copy_url_button.set_visible(tunnel_active && tunnel_status.public_url != null);
            this.stop_tunnel_button.set_visible(tunnel_active && !has_requests);
            if (operation_pending) {
                this.stop_tunnel_banner.set_title(@"Starting $(provider.get_display_name())…");
                this.stop_tunnel_banner.set_button_label(_("Cancel"));
                this.stop_tunnel_banner.set_revealed(true);
            } else if (tunnel_active && has_requests) {
                string active_title = is_local
                    ? @"Local endpoint active · $(this.server.get_url())"
                    : @"$(provider.get_display_name()) active · $(this.server.get_url())";
                this.stop_tunnel_banner.set_title(active_title);
                this.stop_tunnel_banner.set_button_label(stop_label);
                this.stop_tunnel_banner.set_revealed(true);
            } else {
                this.stop_tunnel_banner.set_revealed(false);
            }
            this.tunnel_controls.set_visible(true);

            if (this.pending_auth_url != null) {
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            } else if (tunnel_active && tunnel_status.public_url != null) {
                string label_text = tunnel_status.extra_urls.size > 1
                    ? string.joinv("\n", tunnel_status.extra_urls.to_array())
                    : tunnel_status.public_url;
                this.status_banner.set_title(@"$(provider.get_display_name()): $(tunnel_status.public_url)");
                this.status_banner.set_button_label(_("Copy URL"));
                this.status_banner.set_revealed(true);
                this.url_label.set_label(label_text);
                this.url_label.set_visible(true);
            } else if (has_auth_token_error) {
                this.status_banner.set_title(_("Configure your ngrok auth token to use ngrok"));
                this.status_banner.set_button_label(_("Configure"));
                this.status_banner.set_revealed(true);
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            } else if (needs_tailscale_signin) {
                this.status_banner.set_title(_("Sign in to Tailscale to use Tailscale Funnel"));
                this.status_banner.set_button_label(_("Sign In"));
                this.status_banner.set_revealed(true);
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            } else if (tunnel_status.error != null) {
                this.status_banner.set_title(@"$(provider.get_display_name()) error: $(tunnel_status.error)");
                this.status_banner.set_button_label(_("Retry"));
                this.status_banner.set_revealed(true);
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            } else if (has_requests && !operation_pending && !tailscale_checking) {
                string stopped_title = is_local
                    ? _("Local endpoint stopped")
                    : @"Tunnel stopped · $(provider.get_display_name())";
                this.status_banner.set_title(stopped_title);
                this.status_banner.set_button_label(start_label);
                this.status_banner.set_revealed(true);
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            } else {
                this.status_banner.set_revealed(false);
                this.url_label.set_label("");
                this.url_label.set_visible(false);
            }

            this._update_status_page(provider, tunnel_status, has_auth_token_error, needs_tailscale_signin, tailscale_checking);
            this._sync_provider_switcher();
            ui_state_changed();
        }

        private void _update_status_page(
            TunnelProvider provider,
            TunnelStatus tunnel_status,
            bool has_auth_token_error,
            bool needs_tailscale_signin,
            bool tailscale_checking = false
        ) {
            if (has_auth_token_error) {
                this.empty_page.set_icon_name("dialog-warning-symbolic");
                this.empty_page.set_title(_("Setup Required"));
                this.empty_page.set_description(_("Configure your ngrok auth token to start tunneling, or switch providers above."));
            } else if (tailscale_checking) {
                this.empty_page.set_icon_name("network-wireless-acquiring-symbolic");
                this.empty_page.set_title(_("Checking Tailscale…"));
                this.empty_page.set_description(_("Restoring saved Tailscale session…"));
            } else if (needs_tailscale_signin) {
                this.empty_page.set_icon_name("dialog-warning-symbolic");
                this.empty_page.set_title(_("Sign In Required"));
                this.empty_page.set_description(_("Sign in to Tailscale to expose webhooks via Tailscale Funnel, or switch providers above."));
            } else if (tunnel_status.active && tunnel_status.public_url != null) {
                this.empty_page.set_icon_name("network-wireless-acquiring-symbolic");
                this.empty_page.set_title(@"$(provider.get_display_name()) Active");
                this.empty_page.set_description(_("Send webhook requests to the endpoint above or your local server to inspect them here."));
            } else if (tunnel_status.error != null) {
                this.empty_page.set_icon_name("dialog-error-symbolic");
                this.empty_page.set_title(_("Tunnel Error"));
                this.empty_page.set_description(tunnel_status.error);
            } else {
                this.empty_page.set_icon_name("network-wireless-symbolic");
                this.empty_page.set_title(_("No Requests Yet"));
                this.empty_page.set_description("");
            }
        }

        public void toggle_tunnel() {
            if (this.tunnel_manager.is_active()) {
                this._on_stop_tunnel_clicked();
            } else {
                this._on_start_tunnel_clicked();
            }
        }
    }
}
