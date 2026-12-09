/*
 * Modal dialog for creating and activating a reusable tunnel provider profile.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/tunnel_profile_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/tunnel_profile_dialog.ui")]
#endif
    public class TunnelProfileDialog : Adw.Dialog {
        private const string[] PROVIDER_IDS = { "cloudflared", "ngrok", "tailscale", "local" };
        private const string[] REGION_CODES = { "", "us", "eu", "ap", "au", "sa", "jp", "in" };

        [GtkChild] private unowned Button add_button;
        [GtkChild] private unowned Adw.EntryRow name_entry;
        [GtkChild] private unowned Adw.ComboRow provider_row;
        [GtkChild] private unowned Adw.EntryRow domain_entry;
        [GtkChild] private unowned Adw.ComboRow region_row;

        private TunnelManager tunnel_manager;

        /**
         * Creates a modal dialog to save and activate a reusable TunnelProfile.
         */
        public TunnelProfileDialog(TunnelManager tunnel_manager) {
            Object();
            this.tunnel_manager = tunnel_manager;

            string active_id = this.tunnel_manager.get_active_provider_id();
            for (int i = 0; i < PROVIDER_IDS.length; i++) {
                if (PROVIDER_IDS[i] == active_id) {
                    this.provider_row.set_selected(i);
                    break;
                }
            }

            this.domain_entry.set_text(this.tunnel_manager.get_ngrok_domain());
            string saved_region = this.tunnel_manager.get_ngrok_region();
            for (int i = 0; i < REGION_CODES.length; i++) {
                if (REGION_CODES[i] == saved_region) {
                    this.region_row.set_selected(i);
                    break;
                }
            }

            this._sync_ngrok_fields();
            this.provider_row.notify["selected"].connect(this._sync_ngrok_fields);
            this.add_button.clicked.connect(this._on_add_clicked);
            this.name_entry.entry_activated.connect(this._on_add_clicked);
        }

        private void _sync_ngrok_fields() {
            bool is_ngrok = this.provider_row.get_selected() == 1;
            this.domain_entry.set_visible(is_ngrok);
            this.region_row.set_visible(is_ngrok);
        }

        private void _on_add_clicked() {
            string name = this.name_entry.get_text().strip();
            if (name.length == 0) {
                var alert = new Adw.AlertDialog(
                    _("Missing Name"),
                    _("Enter a profile name before saving.")
                );
                alert.add_response("ok", _("OK"));
                alert.present(this);
                return;
            }

            uint p_idx = this.provider_row.get_selected();
            string provider_id = p_idx < PROVIDER_IDS.length ? PROVIDER_IDS[p_idx] : "cloudflared";
            bool is_ngrok = provider_id == "ngrok";
            string domain = is_ngrok ? this.domain_entry.get_text().strip() : "";
            uint r_idx = this.region_row.get_selected();
            string region = (is_ngrok && r_idx < REGION_CODES.length) ? REGION_CODES[r_idx] : "";

            var profile = new TunnelProfile.with_details(name, provider_id, domain, region);
            this.tunnel_manager.add_profile(profile);
            this.tunnel_manager.set_active_profile_id(profile.id);
            this.close();
        }
    }
}
