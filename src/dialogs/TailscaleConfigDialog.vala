/*
 * Modal configuration dialog for sandboxed Tailscale Funnel login, auth key, and hostname.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/tailscale_config_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/tailscale_config_dialog.ui")]
#endif
    public class TailscaleConfigDialog : Adw.Dialog {
        [GtkChild] private unowned Adw.ActionRow account_row;
        [GtkChild] private unowned Button open_url_button;
        [GtkChild] private unowned Button login_button;
        [GtkChild] private unowned Button logout_button;
        [GtkChild] private unowned Adw.ComboRow auth_method_row;
        [GtkChild] private unowned Adw.PasswordEntryRow authkey_entry;
        [GtkChild] private unowned Button connect_key_button;
        [GtkChild] private unowned Adw.EntryRow hostname_entry;
        [GtkChild] private unowned Adw.ActionRow help_row;

        private TunnelManager tunnel_manager;
        private TailscaleProvider? ts_provider;
        private bool initializing = true;
        private bool login_in_progress = false;
        private bool dialog_closed = false;
        private string? pending_auth_url = null;
        private Cancellable? login_cancellable = null;
        private ulong auth_state_sig_id = 0;
        private ulong auth_action_sig_id = 0;

        public signal void configuration_changed();

        /**
         * Creates a modal dialog for managing embedded Tailscale authentication and hostname.
         */
        public TailscaleConfigDialog(TunnelManager tunnel_manager) {
            Object();
            this.tunnel_manager = tunnel_manager;
            this.ts_provider = tunnel_manager.get_provider("tailscale") as TailscaleProvider;

            this.hostname_entry.set_text(this.tunnel_manager.get_tailscale_hostname());
            this._connect_signals();
            this._refresh_ui();
            this.initializing = false;

            if (this.ts_provider != null) {
                this.ts_provider.refresh_status_async.begin(true);
            }
        }

        private void _connect_signals() {
            this.auth_method_row.notify["selected"].connect(() => {
                if (!this.dialog_closed) {
                    this._refresh_ui();
                }
            });

            this.hostname_entry.changed.connect(() => {
                if (!this.initializing) {
                    this.tunnel_manager.set_tailscale_hostname(this.hostname_entry.get_text());
                }
            });

            this.authkey_entry.changed.connect(this._sync_key_button_sensitivity);
            this.authkey_entry.entry_activated.connect(() => {
                if (!this.login_in_progress && this.authkey_entry.get_text().strip().length > 0) {
                    this._start_login_async.begin(this.authkey_entry.get_text().strip());
                }
            });

            this.open_url_button.clicked.connect(() => {
                if (this.pending_auth_url != null) {
                    this._open_uri(this.pending_auth_url);
                }
            });

            this.login_button.clicked.connect(() => {
                if (this.login_in_progress) {
                    this._cancel_login();
                } else {
                    this._start_login_async.begin(null);
                }
            });

            this.connect_key_button.clicked.connect(() => {
                string key = this.authkey_entry.get_text().strip();
                if (!this.login_in_progress && key.length > 0) {
                    this._start_login_async.begin(key);
                }
            });

            this.logout_button.clicked.connect(() => {
                this._logout_async.begin();
            });

            this.help_row.activated.connect(() => {
                this._open_uri("https://login.tailscale.com/admin/dns");
            });

            if (this.ts_provider != null) {
                this.auth_state_sig_id = this.ts_provider.auth_state_changed.connect((st) => {
                    if (!this.dialog_closed) {
                        this._refresh_ui();
                        this.configuration_changed();
                    }
                });
                this.auth_action_sig_id = this.ts_provider.auth_action_required.connect((url, msg) => {
                    if (this.dialog_closed || !this.login_in_progress) {
                        return;
                    }
                    this.pending_auth_url = url;
                    this.account_row.set_subtitle(msg);
                    this.open_url_button.set_visible(true);
                    this._open_uri(url);
                });
            }

            this.closed.connect(() => {
                this.dialog_closed = true;
                this._cancel_login();
                if (this.ts_provider != null) {
                    if (this.auth_state_sig_id != 0) {
                        this.ts_provider.disconnect(this.auth_state_sig_id);
                        this.auth_state_sig_id = 0;
                    }
                    if (this.auth_action_sig_id != 0) {
                        this.ts_provider.disconnect(this.auth_action_sig_id);
                        this.auth_action_sig_id = 0;
                    }
                }
            });
        }

        private void _refresh_ui() {
            if (this.dialog_closed || this.ts_provider == null) {
                return;
            }

            bool use_auth_key = this.auth_method_row.get_selected() == 1;

            if (!this.ts_provider.is_available()) {
                this.account_row.set_subtitle(_("Tailscale binaries unavailable"));
                this.auth_method_row.set_visible(false);
                this.authkey_entry.set_visible(false);
                this.open_url_button.set_visible(false);
                this.login_button.set_visible(false);
                this.logout_button.set_visible(false);
                this.connect_key_button.set_sensitive(false);
                return;
            }

            if (this.login_in_progress) {
                this.auth_method_row.set_visible(true);
                this.auth_method_row.set_sensitive(false);
                this.authkey_entry.set_visible(use_auth_key);
                this.authkey_entry.set_sensitive(false);
                this.open_url_button.set_visible(!use_auth_key && this.pending_auth_url != null);
                this.login_button.set_label(_("Cancel"));
                this.login_button.remove_css_class("suggested-action");
                this.login_button.set_visible(true);
                this.logout_button.set_visible(false);
                this.connect_key_button.set_sensitive(false);
                return;
            }

            var node = this.ts_provider.get_cached_node_status();
            if (node.is_logged_in) {
                string acct = node.account_name.length > 0 ? @" · $(node.account_name)" : "";
                this.account_row.set_subtitle(@"$(node.dns_name)$acct");
                this.auth_method_row.set_visible(false);
                this.authkey_entry.set_visible(false);
                this.open_url_button.set_visible(false);
                this.login_button.set_visible(false);
                this.logout_button.set_visible(true);
                this.logout_button.set_sensitive(true);
                this.connect_key_button.set_sensitive(false);
            } else {
                this.account_row.set_subtitle(
                    use_auth_key
                        ? _("Enter an auth key below")
                        : _("Sign in with your browser")
                );
                this.auth_method_row.set_visible(true);
                this.auth_method_row.set_sensitive(true);
                this.authkey_entry.set_visible(use_auth_key);
                this.authkey_entry.set_sensitive(true);
                this.open_url_button.set_visible(false);
                this.login_button.set_label(_("Sign In"));
                this.login_button.add_css_class("suggested-action");
                this.login_button.set_visible(!use_auth_key);
                this.logout_button.set_visible(false);
                this._sync_key_button_sensitivity();
            }
        }

        private void _sync_key_button_sensitivity() {
            if (this.ts_provider == null || this.login_in_progress || this.dialog_closed) {
                this.connect_key_button.set_sensitive(false);
                return;
            }
            bool logged_in = this.ts_provider.get_cached_node_status().is_logged_in;
            bool has_key = this.authkey_entry.get_text().strip().length > 0;
            this.connect_key_button.set_sensitive(!logged_in && has_key && this.ts_provider.is_available());
        }

        private void _cancel_login() {
            if (this.login_cancellable != null) {
                this.login_cancellable.cancel();
            }
            if (this.ts_provider != null && this.login_in_progress) {
                this.ts_provider.cancel_pending_operation();
            }
        }

        private async void _start_login_async(string? auth_key) {
            if (this.ts_provider == null || this.login_in_progress) {
                return;
            }

            this.tunnel_manager.set_tailscale_hostname(this.hostname_entry.get_text());
            this.login_in_progress = true;
            this.pending_auth_url = null;
            this.login_cancellable = new Cancellable();

            this.account_row.set_subtitle(
                auth_key != null
                    ? _("Connecting with auth key...")
                    : _("Waiting for browser sign-in...")
            );
            this.hostname_entry.set_sensitive(false);
            this._refresh_ui();

            string? err_msg;
            bool ok = yield this.ts_provider.login_async(auth_key, this.login_cancellable, out err_msg);
            bool cancelled = this.login_cancellable != null && this.login_cancellable.is_cancelled();

            this.login_cancellable = null;
            this.login_in_progress = false;
            this.pending_auth_url = null;

            if (this.dialog_closed) {
                return;
            }

            this.hostname_entry.set_sensitive(true);
            if (ok && auth_key != null) {
                this.authkey_entry.set_text("");
            }
            this._refresh_ui();
            this.configuration_changed();

            if (!ok && !cancelled && err_msg != null && err_msg.length > 0) {
                var alert = new Adw.AlertDialog(_("Tailscale Sign-In Failed"), err_msg);
                alert.add_response("ok", _("OK"));
                alert.present(this);
            }
        }

        private async void _logout_async() {
            if (this.ts_provider == null) {
                return;
            }
            this.logout_button.set_sensitive(false);
            yield this.ts_provider.logout_async();
            if (!this.dialog_closed) {
                this._refresh_ui();
                this.configuration_changed();
            }
        }

        private void _open_uri(string uri) {
            try {
                AppInfo.launch_default_for_uri(uri, null);
            } catch (Error e) {
                warning("Failed to open URI '%s': %s", uri, e.message);
            }
        }
    }
}
