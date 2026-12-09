/*
 * Modal dialog for adding a webhook signature verification profile.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/signature_profile_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/signature_profile_dialog.ui")]
#endif
    public class SignatureProfileDialog : Adw.Dialog {
        [GtkChild] private unowned Button add_button;
        [GtkChild] private unowned Adw.EntryRow name_entry;
        [GtkChild] private unowned Adw.ComboRow provider_row;
        [GtkChild] private unowned Adw.EntryRow header_entry;
        [GtkChild] private unowned Adw.EntryRow prefix_entry;
        [GtkChild] private unowned Adw.EntryRow path_entry;
        [GtkChild] private unowned Adw.PasswordEntryRow secret_entry;

        private SignatureProfileManager signature_manager;

        /**
         * Creates a modal dialog for configuring and storing a signature profile.
         */
        public SignatureProfileDialog(SignatureProfileManager signature_manager) {
            Object();
            this.signature_manager = signature_manager;

            this.add_button.clicked.connect(this._on_add_clicked);
            this.secret_entry.entry_activated.connect(this._on_add_clicked);
            this.provider_row.notify["selected"].connect(this._on_provider_changed);
        }

        private void _on_provider_changed() {
            switch (this.provider_row.get_selected()) {
                case 0:
                    this.header_entry.set_text("X-Hub-Signature-256");
                    this.prefix_entry.set_text("sha256=");
                    break;
                case 1:
                    this.header_entry.set_text("Stripe-Signature");
                    this.prefix_entry.set_text("");
                    break;
                case 2:
                    this.header_entry.set_text("X-Signature-256");
                    this.prefix_entry.set_text("sha256=");
                    break;
                case 3:
                    this.header_entry.set_text("X-Hub-Signature");
                    this.prefix_entry.set_text("sha1=");
                    break;
                case 4:
                    this.header_entry.set_text("X-Signature-512");
                    this.prefix_entry.set_text("sha512=");
                    break;
            }
        }

        private string _get_selected_provider() {
            switch (this.provider_row.get_selected()) {
                case 0: return "github";
                case 1: return "stripe";
                case 3: return "hmac-sha1";
                case 4: return "hmac-sha512";
                case 2:
                default: return "hmac-sha256";
            }
        }

        private void _on_add_clicked() {
            string name = this.name_entry.get_text().strip();
            string header = this.header_entry.get_text().strip();
            string prefix = this.prefix_entry.get_text().strip();
            string path_pattern = this.path_entry.get_text().strip();
            string secret = this.secret_entry.get_text();

            if (name.length == 0 || header.length == 0 || secret.length == 0) {
                var alert = new Adw.AlertDialog(
                    _("Missing Information"),
                    _("Profile name, header name, and shared secret are required.")
                );
                alert.add_response("ok", _("OK"));
                alert.present(this);
                return;
            }

            var profile = new SignatureProfile.with_details(
                name, this._get_selected_provider(), header, prefix,
                path_pattern.length > 0 ? path_pattern : "*"
            );

            this.signature_manager.add_profile(profile);
            this.signature_manager.set_profile_secret_async.begin(profile, secret);
            this.close();
        }
    }
}
