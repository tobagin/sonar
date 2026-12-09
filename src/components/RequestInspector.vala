/*
 * Rich workbench request inspector pane for body, headers, query params, and decoded payloads.
 */

using Gtk;
using Adw;
using GtkSource;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/request_inspector.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/request_inspector.ui")]
#endif
    public class RequestInspector : Gtk.Box {
        [GtkChild] private unowned Gtk.Stack content_stack;
        [GtkChild] private unowned Label method_badge;
        [GtkChild] private unowned Label path_label;
        [GtkChild] private unowned Label provider_badge;
        [GtkChild] private unowned Label signature_badge;
        [GtkChild] private unowned Button star_button;
        [GtkChild] private unowned Button delete_button;
        [GtkChild] private unowned Label meta_label;
        [GtkChild] private unowned Box tags_bar_container;
        [GtkChild] private unowned Button replay_button;
        [GtkChild] private unowned ToggleButton redact_toggle;
        [GtkChild] private unowned Button copy_curl_button;
        [GtkChild] private unowned Button copy_http_button;
        [GtkChild] private unowned Button copy_json_button;
        [GtkChild] private unowned Button compare_button;
        [GtkChild] private unowned Button save_template_button;
        [GtkChild] private unowned Button verify_signature_button;
        [GtkChild] private unowned ToggleButton json_tree_toggle;
        [GtkChild] private unowned Label body_status_label;
        [GtkChild] private unowned Button copy_body_button;
        [GtkChild] private unowned Gtk.Stack body_stack;
        [GtkChild] private unowned GtkSource.View body_view;
        [GtkChild] private unowned ScrolledWindow tree_scroll;
        [GtkChild] private unowned Label headers_count_label;
        [GtkChild] private unowned Button copy_headers_button;
        [GtkChild] private unowned ListBox headers_list;
        [GtkChild] private unowned ListBox query_list;
        [GtkChild] private unowned Box decoded_box;
        [GtkChild] private unowned Box forwarding_container;
        [GtkChild] private unowned Box schema_container;
        [GtkChild] private unowned Box stream_container;

        private WebhookRequest? current_request = null;
        private RequestStorage? storage = null;
        private JsonTreeView json_tree;
        private ForwardingResultsTab forwarding_tab;
        private SchemaCodegenTab schema_tab;
        private ProtocolStreamTab stream_tab;
        private TagsCollectionBar tags_bar;
        private bool is_history_mode = false;
        private GLib.Settings? settings = null;

        public signal void edit_replay_requested(WebhookRequest request);
        public signal void compare_requested(WebhookRequest request);
        public signal void save_template_requested(WebhookRequest request);
        public signal void verify_signature_requested(WebhookRequest request);
        public signal void delete_requested(WebhookRequest request);
        public signal void starred_toggled(WebhookRequest request);
        public signal void metadata_changed(WebhookRequest request);
        public signal void toast_requested(string message);

        public RequestInspector() {
            Object();
            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                this.settings = new GLib.Settings(Config.APP_ID);
            }
            this._setup_widgets();
            this._connect_signals();
        }

        public void set_storage(RequestStorage storage) {
            this.storage = storage;
            this.schema_tab.set_storage(storage);
        }

        public void set_collection_manager(CollectionManager mgr) {
            this.tags_bar.set_managers(this.storage, mgr);
        }

        public void refresh_forwarding_results() {
            this.forwarding_tab.show_request(this.current_request);
        }

        public void refresh_stream() {
            this.stream_tab.show_request(this.current_request);
        }

        public void set_history_mode(bool history_mode) {
            this.is_history_mode = history_mode;
            this.delete_button.set_visible(history_mode && this.current_request != null);
        }

        private void _setup_widgets() {
            SourceViewHelper.configure(this.body_view, "json");
            this.json_tree = new JsonTreeView();
            this.json_tree.value_copied.connect((msg) => toast_requested(msg));
            this.tree_scroll.set_child(this.json_tree);

            this.forwarding_tab = new ForwardingResultsTab();
            this.forwarding_container.append(this.forwarding_tab);

            this.schema_tab = new SchemaCodegenTab();
            this.schema_tab.toast_requested.connect((msg) => toast_requested(msg));
            this.schema_container.append(this.schema_tab);

            this.stream_tab = new ProtocolStreamTab();
            this.stream_container.append(this.stream_tab);

            this.tags_bar = new TagsCollectionBar();
            this.tags_bar.metadata_changed.connect((req) => metadata_changed(req));
            this.tags_bar_container.append(this.tags_bar);

            if (this.settings != null) {
                this.settings.bind("redaction-enabled", this.redact_toggle, "active", SettingsBindFlags.DEFAULT);
            }

            this.content_stack.set_visible_child_name("empty");
        }

        private void _connect_signals() {
            this.star_button.clicked.connect(() => {
                if (this.current_request == null) return;
                this.current_request.is_starred = !this.current_request.is_starred;
                this._update_star_button();
                starred_toggled(this.current_request);
            });

            this.delete_button.clicked.connect(() => {
                if (this.current_request != null) delete_requested(this.current_request);
            });
            this.replay_button.clicked.connect(() => {
                if (this.current_request != null) edit_replay_requested(this.current_request);
            });
            this.compare_button.clicked.connect(() => {
                if (this.current_request != null) compare_requested(this.current_request);
            });
            this.save_template_button.clicked.connect(() => {
                if (this.current_request != null) save_template_requested(this.current_request);
            });
            this.verify_signature_button.clicked.connect(() => {
                if (this.current_request != null) verify_signature_requested(this.current_request);
            });

            this.copy_body_button.clicked.connect(() => {
                var r = this._get_display_request();
                if (r != null) this._copy_text(r.get_formatted_body(), _("Body copied"));
            });
            this.copy_headers_button.clicked.connect(() => {
                var r = this._get_display_request();
                if (r != null) this._copy_text(r.get_formatted_headers(), _("Headers copied"));
            });
            this.copy_curl_button.clicked.connect(() => {
                var r = this._get_display_request();
                if (r != null) this._copy_text(ExportUtils.export_to_curl(r), _("Copied as cURL command"));
            });
            this.copy_http_button.clicked.connect(() => {
                var r = this._get_display_request();
                if (r != null) this._copy_text(ExportUtils.export_to_http(r), _("Copied as HTTP request"));
            });
            this.copy_json_button.clicked.connect(() => {
                var r = this._get_display_request();
                if (r == null) return;
                var gen = new Json.Generator();
                gen.set_root(r.to_json());
                gen.pretty = true;
                gen.indent = 2;
                this._copy_text(gen.to_data(null), _("Request JSON copied"));
            });

            this.json_tree_toggle.toggled.connect(() => {
                this.body_stack.set_visible_child_name(
                    this.json_tree_toggle.get_active() ? "tree" : "source"
                );
            });
            this.redact_toggle.toggled.connect(() => {
                if (this.current_request != null) this.show_request(this.current_request);
            });
        }

        public void show_request(WebhookRequest? request) {
            this.current_request = request;
            if (request == null) {
                this.content_stack.set_visible_child_name("empty");
                return;
            }

            WebhookRequest display_req = this.redact_toggle.get_active()
                ? PrivacyRedactor.redact_request(request)
                : request;

            this.content_stack.set_visible_child_name("detail");
            this.delete_button.set_visible(this.is_history_mode);

            this._update_method_badge(request.method);
            this.path_label.set_label(request.path);
            this._update_provider_badge();
            this.refresh_signature_badge();
            this._update_star_button();

            string ct = request.content_type ?? "none";
            string red_tag = this.redact_toggle.get_active() ? " · [REDACTED]" : "";
            this.meta_label.set_label(
                @"$(request.timestamp.format("%Y-%m-%d %H:%M:%S")) · $(request.protocol) · $ct · $(request.body.length) B$red_tag"
            );

            this._populate_body(display_req);
            this._populate_kv_list(this.headers_list, display_req.headers, _("No headers"));
            this.headers_count_label.set_label(@"$(display_req.headers.size()) headers");
            this._populate_kv_list(this.query_list, display_req.query_params, _("No query parameters"));
            this._populate_decoded(display_req);
            this.forwarding_tab.show_request(request);
            this.schema_tab.show_request(display_req);
            this.stream_tab.show_request(request);
            this.tags_bar.show_request(request);
        }

        public WebhookRequest? get_current_request() {
            return this.current_request;
        }

        public void update_compare_label(bool has_selection) {
            this.compare_button.set_label(has_selection ? _("Compare with Selected") : _("Compare"));
        }

        public void refresh_star_state() {
            this._update_star_button();
        }

        public void refresh_signature_badge() {
            this.signature_badge.remove_css_class("success");
            this.signature_badge.remove_css_class("error");
            if (this.current_request == null) {
                this.signature_badge.set_visible(false);
                return;
            }
            if (this.current_request.signature_status == "valid") {
                this.signature_badge.set_label(_("Verified"));
                this.signature_badge.add_css_class("success");
                this.signature_badge.set_visible(true);
            } else if (this.current_request.signature_status == "invalid") {
                this.signature_badge.set_label(_("Invalid Sig"));
                this.signature_badge.add_css_class("error");
                this.signature_badge.set_visible(true);
            } else {
                this.signature_badge.set_visible(false);
            }
        }

        private void _update_provider_badge() {
            if (this.current_request == null || this.current_request.provider == null) {
                this.provider_badge.set_visible(false);
                return;
            }
            string text = this.current_request.provider;
            if (this.current_request.event_type != null && this.current_request.event_type.length > 0) {
                text += @" · $(this.current_request.event_type)";
            }
            this.provider_badge.set_label(text);
            this.provider_badge.set_visible(true);
        }

        private void _update_method_badge(string method) {
            this.method_badge.set_label(method);
            foreach (var cls in new string[] { "success", "accent", "warning", "error", "neutral" }) {
                this.method_badge.remove_css_class(cls);
            }
            switch (method.up()) {
                case "GET": this.method_badge.add_css_class("success"); break;
                case "POST":
                case "PATCH": this.method_badge.add_css_class("accent"); break;
                case "PUT": this.method_badge.add_css_class("warning"); break;
                case "DELETE": this.method_badge.add_css_class("error"); break;
                default: this.method_badge.add_css_class("neutral"); break;
            }
        }

        private void _update_star_button() {
            if (this.current_request != null && this.current_request.is_starred) {
                this.star_button.set_icon_name("starred-symbolic");
                this.star_button.add_css_class("accent");
            } else {
                this.star_button.set_icon_name("non-starred-symbolic");
                this.star_button.remove_css_class("accent");
            }
        }

        private void _populate_body(WebhookRequest request) {
            string formatted = request.get_formatted_body();
            this.body_view.get_buffer().set_text(formatted.length > 0 ? formatted : _("<empty body>"), -1);
            SourceViewHelper.set_language_for_content_type(this.body_view, request.content_type, request.body);

            bool has_json_tree = this.json_tree.load_json(request.body);
            this.json_tree_toggle.set_sensitive(has_json_tree);
            if (!has_json_tree && this.json_tree_toggle.get_active()) {
                this.json_tree_toggle.set_active(false);
            }
            this.body_status_label.set_label(has_json_tree ? _("Valid JSON") : "");
        }

        private void _populate_kv_list(ListBox list, HashTable<string, string> table, string empty_text) {
            Widget? child = list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                list.remove(child);
                child = next;
            }

            if (table.size() == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(empty_text);
                list.append(empty_row);
                return;
            }

            table.foreach((k, v) => {
                var row = new Adw.ActionRow();
                row.set_title(k);
                row.set_subtitle(v);
                row.set_subtitle_selectable(true);

                var copy_btn = new Button.from_icon_name("edit-copy-symbolic");
                copy_btn.set_valign(Align.CENTER);
                copy_btn.add_css_class("flat");
                copy_btn.set_tooltip_text(_("Copy value"));
                copy_btn.clicked.connect(() => this._copy_text(v, @"Copied $k"));
                row.add_suffix(copy_btn);

                list.append(row);
            });
        }

        private void _populate_decoded(WebhookRequest request) {
            Widget? child = this.decoded_box.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.decoded_box.remove(child);
                child = next;
            }

            var sections = PayloadDecoder.decode_request(request);
            if (sections.size == 0) {
                var status = new Adw.StatusPage();
                status.set_icon_name("dialog-password-symbolic");
                status.set_title(_("No Encoded Payloads Detected"));
                status.set_description(_("Form fields, JWT claims, and Base64 segments will appear here automatically."));
                this.decoded_box.append(status);
                return;
            }

            foreach (var sec in sections) {
                var group = new Box(Orientation.VERTICAL, 6);
                var hdr = new Box(Orientation.HORIZONTAL, 8);

                var title_lbl = new Label(sec.title);
                title_lbl.add_css_class("heading");
                title_lbl.set_xalign(0);
                title_lbl.set_hexpand(true);
                hdr.append(title_lbl);

                var kind_lbl = new Label(sec.kind.up());
                kind_lbl.add_css_class("tag");
                hdr.append(kind_lbl);

                var copy_btn = new Button.from_icon_name("edit-copy-symbolic");
                copy_btn.add_css_class("flat");
                copy_btn.clicked.connect(() => this._copy_text(sec.content, @"Copied $(sec.title)"));
                hdr.append(copy_btn);
                group.append(hdr);

                var scrolled = new ScrolledWindow();
                scrolled.set_min_content_height(110);
                scrolled.add_css_class("card");
                var tv = new TextView();
                tv.set_editable(false);
                tv.set_monospace(true);
                tv.set_wrap_mode(WrapMode.WORD_CHAR);
                tv.set_top_margin(8);
                tv.set_bottom_margin(8);
                tv.set_left_margin(8);
                tv.set_right_margin(8);
                tv.get_buffer().set_text(sec.content, -1);
                scrolled.set_child(tv);
                group.append(scrolled);

                this.decoded_box.append(group);
            }
        }

        private WebhookRequest? _get_display_request() {
            if (this.current_request == null) return null;
            return this.redact_toggle.get_active()
                ? PrivacyRedactor.redact_request(this.current_request)
                : this.current_request;
        }

        private void _copy_text(string text, string toast_msg) {
            var win = this.get_root() as Gtk.Window;
            if (win != null) {
                win.get_clipboard().set_text(text);
                toast_requested(toast_msg);
            }
        }
    }
}
