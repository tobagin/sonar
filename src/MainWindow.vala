/*
 * Main workbench window for the Sonar webhook inspector.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/main_window.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/main_window.ui")]
#endif
    public class MainWindow : Adw.ApplicationWindow {
        [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
        [GtkChild] private unowned Button header_history_button;
        [GtkChild] private unowned Button history_button;
        [GtkChild] private unowned Button stop_tunnel_button;
        [GtkChild] private unowned MenuButton primary_menu_button;
        [GtkChild] private unowned MenuButton provider_menu_button;
        [GtkChild] private unowned Adw.Banner status_banner;
        [GtkChild] private unowned Adw.Banner stop_tunnel_banner;
        [GtkChild] private unowned Stack main_stack;
        [GtkChild] private unowned StatusPage empty_page;
        [GtkChild] private unowned Box tunnel_controls;
        [GtkChild] private unowned Button setup_token_button;
        [GtkChild] private unowned Box start_tunnel_container;
        [GtkChild] private unowned Button start_tunnel_button;
        [GtkChild] private unowned Gtk.Spinner tunnel_spinner;
        [GtkChild] private unowned Button copy_url_button;
        [GtkChild] private unowned Label url_label;
        [GtkChild] private unowned Button clear_button;
        [GtkChild] private unowned Button filter_button;
        [GtkChild] private unowned ToggleButton bulk_mode_button;
        [GtkChild] private unowned Revealer bulk_revealer;
        [GtkChild] private unowned Button bulk_select_all_button;
        [GtkChild] private unowned Button bulk_replay_button;
        [GtkChild] private unowned Revealer filter_revealer;
        [GtkChild] private unowned SearchEntry requests_search_entry;
        [GtkChild] private unowned DropDown requests_method_filter;
        [GtkChild] private unowned DropDown requests_content_type_filter;
        [GtkChild] private unowned DropDown requests_time_filter;
        [GtkChild] private unowned ToggleButton starred_only_toggle;
        [GtkChild] private unowned Button clear_filters_button;
        [GtkChild] private unowned Adw.NavigationSplitView requests_split_view;
        [GtkChild] private unowned ListBox request_list;
        [GtkChild] private unowned Box requests_inspector_container;
        [GtkChild] private unowned SearchEntry history_search_entry;
        [GtkChild] private unowned DropDown history_method_filter;
        [GtkChild] private unowned Button clear_history_button;
        [GtkChild] private unowned Button history_stats_button;
        [GtkChild] private unowned Button export_history_button;
        [GtkChild] private unowned Button import_history_button;
        [GtkChild] private unowned Button back_to_requests_button;
        [GtkChild] private unowned Adw.NavigationSplitView history_split_view;
        [GtkChild] private unowned ListBox history_list;
        [GtkChild] private unowned Box history_inspector_container;
        [GtkChild] private unowned Button mobile_history_button;

        private RequestStorage storage;
        private WebhookServer server;
        private TunnelManager tunnel_manager;
        private Gee.HashMap<string, RequestRow> request_rows;

        private FilterManager filter_manager;
        private HistoryView history_view;
        private ComparisonManager comparison_manager;
        private TunnelController tunnel_controller;
        private RequestInspector requests_inspector;
        private RequestInspector history_inspector;

        private Gee.ArrayList<WebhookRequest> pending_requests;
        private uint batch_timeout_id = 0;
        private const int BATCH_INTERVAL_MS = 100;

        construct {
            this.request_rows = new Gee.HashMap<string, RequestRow>();
            this.pending_requests = new Gee.ArrayList<WebhookRequest>();
        }

        public MainWindow(Adw.Application app, RequestStorage storage,
                         WebhookServer server, TunnelManager tunnel_manager) {
            Object(application: app);

            this.storage = storage;
            this.server = server;
            this.tunnel_manager = tunnel_manager;

            this.set_default_size(1080, 680);
            this._initialize_components();
            this._connect_signals();
            this._update_ui_state();
            this.tunnel_controller.update_ui_state();
        }

        private void _initialize_components() {
            this.requests_inspector = new RequestInspector();
            this.requests_inspector.set_storage(this.storage);
            this.requests_inspector.set_collection_manager(this.server.collection_manager);
            this.requests_inspector_container.append(this.requests_inspector);
            this._wire_inspector(this.requests_inspector, false);

            this.history_inspector = new RequestInspector();
            this.history_inspector.set_storage(this.storage);
            this.history_inspector.set_collection_manager(this.server.collection_manager);
            this.history_inspector.set_history_mode(true);
            this.history_inspector_container.append(this.history_inspector);
            this._wire_inspector(this.history_inspector, true);

            this.filter_manager = new FilterManager(
                this.requests_search_entry,
                this.requests_method_filter,
                this.requests_content_type_filter,
                this.requests_time_filter,
                this.starred_only_toggle,
                this.storage,
                this.request_rows
            );

            this.history_view = new HistoryView(
                this.history_list,
                this.history_search_entry,
                this.history_method_filter,
                this,
                this.storage
            );
            this.history_view.show_toast.connect((msg, timeout) => this.show_toast(msg, timeout));
            this.history_view.export_requested.connect(() => this.export_requests(true));
            this.history_view.request_selected.connect((req) => {
                this.history_inspector.show_request(req);
                this.history_split_view.set_show_content(true);
            });
            this.history_view.history_item_deleted.connect((req_id) => {
                var cur = this.history_inspector.get_current_request();
                if (cur != null && cur.id == req_id) {
                    this.history_inspector.show_request(null);
                }
            });

            this.comparison_manager = new ComparisonManager(this, this.request_rows);
            this.comparison_manager.show_toast.connect((msg, timeout) => this.show_toast(msg, timeout));
            this.comparison_manager.comparison_state_changed.connect(() => {
                bool has_sel = this.comparison_manager.get_comparison_request() != null;
                this.requests_inspector.update_compare_label(has_sel);
                this.history_inspector.update_compare_label(has_sel);
            });

            this.tunnel_controller = new TunnelController(
                this.status_banner, this.empty_page, this.setup_token_button,
                this.start_tunnel_container, this.start_tunnel_button, this.tunnel_spinner,
                this.copy_url_button, this.stop_tunnel_button, this.stop_tunnel_banner,
                this.tunnel_controls, this.url_label,
                this.tunnel_manager, this.server, this.storage
            );
            this.tunnel_controller.copy_url_clicked.connect(this.copy_tunnel_url);
            this.tunnel_controller.show_preferences_dialog.connect(this._open_preferences);
            this.tunnel_controller.show_error_dialog.connect(this._show_error_dialog);
            this.tunnel_controller.port_in_use_detected.connect(this._show_port_in_use_dialog);
            this.tunnel_controller.bind_provider_switcher(this.provider_menu_button, this, this);
        }

        private void _wire_inspector(RequestInspector inspector, bool history_mode) {
            inspector.toast_requested.connect((msg) => this.show_toast(msg));
            inspector.edit_replay_requested.connect((req) => {
                var dialog = new RequestComposerDialog(req, this.storage, this.server.get_port());
                dialog.notify_message.connect((msg) => this.show_toast(msg));
                dialog.present(this);
            });
            inspector.compare_requested.connect((req) => {
                if (this.comparison_manager.get_comparison_request() == null) {
                    this.comparison_manager.select_for_comparison(req);
                } else {
                    this.comparison_manager.compare_with_selected(req);
                }
            });
            inspector.save_template_requested.connect((req) => {
                TemplatesDialog.prompt_save_from_request(this, this.storage, req, (msg) => this.show_toast(msg));
            });
            inspector.metadata_changed.connect((req) => {
                var row = this.request_rows.get(req.id);
                if (row != null) row.refresh_subtitle();
                this.filter_manager.apply_filters();
            });
            inspector.verify_signature_requested.connect((req) => {
                var dialog = new SignatureVerifierDialog(req, this.server.signature_manager);
                dialog.verification_updated.connect((status, profile) => {
                    inspector.refresh_signature_badge();
                    var row = this.request_rows.get(req.id);
                    if (row != null) row.update_signature_badge();
                });
                dialog.present(this);
            });
            inspector.starred_toggled.connect((req) => {
                this.on_request_starred_changed(req);
                var row = this.request_rows.get(req.id);
                if (row != null) row.update_starred_state();
            });
            if (history_mode) {
                inspector.delete_requested.connect((req) => this.delete_from_history(req.id));
            }
        }

        private void _connect_signals() {
            this.clear_button.clicked.connect(this._show_clear_requests_confirmation);
            this.header_history_button.clicked.connect(this.view_history);
            this.history_button.clicked.connect(this.view_history);
            this.mobile_history_button.clicked.connect(this.view_history);
            this.clear_history_button.clicked.connect(() => this.history_view.show_clear_confirmation());
            this.history_stats_button.clicked.connect(() => this.history_view.show_statistics());
            this.export_history_button.clicked.connect(() => this.export_requests(true));
            this.import_history_button.clicked.connect(this.import_history);
            this.back_to_requests_button.clicked.connect(this._show_requests_or_empty);

            this.filter_button.clicked.connect(() => {
                this.filter_revealer.set_reveal_child(!this.filter_revealer.get_reveal_child());
            });
            this.clear_filters_button.clicked.connect(() => this.filter_manager.clear_filters());

            this.bulk_mode_button.toggled.connect(this._on_bulk_mode_toggled);
            this.bulk_select_all_button.clicked.connect(this._select_all_visible_rows);
            this.bulk_replay_button.clicked.connect(this._open_bulk_replay);

            this.storage.request_added.connect(this._on_request_added);
            this.storage.requests_cleared.connect(this._on_requests_cleared);
            this.storage.history_changed.connect(this._update_ui_state);
            this.server.request_forwarded.connect((req) => {
                Idle.add(() => {
                    var cur = this.requests_inspector.get_current_request();
                    if (cur != null && cur.id == req.id) this.requests_inspector.refresh_forwarding_results();
                    return Source.REMOVE;
                });
            });
            this.server.ws_frame_received.connect((req, frame) => {
                Idle.add(() => {
                    var cur = this.requests_inspector.get_current_request();
                    if (cur != null && cur.id == req.id) this.requests_inspector.refresh_stream();
                    return Source.REMOVE;
                });
            });

            this._setup_window_actions();
        }

        private void _setup_window_actions() {
            var export_action = new SimpleAction("export-requests", null);
            export_action.activate.connect(() => this.export_requests(false));
            this.add_action(export_action);

            var help_action = new SimpleAction("show-help-overlay", null);
            help_action.activate.connect(() => {
                var dialog = new ShortcutsDialog();
                dialog.present(this);
            });
            this.add_action(help_action);

            var app = this.get_application() as Gtk.Application;
            if (app != null) {
                app.set_accels_for_action("win.show-help-overlay", {"<primary>question"});
                app.set_accels_for_action("win.export-requests", {"<primary>e"});
            }
        }

        private void _on_bulk_mode_toggled() {
            bool active = this.bulk_mode_button.get_active();
            this.bulk_revealer.set_reveal_child(active);
            foreach (var row in this.request_rows.values) {
                row.set_bulk_mode(active);
            }
        }

        private void _select_all_visible_rows() {
            foreach (var row in this.request_rows.values) {
                if (row.get_visible()) {
                    row.set_selected_for_bulk(true);
                }
            }
        }

        private void _open_bulk_replay() {
            var selected = new Gee.ArrayList<WebhookRequest>();
            foreach (var req in this.storage.get_requests()) {
                var row = this.request_rows.get(req.id);
                if (row != null && row.get_selected_for_bulk()) {
                    selected.add(req);
                }
            }
            if (selected.size == 0) {
                selected = this.filter_manager.get_filtered_requests();
            }
            if (selected.size == 0) {
                this.show_toast(_("No requests available to replay"));
                return;
            }
            var dialog = new BulkReplayDialog(selected, this.server.get_port());
            dialog.present(this);
        }

        private void _update_ui_state() {
            string current_page = this.main_stack.get_visible_child_name() ?? "empty";
            if (current_page != "history") {
                this._show_requests_or_empty();
            }
            this.clear_button.set_sensitive(this.storage.count() > 0);
            this.clear_history_button.set_sensitive(this.storage.count_history() > 0);
        }

        private void _show_requests_or_empty() {
            this.main_stack.set_visible_child_name(this.storage.count() > 0 ? "requests" : "empty");
        }

        private void _open_preferences() {
            if (this.application != null) {
                this.application.activate_action("preferences", null);
            }
        }

        private void _on_request_added(WebhookRequest request) {
            this.pending_requests.add(request);
            if (this.batch_timeout_id == 0) {
                this.batch_timeout_id = Timeout.add(BATCH_INTERVAL_MS, () => {
                    this._flush_pending_requests();
                    return Source.REMOVE;
                });
            }
        }

        private void _flush_pending_requests() {
            this.batch_timeout_id = 0;
            if (this.pending_requests.size == 0) return;

            Idle.add(() => {
                bool bulk_active = this.bulk_mode_button.get_active();
                foreach (var request in this.pending_requests) {
                    var row = new RequestRow(request, this, false);
                    row.set_bulk_mode(bulk_active);
                    row.row_selected.connect((req) => {
                        this.requests_inspector.show_request(req);
                        this.requests_split_view.set_show_content(true);
                    });
                    this.request_rows[request.id] = row;
                    this.request_list.append(row);
                    row.set_visible(this.filter_manager.request_matches_filters(request));

                    if (this.requests_inspector.get_current_request() == null && !this.requests_split_view.get_collapsed()) {
                        this.request_list.select_row(row);
                        this.requests_inspector.show_request(request);
                    }
                }
                this.pending_requests.clear();
                this._update_ui_state();
                this.tunnel_controller.update_ui_state();
                return Source.REMOVE;
            });
        }

        private void _on_requests_cleared() {
            Idle.add(() => {
                this.request_rows.clear();
                this.requests_inspector.show_request(null);
                Widget? child = this.request_list.get_first_child();
                while (child != null) {
                    var next = child.get_next_sibling();
                    this.request_list.remove(child);
                    child = next;
                }
                this.comparison_manager.clear_selection();
                this._update_ui_state();
                this.tunnel_controller.update_ui_state();
                return Source.REMOVE;
            });
        }

        private void _show_error_dialog(string title, string message) {
            var dialog = new Adw.AlertDialog(title, message);
            dialog.add_response("ok", _("OK"));
            dialog.present(this);
        }

        private void _show_port_in_use_dialog(int busy_port, int suggested_port) {
            string body = suggested_port > 0
                ? @"Another application is already using port $busy_port. Switch Sonar to port $suggested_port and start the tunnel?"
                : @"Another application is already using port $busy_port. Choose a different port in Preferences.";
            var dialog = new Adw.AlertDialog(@"Port $busy_port Is Already in Use", body);
            dialog.add_response("cancel", _("Cancel"));
            dialog.add_response("preferences", _("Change Port…"));
            if (suggested_port > 0) {
                dialog.add_response("switch", @"Use Port $suggested_port");
                dialog.set_response_appearance("switch", Adw.ResponseAppearance.SUGGESTED);
                dialog.set_default_response("switch");
            } else {
                dialog.set_default_response("preferences");
            }
            dialog.set_close_response("cancel");
            dialog.response.connect((resp) => {
                if (resp == "switch" && suggested_port > 0) this.tunnel_controller.switch_port_and_start(suggested_port);
                else if (resp == "preferences") this._open_preferences();
            });
            dialog.present(this);
        }

        private void _show_clear_requests_confirmation() {
            var dialog = new Adw.AlertDialog(
                _("Clear All Requests"),
                _("Are you sure you want to clear all current requests? This action cannot be undone.")
            );
            dialog.add_response("cancel", _("Cancel"));
            dialog.add_response("clear", _("Clear"));
            dialog.set_response_appearance("clear", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response("cancel");
            dialog.set_close_response("cancel");
            dialog.response.connect((response) => {
                if (response == "clear") this.storage.clear();
            });
            dialog.present(this);
        }

        public void show_toast(string message, int timeout = 3) {
            var toast = new Adw.Toast(message);
            toast.set_timeout(timeout);
            this.toast_overlay.add_toast(toast);
        }

        public void clear_requests() { this.storage.clear(); }

        public void copy_tunnel_url() {
            var public_url = this.tunnel_manager.get_public_url();
            if (public_url != null) {
                this.get_clipboard().set_text(public_url);
                this.show_toast(_("URL copied to clipboard"), 2);
            }
        }

        public void toggle_tunnel() { this.tunnel_controller.toggle_tunnel(); }

        public void refresh_ui() { this._update_ui_state(); this.tunnel_controller.update_ui_state(); }
        public void toggle_fullscreen() { if (this.is_fullscreen()) this.unfullscreen(); else this.fullscreen(); }

        public void update_mcp_menu_label(bool running) {
            var root = this.primary_menu_button.get_menu_model() as GLib.Menu;
            if (root == null) return;
            for (int i = 0; i < root.get_n_items(); i++) {
                var sec = root.get_item_link(i, GLib.Menu.LINK_SECTION) as GLib.Menu;
                if (sec == null || sec.get_n_items() == 0) continue;
                var act = sec.get_item_attribute_value(0, GLib.Menu.ATTRIBUTE_ACTION, VariantType.STRING);
                if (act != null && act.get_string() == "app.toggle-mcp") {
                    sec.remove(0);
                    sec.append(running ? _("Stop _MCP Server") : _("Start _MCP Server"), "app.toggle-mcp");
                    return;
                }
            }
        }

        public void view_history() {
            if ((this.main_stack.get_visible_child_name() ?? "empty") == "history") {
                this._show_requests_or_empty();
            } else {
                this.history_view.load_history();
                this.main_stack.set_visible_child_name("history");
            }
        }

        public void export_requests(bool default_history = false) {
            var dialog = new ExportDialog(this.storage, this.filter_manager.get_filtered_requests(), default_history);
            dialog.notify_message.connect((msg) => this.show_toast(msg));
            dialog.present(this);
        }

        public void import_history() { this.history_view.import_history(); }
        public void delete_from_history(string request_id) { this.history_view.show_delete_item_confirmation(request_id); }
        public SignatureProfileManager get_signature_manager() { return this.server.signature_manager; }

        public void on_request_starred_changed(WebhookRequest request) {
            this.storage.update_starred_status(request);
            this.filter_manager.apply_filters();
            var cur = this.requests_inspector.get_current_request();
            if (cur != null && cur.id == request.id) this.requests_inspector.refresh_star_state();
            var hcur = this.history_inspector.get_current_request();
            if (hcur != null && hcur.id == request.id) this.history_inspector.refresh_star_state();
        }

        public void save_request_as_template(WebhookRequest request, string name, string description) {
            this.storage.add_template(new RequestTemplate.from_request(request, name, description));
            this.show_toast(@"Template '$(name)' saved successfully");
        }
    }
}
