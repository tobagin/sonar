/*
 * Dialog for exporting webhook requests in JSON, HAR, CSV, or cURL format.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/export_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/export_dialog.ui")]
#endif
    public class ExportDialog : Adw.Dialog {
        [GtkChild] private unowned Button export_button;
        [GtkChild] private unowned Adw.ComboRow scope_row;
        [GtkChild] private unowned Adw.ComboRow format_row;
        [GtkChild] private unowned Adw.ActionRow count_row;
        [GtkChild] private unowned Adw.SwitchRow redact_export_switch;

        private RequestStorage storage;
        private Gee.ArrayList<WebhookRequest> filtered_requests;

        public signal void notify_message(string message);

        public ExportDialog(RequestStorage storage,
                           Gee.ArrayList<WebhookRequest> filtered_requests,
                           bool default_history = false) {
            Object();
            this.storage = storage;
            this.filtered_requests = filtered_requests;

            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                var settings = new GLib.Settings(Config.APP_ID);
                this.redact_export_switch.set_active(settings.get_boolean("redaction-enabled"));
            }

            if (default_history) {
                this.scope_row.set_selected(2);
            }

            this.export_button.clicked.connect(this._on_export_clicked);
            this.scope_row.notify["selected"].connect(this._update_preview_count);

            this._update_preview_count();
        }

        private Gee.ArrayList<WebhookRequest> _resolve_requests() {
            var result = new Gee.ArrayList<WebhookRequest>();
            switch (this.scope_row.get_selected()) {
                case 0: // Current Requests
                    foreach (var r in this.storage.get_requests()) {
                        result.add(r);
                    }
                    break;
                case 1: // Filtered Requests
                    result.add_all(this.filtered_requests);
                    break;
                case 2: // All History
                    foreach (var r in this.storage.get_history()) {
                        result.add(r);
                    }
                    break;
                case 3: // Starred Requests
                    var seen = new Gee.HashSet<string>();
                    foreach (var r in this.storage.get_requests()) {
                        if (r.is_starred && seen.add(r.id)) {
                            result.add(r);
                        }
                    }
                    foreach (var r in this.storage.get_history()) {
                        if (r.is_starred && seen.add(r.id)) {
                            result.add(r);
                        }
                    }
                    break;
            }
            return result;
        }

        private ExportFormat _resolve_format() {
            switch (this.format_row.get_selected()) {
                case 1: return ExportFormat.HAR;
                case 2: return ExportFormat.CSV;
                case 3: return ExportFormat.CURL;
                case 0:
                default:
                    return ExportFormat.JSON;
            }
        }

        private void _update_preview_count() {
            var list = this._resolve_requests();
            int n = list.size;
            this.count_row.set_subtitle(n == 1 ? _("1 request") : @"$n requests");
            this.export_button.set_sensitive(n > 0);
        }

        private void _on_export_clicked() {
            var requests = this._resolve_requests();
            if (requests.size == 0) {
                notify_message(_("No requests match the selected scope"));
                return;
            }

            var format = this._resolve_format();
            string ext = ExportUtils.get_file_extension(format);

            if (this.redact_export_switch.get_active()) {
                requests = PrivacyRedactor.redact_requests(requests);
            }

            string exported_data;
            try {
                exported_data = ExportUtils.export_requests(requests, format);
            } catch (GLib.Error e) {
                notify_message(_("Export failed: ") + e.message);
                return;
            }

            var file_dialog = new Gtk.FileDialog();
            file_dialog.set_title(_("Save Exported Requests"));
            file_dialog.set_initial_name(@"sonar-export.$ext");

            var parent_window = this.get_root() as Gtk.Window;
            file_dialog.save.begin(parent_window, null, (obj, res) => {
                try {
                    var file = file_dialog.save.end(res);
                    if (file != null) {
                        file.replace_contents(
                            exported_data.data,
                            null,
                            false,
                            FileCreateFlags.REPLACE_DESTINATION,
                            null
                        );
                        notify_message(@"Exported $(requests.size) requests as $(ext.up())");
                        this.close();
                    }
                } catch (GLib.Error e) {
                    if (!(e is Gtk.DialogError.CANCELLED)) {
                        notify_message(_("Export failed: ") + e.message);
                    }
                }
            });
        }
    }
}
