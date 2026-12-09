/*
 * Inspector tab for per-endpoint JSON Schema inference, drift warnings, and typed code generation.
 */

using Gtk;
using Adw;
using GtkSource;
using GLib;

namespace Sonar {

    /**
     * Renders inferred JSON Schema, schema drift indicators, and generated TypeScript/Python/Go/Rust/Vala types.
     */
    public class SchemaCodegenTab : Gtk.Box {
        private DropDown mode_dropdown;
        private Label status_label;
        private Button save_baseline_button;
        private Button copy_code_button;
        private ListBox drift_list;
        private GtkSource.View code_view;

        private RequestStorage? storage = null;
        private SchemaAnalyzer analyzer;
        private WebhookRequest? current_request = null;
        private SchemaAnalysisResult? current_analysis = null;

        public signal void toast_requested(string message);

        public SchemaCodegenTab() {
            Object(orientation: Orientation.VERTICAL, spacing: 8);
            this.set_vexpand(true);
            this.set_hexpand(true);
            this.analyzer = new SchemaAnalyzer(null);
            this._build_ui();
        }

        public void set_storage(RequestStorage storage) {
            this.storage = storage;
            this.analyzer = new SchemaAnalyzer(storage.get_data_dir_path());
        }

        private void _build_ui() {
            var toolbar = new Box(Orientation.HORIZONTAL, 8);

            var modes = new StringList({
                "JSON Schema",
                "TypeScript",
                "Python (Pydantic)",
                "Go",
                "Rust (Serde)",
                "Vala"
            });
            this.mode_dropdown = new DropDown(modes, null);
            this.mode_dropdown.notify["selected"].connect(this._refresh_output);
            toolbar.append(this.mode_dropdown);

            this.status_label = new Label("");
            this.status_label.set_xalign(0);
            this.status_label.set_hexpand(true);
            this.status_label.add_css_class("caption");
            toolbar.append(this.status_label);

            this.save_baseline_button = new Button.with_label(_("Save Baseline"));
            this.save_baseline_button.clicked.connect(this._on_save_baseline);
            toolbar.append(this.save_baseline_button);

            this.copy_code_button = new Button.from_icon_name("edit-copy-symbolic");
            this.copy_code_button.set_tooltip_text(_("Copy Generated Code"));
            this.copy_code_button.clicked.connect(this._on_copy_clicked);
            toolbar.append(this.copy_code_button);

            this.append(toolbar);

            this.drift_list = new ListBox();
            this.drift_list.set_selection_mode(SelectionMode.NONE);
            this.drift_list.add_css_class("boxed-list");
            this.drift_list.set_visible(false);
            this.append(this.drift_list);

            var scrolled = new ScrolledWindow();
            scrolled.set_vexpand(true);
            scrolled.set_hexpand(true);
            scrolled.add_css_class("card");

            this.code_view = new GtkSource.View();
            this.code_view.set_editable(false);
            this.code_view.set_monospace(true);
            this.code_view.set_wrap_mode(WrapMode.WORD_CHAR);
            this.code_view.set_show_line_numbers(true);
            this.code_view.set_top_margin(8);
            this.code_view.set_bottom_margin(8);
            this.code_view.set_left_margin(8);
            this.code_view.set_right_margin(8);
            SourceViewHelper.configure(this.code_view, "json");

            scrolled.set_child(this.code_view);
            this.append(scrolled);
        }

        public void show_request(WebhookRequest? request) {
            this.current_request = request;
            if (request == null) {
                this.current_analysis = null;
                this.drift_list.set_visible(false);
                this.status_label.set_text("");
                this.save_baseline_button.set_sensitive(false);
                this.code_view.get_buffer().set_text("", -1);
                return;
            }

            var all_reqs = this.storage != null ? this.storage.get_requests() : new Gee.ArrayList<WebhookRequest>();
            this.current_analysis = this.analyzer.analyze_request(request, all_reqs);
            this._populate_drift();
            this._refresh_output();
        }

        private void _populate_drift() {
            Widget? child = this.drift_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.drift_list.remove(child);
                child = next;
            }

            this.status_label.remove_css_class("warning");
            this.status_label.remove_css_class("success");

            if (this.current_analysis == null || this.current_analysis.schema_json == null) {
                this.drift_list.set_visible(false);
                this.status_label.set_text(_("Non-JSON payload"));
                this.save_baseline_button.set_sensitive(false);
                return;
            }

            this.save_baseline_button.set_sensitive(true);
            if (this.current_analysis.drifts.size == 0) {
                this.drift_list.set_visible(false);
                string suffix = this.current_analysis.has_baseline ? _("Matches baseline") : @"$(this.current_analysis.sample_count) sample(s)";
                this.status_label.set_text(suffix);
                this.status_label.add_css_class("success");
                return;
            }

            this.status_label.set_text(@"$(this.current_analysis.drifts.size) schema drift(s)");
            this.status_label.add_css_class("warning");
            this.drift_list.set_visible(true);

            foreach (var d in this.current_analysis.drifts) {
                var row = new Adw.ActionRow();
                row.set_title(d.description);
                row.set_subtitle(d.field_path);
                var badge = new Label(d.kind.up());
                badge.add_css_class("tag");
                badge.add_css_class(d.kind == "added" ? "accent" : "warning");
                badge.set_valign(Align.CENTER);
                row.add_suffix(badge);
                this.drift_list.append(row);
            }
        }

        private void _refresh_output() {
            if (this.current_request == null) return;
            uint sel = this.mode_dropdown.get_selected();

            if (sel == 0) {
                SourceViewHelper.set_language_id(this.code_view, "json");
                string? schema = this.current_analysis != null ? this.current_analysis.schema_json : null;
                this.code_view.get_buffer().set_text(
                    schema ?? _("// Request body is not valid JSON"), -1
                );
                return;
            }

            TargetLanguage lang = TargetLanguage.TYPESCRIPT;
            switch (sel) {
                case 1: lang = TargetLanguage.TYPESCRIPT; break;
                case 2: lang = TargetLanguage.PYTHON; break;
                case 3: lang = TargetLanguage.GO; break;
                case 4: lang = TargetLanguage.RUST; break;
                case 5: lang = TargetLanguage.VALA; break;
            }

            SourceViewHelper.set_language_id(this.code_view, lang.to_gtksource_id());
            try {
                string code = CodeGenerator.generate(this.current_request.body, lang, "WebhookPayload");
                this.code_view.get_buffer().set_text(code, -1);
            } catch (Error e) {
                this.code_view.get_buffer().set_text(@"// Unable to generate $(lang.to_label()): $(e.message)", -1);
            }
        }

        private void _on_save_baseline() {
            if (this.current_request == null) return;
            string? single_schema = SchemaAnalyzer.infer_schema_from_json(this.current_request.body);
            if (single_schema == null) {
                toast_requested(_("Payload is not valid JSON"));
                return;
            }
            this.analyzer.save_baseline(this.current_request.path, single_schema);
            toast_requested(@"Saved baseline schema for $(this.current_request.path)");
            this.show_request(this.current_request);
        }

        private void _on_copy_clicked() {
            var win = this.get_root() as Gtk.Window;
            if (win == null) return;
            TextIter start, end;
            var buf = this.code_view.get_buffer();
            buf.get_bounds(out start, out end);
            string text = buf.get_text(start, end, false);
            if (text.length > 0) {
                win.get_clipboard().set_text(text);
                toast_requested(_("Copied generated output"));
            }
        }
    }
}
