/*
 * Modal configuration dialog for ngrok auth token, domain, edge region, and diagnostics.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/ngrok_config_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/ngrok_config_dialog.ui")]
#endif
    public class NgrokConfigDialog : Adw.Dialog {
        private const string[] REGION_CODES = { "", "us", "eu", "ap", "au", "sa", "jp", "in" };

        [GtkChild] private unowned Adw.PasswordEntryRow auth_token_entry;
        [GtkChild] private unowned Button save_token_button;
        [GtkChild] private unowned Button test_token_button;
        [GtkChild] private unowned Label token_status_label;
        [GtkChild] private unowned Adw.EntryRow domain_entry;
        [GtkChild] private unowned Adw.ComboRow region_row;
        [GtkChild] private unowned Adw.ActionRow help_row;

        private TunnelManager tunnel_manager;
        private bool initializing = true;
        private bool dialog_closed = false;
        private bool has_configured_token = false;

        public signal void configuration_changed();

        /**
         * Creates a modal dialog for managing ngrok credentials and edge options.
         */
        public NgrokConfigDialog(TunnelManager tunnel_manager) {
            Object();
            this.tunnel_manager = tunnel_manager;

            this.domain_entry.set_text(this.tunnel_manager.get_ngrok_domain());
            string saved_region = this.tunnel_manager.get_ngrok_region();
            for (int i = 0; i < REGION_CODES.length; i++) {
                if (REGION_CODES[i] == saved_region) {
                    this.region_row.set_selected(i);
                    break;
                }
            }

            this._refresh_token_status();
            this._connect_signals();
            this.initializing = false;
        }

        private void _connect_signals() {
            this.auth_token_entry.changed.connect(() => {
                string token = this.auth_token_entry.get_text().strip();
                this.save_token_button.set_sensitive(token.length > 0);
                this.test_token_button.set_sensitive(token.length == 0 && this.has_configured_token);
                this._update_help_row_visibility();
            });
            this.auth_token_entry.entry_activated.connect(() => {
                if (this.save_token_button.get_sensitive()) {
                    this._on_save_token();
                }
            });

            this.save_token_button.clicked.connect(this._on_save_token);
            this.test_token_button.clicked.connect(this._on_test_token);

            this.domain_entry.changed.connect(() => {
                if (!this.initializing) this._save_options();
            });
            this.region_row.notify["selected"].connect(() => {
                if (!this.initializing) this._save_options();
            });

            this.help_row.activated.connect(() => {
                try {
                    AppInfo.launch_default_for_uri("https://ngrok.com/signup", null);
                } catch (Error e) {
                    warning("Failed to open ngrok URL: %s", e.message);
                }
            });

            this.closed.connect(() => {
                this.dialog_closed = true;
            });
        }

        private void _save_options() {
            uint r_idx = this.region_row.get_selected();
            string region = r_idx < REGION_CODES.length ? REGION_CODES[r_idx] : "";
            this.tunnel_manager.set_ngrok_options(this.domain_entry.get_text(), region);
            this.configuration_changed();
        }

        private void _update_help_row_visibility() {
            bool entry_empty = this.auth_token_entry.get_text().strip().length == 0;
            this.help_row.set_visible(!this.has_configured_token && entry_empty);
        }

        private void _refresh_token_status() {
            var ngrok_prov = this.tunnel_manager.get_provider("ngrok");
            var ngrok_status = ngrok_prov != null ? ngrok_prov.get_status() : new TunnelStatus();
            this.has_configured_token = (ngrok_status.error == null || !ngrok_status.error.contains("No NGROK_AUTHTOKEN"));
            if (this.has_configured_token) {
                this.token_status_label.set_text(_("Token configured"));
                this.token_status_label.remove_css_class("error");
                this.token_status_label.add_css_class("success");
                this.test_token_button.set_sensitive(true);
            } else {
                this.token_status_label.set_text(_("No token configured"));
                this.token_status_label.remove_css_class("success");
                this.token_status_label.add_css_class("error");
                this.test_token_button.set_sensitive(false);
            }
            this._update_help_row_visibility();
        }

        private void _on_save_token() {
            string token = this.auth_token_entry.get_text().strip();
            if (token.has_prefix("ngrok config add-authtoken ")) {
                token = token.replace("ngrok config add-authtoken ", "").strip();
                this.auth_token_entry.set_text(token);
            }
            if (token.length == 0) {
                this._show_alert(_("Error"), _("Please enter a valid auth token"));
                return;
            }
            if (this.tunnel_manager.set_auth_token(token)) {
                this.auth_token_entry.set_text("");
                this.save_token_button.set_sensitive(false);
                this._refresh_token_status();
                this.configuration_changed();
                this._show_alert(_("Success"), _("Auth token saved successfully"));
            } else {
                this._refresh_token_status();
                this.configuration_changed();
                this._show_alert(_("Error"), _("Failed to save ngrok auth token"));
            }
        }

        private void _on_test_token() {
            this.test_token_button.set_sensitive(false);
            var spinner = new Gtk.Spinner();
            spinner.start();
            this.test_token_button.set_child(spinner);
            this.test_token_button.set_tooltip_text(_("Testing connection..."));
            this.tunnel_manager.refresh_auth_token();

            Timeout.add(1500, () => {
                if (this.dialog_closed) {
                    return Source.REMOVE;
                }
                this.test_token_button.set_icon_name("network-transmit-receive-symbolic");
                this.test_token_button.set_tooltip_text(_("Test Connection"));
                this.test_token_button.set_sensitive(true);
                this._refresh_token_status();
                this.configuration_changed();
                var ngrok_prov = this.tunnel_manager.get_provider("ngrok");
                var status = ngrok_prov != null ? ngrok_prov.get_status() : new TunnelStatus();
                if (status.error == null || !status.error.contains("No NGROK_AUTHTOKEN")) {
                    this._show_alert(_("Success"), _("Connection test successful"));
                } else {
                    this._show_alert(_("Error"), status.error);
                }
                return Source.REMOVE;
            });
        }

        private void _show_alert(string title, string message) {
            var alert = new Adw.AlertDialog(title, message);
            alert.add_response("ok", _("OK"));
            alert.present(this);
        }
    }
}
