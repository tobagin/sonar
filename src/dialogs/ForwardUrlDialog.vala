/*
 * Modal dialog for adding a validated default webhook forwarding URL.
 */

using Gtk;
using Adw;
using GLib;
using Gee;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/forward_url_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/forward_url_dialog.ui")]
#endif
    public class ForwardUrlDialog : Adw.Dialog {
        [GtkChild] private unowned Button add_button;
        [GtkChild] private unowned Adw.EntryRow url_entry;

        private Gee.List<string> existing_urls;

        public signal void url_added(string url);

        /**
         * Creates a modal dialog to validate and emit a new default forwarding URL.
         */
        public ForwardUrlDialog(Gee.List<string> existing_urls) {
            Object();
            this.existing_urls = existing_urls;

            this.add_button.clicked.connect(this._on_add_clicked);
            this.url_entry.entry_activated.connect(this._on_add_clicked);
        }

        private void _on_add_clicked() {
            string url = this.url_entry.get_text().strip();
            if (url.length == 0) {
                this._show_error(_("Missing URL"), _("Enter a target URL before adding."));
                return;
            }
            string? val_err;
            if (!ValidationUtils.validate_forward_url(url, true, out val_err)) {
                this._show_error(_("Invalid Target URL"), val_err ?? _("Enter a valid http:// or https:// URL."));
                return;
            }
            if (this.existing_urls.contains(url)) {
                this._show_error(_("Duplicate URL"), _("This URL is already in the default forward list."));
                return;
            }

            this.url_added(url);
            this.close();
        }

        private void _show_error(string title, string message) {
            var alert = new Adw.AlertDialog(title, message);
            alert.add_response("ok", _("OK"));
            alert.present(this);
        }
    }
}
