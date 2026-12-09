/*
 * Modal dialog for creating a path-based webhook forwarding rule.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/forward_rule_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/forward_rule_dialog.ui")]
#endif
    public class ForwardRuleDialog : Adw.Dialog {
        [GtkChild] private unowned Button add_button;
        [GtkChild] private unowned Adw.EntryRow name_entry;
        [GtkChild] private unowned Adw.EntryRow path_entry;
        [GtkChild] private unowned Adw.EntryRow url_entry;

        public signal void rule_added(string name, string path_pattern, string target_url);

        /**
         * Creates a modal dialog for validating and submitting a new path routing rule.
         */
        public ForwardRuleDialog() {
            Object();

            this.add_button.clicked.connect(this._on_add_clicked);
            this.url_entry.entry_activated.connect(this._on_add_clicked);
        }

        private void _on_add_clicked() {
            string name = this.name_entry.get_text().strip();
            string path_pat = this.path_entry.get_text().strip();
            string url = this.url_entry.get_text().strip();

            if (name.length == 0 || url.length == 0) {
                this._show_error(_("Missing Information"), _("Rule name and target URL are required."));
                return;
            }
            string? val_err;
            if (!ValidationUtils.validate_forward_url(url, true, out val_err)) {
                this._show_error(_("Invalid Target URL"), val_err ?? _("Enter a valid http:// or https:// URL."));
                return;
            }

            this.rule_added(name, path_pat.length > 0 ? path_pat : "*", url);
            this.close();
        }

        private void _show_error(string title, string message) {
            var alert = new Adw.AlertDialog(title, message);
            alert.add_response("ok", _("OK"));
            alert.present(this);
        }
    }
}
