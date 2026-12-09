/*
 * Dialog for manually verifying webhook request signatures and saving keyring profiles.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/signature_verifier_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/signature_verifier_dialog.ui")]
#endif
    public class SignatureVerifierDialog : Adw.Dialog {
        [GtkChild] private unowned Button verify_button;
        [GtkChild] private unowned Adw.Banner result_banner;
        [GtkChild] private unowned Adw.ComboRow provider_row;
        [GtkChild] private unowned Adw.EntryRow header_entry;
        [GtkChild] private unowned Adw.EntryRow prefix_entry;
        [GtkChild] private unowned Adw.PasswordEntryRow secret_entry;
        [GtkChild] private unowned Adw.EntryRow profile_name_entry;
        [GtkChild] private unowned Adw.EntryRow path_pattern_entry;
        [GtkChild] private unowned Button save_profile_button;

        private WebhookRequest request;
        private SignatureProfileManager profile_manager;

        public signal void verification_updated(string status, string? profile_name);

        public SignatureVerifierDialog(WebhookRequest request, SignatureProfileManager profile_manager) {
            Object();
            this.request = request;
            this.profile_manager = profile_manager;

            this._auto_detect_defaults();
            this.provider_row.notify["selected"].connect(this._on_provider_changed);
            this.verify_button.clicked.connect(this._on_verify_clicked);
            this.secret_entry.entry_activated.connect(this._on_verify_clicked);
            this.save_profile_button.clicked.connect(this._on_save_profile_clicked);
        }

        private void _auto_detect_defaults() {
            this.path_pattern_entry.set_text(this.request.path);
            if (this._find_header("stripe-signature") != null) {
                this.provider_row.set_selected(1);
                this._on_provider_changed();
            } else if (this._find_header("x-hub-signature-256") != null) {
                this.provider_row.set_selected(0);
                this._on_provider_changed();
            } else if (this._find_header("x-hub-signature") != null) {
                this.provider_row.set_selected(3);
                this.header_entry.set_text("X-Hub-Signature");
                this.prefix_entry.set_text("sha1=");
            }
        }

        private void _on_provider_changed() {
            switch (this.provider_row.get_selected()) {
                case 0: // GitHub
                    this.header_entry.set_text("X-Hub-Signature-256");
                    this.prefix_entry.set_text("sha256=");
                    break;
                case 1: // Stripe
                    this.header_entry.set_text("Stripe-Signature");
                    this.prefix_entry.set_text("");
                    break;
                case 2: // HMAC-SHA256
                    this.header_entry.set_text("X-Signature-256");
                    this.prefix_entry.set_text("sha256=");
                    break;
                case 3: // HMAC-SHA1
                    this.header_entry.set_text("X-Hub-Signature");
                    this.prefix_entry.set_text("sha1=");
                    break;
                case 4: // HMAC-SHA512
                    this.header_entry.set_text("X-Signature-512");
                    this.prefix_entry.set_text("sha512=");
                    break;
            }
        }

        private string _selected_provider_key() {
            switch (this.provider_row.get_selected()) {
                case 0: return "github";
                case 1: return "stripe";
                case 3: return "hmac-sha1";
                case 4: return "hmac-sha512";
                case 2:
                default: return "hmac-sha256";
            }
        }

        private string? _find_header(string target_name) {
            string lower = target_name.down();
            string? found = null;
            this.request.headers.foreach((k, v) => {
                if (found == null && k.down() == lower) {
                    found = v;
                }
            });
            return found;
        }

        private void _on_verify_clicked() {
            string header_name = this.header_entry.get_text().strip();
            string secret = this.secret_entry.get_text();

            if (header_name.length == 0 || secret.length == 0) {
                this.result_banner.set_title(_("Header name and secret are required"));
                this.result_banner.set_revealed(true);
                return;
            }

            string? sig_value = this._find_header(header_name);
            if (sig_value == null) {
                this.result_banner.set_title(@"Header '$(header_name)' not present on this request");
                this.result_banner.set_revealed(true);
                return;
            }

            var tmp_profile = new SignatureProfile.with_details(
                "Ad-hoc",
                this._selected_provider_key(),
                header_name,
                this.prefix_entry.get_text().strip(),
                "*"
            );

            bool valid = SignatureProfileManager.evaluate_profile(
                tmp_profile, this.request.body, sig_value, secret
            );

            this.request.signature_status = valid ? "valid" : "invalid";
            this.request.signature_profile_name = valid ? "Manual Check" : null;
            this.result_banner.set_title(valid
                ? _("Signature Valid — payload matches secret")
                : _("Signature Invalid — mismatch or expired timestamp"));
            this.result_banner.set_revealed(true);
            verification_updated(this.request.signature_status, this.request.signature_profile_name);
        }

        private void _on_save_profile_clicked() {
            string name = this.profile_name_entry.get_text().strip();
            string header_name = this.header_entry.get_text().strip();
            string secret = this.secret_entry.get_text();
            if (name.length == 0) {
                name = @"$(this._selected_provider_key().up()) Profile";
            }
            if (header_name.length == 0 || secret.length == 0) {
                this.result_banner.set_title(_("Enter header name and shared secret before saving"));
                this.result_banner.set_revealed(true);
                return;
            }

            var profile = new SignatureProfile.with_details(
                name,
                this._selected_provider_key(),
                header_name,
                this.prefix_entry.get_text().strip(),
                this.path_pattern_entry.get_text().strip()
            );

            this.profile_manager.add_profile(profile);
            this.profile_manager.set_profile_secret_async.begin(profile, secret);
            this.result_banner.set_title(@"Saved profile '$(name)' with secret in Keyring");
            this.result_banner.set_revealed(true);
        }
    }
}
