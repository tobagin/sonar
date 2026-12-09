/*
 * Tunnel provider and saved profiles controller for PreferencesDialog.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Coordinates provider selection, configure dialog launching, diagnostics, and profiles UI.
     */
    public class PreferencesTunnelHelper : GLib.Object {
        private const string[] PROVIDER_IDS = { "cloudflared", "ngrok", "tailscale", "local" };

        private unowned Adw.PreferencesDialog dialog;
        private TunnelManager tunnel_manager;

        private unowned Adw.ComboRow provider_combo_row;
        private unowned Adw.ActionRow configure_provider_row;
        private unowned Button configure_provider_button;
        private unowned Adw.ActionRow provider_availability_row;
        private unowned Label provider_status_label;
        private unowned Label provider_version_label;
        private unowned ListBox tunnel_profiles_list;
        private unowned Button add_profile_button;

        private bool initializing = true;
        private bool dialog_closed = false;
        private ulong profiles_sig_id = 0;
        private ulong ts_auth_sig_id = 0;
        private ulong status_sig_id = 0;

        public PreferencesTunnelHelper(
            Adw.PreferencesDialog dialog,
            TunnelManager tunnel_manager,
            Adw.ComboRow provider_combo_row,
            Adw.ActionRow configure_provider_row,
            Button configure_provider_button,
            Adw.ActionRow provider_availability_row,
            Label provider_status_label,
            Label provider_version_label,
            ListBox tunnel_profiles_list,
            Button add_profile_button
        ) {
            this.dialog = dialog;
            this.tunnel_manager = tunnel_manager;
            this.provider_combo_row = provider_combo_row;
            this.configure_provider_row = configure_provider_row;
            this.configure_provider_button = configure_provider_button;
            this.provider_availability_row = provider_availability_row;
            this.provider_status_label = provider_status_label;
            this.provider_version_label = provider_version_label;
            this.tunnel_profiles_list = tunnel_profiles_list;
            this.add_profile_button = add_profile_button;

            this._load_state();
            this._connect_signals();
            this.initializing = false;
        }

        private void _load_state() {
            string active_id = this.tunnel_manager.get_active_provider_id();
            for (int i = 0; i < PROVIDER_IDS.length; i++) {
                if (PROVIDER_IDS[i] == active_id) {
                    this.provider_combo_row.set_selected(i);
                    break;
                }
            }

            this.refresh_provider_details();
            this._probe_tailscale_status();
            this._reload_profiles();
        }

        private void _connect_signals() {
            this.provider_combo_row.notify["selected"].connect(() => {
                if (this.initializing || this.tunnel_manager.is_active()) return;
                uint idx = this.provider_combo_row.get_selected();
                if (idx < PROVIDER_IDS.length) {
                    this.tunnel_manager.set_active_provider(PROVIDER_IDS[idx]);
                    this.refresh_provider_details();
                    this._probe_tailscale_status();
                }
            });

            this.configure_provider_button.clicked.connect(this._on_configure_provider);
            this.add_profile_button.clicked.connect(() => {
                new TunnelProfileDialog(this.tunnel_manager).present(this.dialog);
            });

            this.profiles_sig_id = this.tunnel_manager.profiles_changed.connect(() => {
                if (!this.dialog_closed) {
                    this._reload_profiles();
                }
            });

            this.status_sig_id = this.tunnel_manager.status_changed.connect((st) => {
                Idle.add(() => {
                    if (!this.dialog_closed) {
                        this.refresh_provider_details();
                        this._reload_profiles();
                    }
                    return Source.REMOVE;
                });
            });

            var ts_prov = this.tunnel_manager.get_provider("tailscale") as TailscaleProvider;
            if (ts_prov != null) {
                this.ts_auth_sig_id = ts_prov.auth_state_changed.connect((st) => {
                    if (!this.dialog_closed) {
                        this.refresh_provider_details();
                    }
                });
            }

            this.dialog.closed.connect(() => {
                this.dialog_closed = true;
                if (this.profiles_sig_id != 0) {
                    this.tunnel_manager.disconnect(this.profiles_sig_id);
                    this.profiles_sig_id = 0;
                }
                if (this.status_sig_id != 0) {
                    this.tunnel_manager.disconnect(this.status_sig_id);
                    this.status_sig_id = 0;
                }
                if (ts_prov != null && this.ts_auth_sig_id != 0) {
                    ts_prov.disconnect(this.ts_auth_sig_id);
                    this.ts_auth_sig_id = 0;
                }
            });
        }

        private void _probe_tailscale_status() {
            if (this.tunnel_manager.get_active_provider_id() != "tailscale") {
                return;
            }
            var ts_prov = this.tunnel_manager.get_provider("tailscale") as TailscaleProvider;
            if (ts_prov != null && (ts_prov.get_daemon().has_saved_state() || ts_prov.get_daemon().is_socket_present())) {
                ts_prov.refresh_status_async.begin(true);
            }
        }

        private void _on_configure_provider() {
            string pid = this.tunnel_manager.get_active_provider_id();
            if (pid == "ngrok") {
                var cfg = new NgrokConfigDialog(this.tunnel_manager);
                cfg.configuration_changed.connect(() => {
                    if (!this.dialog_closed) {
                        this.refresh_provider_details();
                    }
                });
                cfg.present(this.dialog);
            } else if (pid == "tailscale") {
                var cfg = new TailscaleConfigDialog(this.tunnel_manager);
                cfg.configuration_changed.connect(() => {
                    if (!this.dialog_closed) {
                        this.refresh_provider_details();
                    }
                });
                cfg.present(this.dialog);
            }
        }

        public void refresh_provider_details() {
            if (this.dialog_closed) return;

            var provider = this.tunnel_manager.get_active_provider();
            string pid = provider.get_provider_id();
            bool tunnel_active = this.tunnel_manager.is_active();

            this.provider_combo_row.set_sensitive(!tunnel_active);
            this.provider_combo_row.set_subtitle(
                tunnel_active ? _("Stop the active tunnel to switch providers") : _("Tunneling backend for local ports")
            );

            this._update_configure_row(pid);

            this.provider_status_label.remove_css_class("success");
            this.provider_status_label.remove_css_class("warning");
            this.provider_status_label.remove_css_class("error");

            switch (provider.get_availability()) {
                case TunnelAvailability.READY:
                    this.provider_status_label.set_text(_("Ready"));
                    this.provider_status_label.add_css_class("success");
                    break;
                case TunnelAvailability.NOT_READY:
                    this.provider_status_label.set_text(_("Not ready"));
                    this.provider_status_label.add_css_class("warning");
                    break;
                case TunnelAvailability.UNAVAILABLE:
                default:
                    this.provider_status_label.set_text(_("Unavailable"));
                    this.provider_status_label.add_css_class("error");
                    break;
            }

            string diag = provider.get_diagnostic_message();
            this.provider_availability_row.set_tooltip_text(diag);
            this.provider_status_label.set_tooltip_text(diag);
            this.provider_version_label.set_text(provider.get_version() ?? _("Unavailable"));
        }

        private void _update_configure_row(string pid) {
            if (pid == "ngrok") {
                this.configure_provider_row.set_visible(true);
                this.configure_provider_row.set_title(_("ngrok Configuration"));
                var ngrok_prov = this.tunnel_manager.get_provider("ngrok");
                var st = ngrok_prov != null ? ngrok_prov.get_status() : new TunnelStatus();
                bool has_token = (st.error == null || !st.error.contains("No NGROK_AUTHTOKEN"));
                string domain = this.tunnel_manager.get_ngrok_domain();
                string summary = has_token
                    ? _("Token configured")
                    : _("Set auth token, domain, and region");
                if (has_token && domain.length > 0) {
                    summary = @"Token configured · $domain";
                }
                this.configure_provider_row.set_subtitle(summary);
            } else if (pid == "tailscale") {
                this.configure_provider_row.set_visible(true);
                this.configure_provider_row.set_title(_("Tailscale Funnel Configuration"));
                var ts_prov = this.tunnel_manager.get_provider("tailscale") as TailscaleProvider;
                var node = ts_prov != null ? ts_prov.get_cached_node_status() : new TailscaleNodeStatus();
                this.configure_provider_row.set_subtitle(
                    node.is_logged_in
                        ? @"Signed in as $(node.dns_name)"
                        : _("Sign in to connect Tailscale")
                );
            } else {
                this.configure_provider_row.set_visible(false);
            }
        }

        private void _reload_profiles() {
            Widget? child = this.tunnel_profiles_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.tunnel_profiles_list.remove(child);
                child = next;
            }

            var profiles = this.tunnel_manager.get_profiles();
            if (profiles.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No saved tunnel profiles"));
                empty_row.set_subtitle(_("Click + to save a tunnel profile"));
                this.tunnel_profiles_list.append(empty_row);
                return;
            }

            string active_id = this.tunnel_manager.get_active_profile_id();
            bool tunnel_active = this.tunnel_manager.is_active();
            foreach (var profile in profiles) {
                var row = new Adw.ActionRow();
                row.set_title(profile.name);
                string domain_info = profile.ngrok_domain.length > 0 ? profile.ngrok_domain : "ephemeral";
                row.set_subtitle(@"$(profile.provider) · $domain_info");

                var use_btn = new Button.with_label(profile.id == active_id ? _("Active") : _("Use"));
                use_btn.set_valign(Align.CENTER);
                use_btn.set_sensitive(!tunnel_active);
                if (tunnel_active) {
                    use_btn.set_tooltip_text(_("Stop the active tunnel to switch profiles"));
                }
                if (profile.id == active_id) use_btn.add_css_class("suggested-action");
                use_btn.clicked.connect(() => {
                    if (this.tunnel_manager.is_active()) return;
                    this.tunnel_manager.set_active_profile_id(profile.id);
                    this._load_state();
                });
                row.add_suffix(use_btn);

                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.set_valign(Align.CENTER);
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.clicked.connect(() => this.tunnel_manager.remove_profile(profile.id));
                row.add_suffix(del_btn);

                this.tunnel_profiles_list.append(row);
            }
        }
    }
}
