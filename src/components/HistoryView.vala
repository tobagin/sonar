/*
 * History view component for managing request history.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Manages the history view display, live search/method filtering, deletion, and analytics.
     */
    public class HistoryView : GLib.Object {
        private ListBox history_list;
        private SearchEntry search_entry;
        private DropDown method_filter;
        private unowned MainWindow parent_window;
        private RequestStorage storage;

        public signal void history_item_deleted(string request_id);
        public signal void show_toast(string message, int timeout = 3);
        public signal void export_requested();
        public signal void request_selected(WebhookRequest request);

        public HistoryView(ListBox history_list,
                          SearchEntry search_entry,
                          DropDown method_filter,
                          MainWindow parent_window,
                          RequestStorage storage) {
            this.history_list = history_list;
            this.search_entry = search_entry;
            this.method_filter = method_filter;
            this.parent_window = parent_window;
            this.storage = storage;

            this._setup_method_filter();
            this._connect_signals();
        }

        private void _setup_method_filter() {
            var methods = new string[] {
                "All Methods", "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"
            };
            this.method_filter.set_model(new StringList(methods));
            this.method_filter.set_selected(0);
        }

        private void _connect_signals() {
            this.search_entry.search_changed.connect(this.apply_filters);
            this.method_filter.notify["selected"].connect(this.apply_filters);
        }

        public void load_history() {
            Widget? child = this.history_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.history_list.remove(child);
                child = next;
            }

            var history = this.storage.get_history();
            foreach (var request in history) {
                var row = new RequestRow(request, this.parent_window, true);
                row.row_selected.connect((req) => request_selected(req));
                this.history_list.append(row);
            }

            this.apply_filters();
        }

        public void apply_filters() {
            string search_text = this.search_entry.get_text().strip().down();

            var methods_model = this.method_filter.get_model() as StringList;
            string? selected_method = null;
            if (methods_model != null) {
                uint selected_index = this.method_filter.get_selected();
                if (selected_index < methods_model.get_n_items()) {
                    selected_method = methods_model.get_string(selected_index);
                }
            }

            Widget? child = this.history_list.get_first_child();
            while (child != null) {
                if (child is RequestRow) {
                    var row = (RequestRow) child;
                    var request = row.get_request();

                    bool text_matches = search_text.length == 0 ||
                                      request.method.down().contains(search_text) ||
                                      request.path.down().contains(search_text) ||
                                      request.body.down().contains(search_text);

                    bool method_matches = selected_method == null ||
                                        selected_method == "All Methods" ||
                                        request.method == selected_method;

                    child.set_visible(text_matches && method_matches);
                }
                child = child.get_next_sibling();
            }
        }

        public void export_history() {
            export_requested();
        }

        public void import_history() {
            var file_dialog = new Gtk.FileDialog();
            file_dialog.set_title(_("Import History"));
            var filters = new GLib.ListStore(typeof(Gtk.FileFilter));

            var json_filter = new Gtk.FileFilter();
            json_filter.name = _("Sonar JSON");
            json_filter.add_pattern("*.json");
            filters.append(json_filter);

            var har_filter = new Gtk.FileFilter();
            har_filter.name = _("HTTP Archive (HAR)");
            har_filter.add_pattern("*.har");
            filters.append(har_filter);
            file_dialog.set_filters(filters);

            file_dialog.open.begin(this.parent_window, null, (obj, res) => {
                try {
                    var file = file_dialog.open.end(res);
                    if (file != null) this._import_file(file);
                } catch (Error e) {
                    if (!(e is Gtk.DialogError.CANCELLED)) {
                        show_toast(_("Import failed: ") + e.message);
                    }
                }
            });
        }

        private void _import_file(File file) {
            try {
                string basename = file.get_basename().down();
                Gee.ArrayList<WebhookRequest> requests = basename.has_suffix(".har")
                    ? ImportUtils.import_from_har(file)
                    : ImportUtils.import_from_json(file);

                if (requests.size > 0) {
                    foreach (var request in requests) {
                        ProviderDetector.annotate_request(request);
                        this.storage.add_request(request);
                    }
                    show_toast(@"Imported $(requests.size) requests successfully");
                    this.load_history();
                } else {
                    show_toast(_("No valid requests found in file"));
                }
            } catch (Error e) {
                show_toast(_("Error importing file: ") + e.message);
            }
        }

        public void show_clear_confirmation() {
            var dialog = new Adw.AlertDialog(
                _("Clear All History"),
                _("Are you sure you want to clear all request history? This action cannot be undone.")
            );

            dialog.add_response("cancel", _("Cancel"));
            dialog.add_response("clear", _("Clear History"));
            dialog.set_response_appearance("clear", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response("cancel");
            dialog.set_close_response("cancel");

            dialog.response.connect((response) => {
                if (response == "clear") {
                    this.storage.clear_history();
                    this.load_history();
                    show_toast("History cleared");
                }
            });

            dialog.present(this.parent_window);
        }

        public void show_delete_item_confirmation(string request_id) {
            var dialog = new Adw.AlertDialog(
                _("Delete Request"),
                _("Are you sure you want to delete this request from history? This action cannot be undone.")
            );

            dialog.add_response("cancel", _("Cancel"));
            dialog.add_response("delete", _("Delete"));
            dialog.set_response_appearance("delete", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response("cancel");
            dialog.set_close_response("cancel");

            dialog.response.connect((response) => {
                if (response == "delete") {
                    if (this.storage.remove_from_history(request_id)) {
                        this.load_history();
                        show_toast("Request deleted from history");
                        history_item_deleted(request_id);
                    }
                }
            });

            dialog.present(this.parent_window);
        }

        public void show_statistics() {
            var dialog = new StatisticsDialog(this.storage);
            dialog.present(this.parent_window);
        }
    }
}
