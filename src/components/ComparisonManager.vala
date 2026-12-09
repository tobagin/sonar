/*
 * Request comparison manager component.
 */

using Gtk;
using Adw;
using GLib;
using Pango;
using Gee;

namespace Sonar {

    /**
     * Manages request comparison selection and side-by-side diff dialog.
     */
    public class ComparisonManager : GLib.Object {
        private unowned MainWindow parent_window;
        private WebhookRequest? comparison_request = null;
        private HashMap<string, RequestRow> request_rows;

        public signal void show_toast(string message, int timeout = 3);
        public signal void comparison_state_changed();

        public ComparisonManager(MainWindow parent_window, HashMap<string, RequestRow> request_rows) {
            this.parent_window = parent_window;
            this.request_rows = request_rows;
        }

        public void select_for_comparison(WebhookRequest request) {
            this.comparison_request = request;
            this._update_compare_buttons_state();
            show_toast(@"Selected $(request.method) $(request.path) — click Compare on another request");
            comparison_state_changed();
        }

        public void compare_with_selected(WebhookRequest request) {
            if (this.comparison_request == null) {
                show_toast("Please select a request for comparison first");
                return;
            }
            if (this.comparison_request.id == request.id) {
                this.comparison_request = null;
                this._update_compare_buttons_state();
                show_toast("Comparison selection cleared");
                comparison_state_changed();
                return;
            }

            this._show_comparison_dialog(this.comparison_request, request);
        }

        public WebhookRequest? get_comparison_request() {
            return this.comparison_request;
        }

        public void clear_selection() {
            this.comparison_request = null;
            this._update_compare_buttons_state();
            comparison_state_changed();
        }

        private void _update_compare_buttons_state() {
            // Listeners subscribed to comparison_state_changed update inspector buttons
        }

        private void _show_comparison_dialog(WebhookRequest request1, WebhookRequest request2) {
            var dialog = new Adw.Dialog();
            dialog.set_title(_("Compare Requests"));
            dialog.set_content_width(1000);
            dialog.set_content_height(700);

            var toolbar = new Adw.ToolbarView();
            var header = new Adw.HeaderBar();
            toolbar.add_top_bar(header);

            var scrolled = new ScrolledWindow();
            scrolled.set_vexpand(true);

            var main_box = new Box(Orientation.VERTICAL, 16);
            main_box.set_margin_top(16);
            main_box.set_margin_bottom(16);
            main_box.set_margin_start(16);
            main_box.set_margin_end(16);

            var header_box = new Box(Orientation.HORIZONTAL, 12);
            header_box.set_homogeneous(true);
            header_box.append(this._create_request_header_box(request1, _("Request 1")));
            header_box.append(this._create_request_header_box(request2, _("Request 2")));
            main_box.append(header_box);

            // Difference summary banner
            string summary_text = this._build_diff_summary(request1, request2);
            var summary_label = new Label(summary_text);
            summary_label.set_xalign(0);
            summary_label.set_wrap(true);
            summary_label.add_css_class("card");
            summary_label.set_margin_bottom(4);
            main_box.append(summary_label);

            main_box.append(this._create_comparison_section(_("Method"),
                request1.method, request2.method, request1.method != request2.method));

            main_box.append(this._create_comparison_section(_("Path"),
                request1.path, request2.path, request1.path != request2.path));

            main_box.append(this._create_comparison_section(_("Content-Type"),
                request1.content_type ?? "N/A",
                request2.content_type ?? "N/A",
                request1.content_type != request2.content_type));

            main_box.append(this._create_comparison_text_section(_("Headers"),
                request1.get_formatted_headers(),
                request2.get_formatted_headers()));

            main_box.append(this._create_comparison_text_section(_("Body"),
                request1.get_formatted_body(),
                request2.get_formatted_body()));

            scrolled.set_child(main_box);
            toolbar.set_content(scrolled);
            dialog.set_child(toolbar);

            dialog.present(this.parent_window);

            this.comparison_request = null;
            this._update_compare_buttons_state();
            comparison_state_changed();
        }

        private string _build_diff_summary(WebhookRequest r1, WebhookRequest r2) {
            var diffs = new ArrayList<string>();
            if (r1.method != r2.method) diffs.add("Method");
            if (r1.path != r2.path) diffs.add("Path");
            if ((r1.content_type ?? "") != (r2.content_type ?? "")) diffs.add("Content-Type");
            if (r1.get_formatted_headers() != r2.get_formatted_headers()) diffs.add("Headers");
            if (r1.get_formatted_body() != r2.get_formatted_body()) diffs.add("Body");

            if (diffs.size == 0) {
                return _("Requests are identical across method, path, headers, and body.");
            }
            return _("Differences detected in: ") + string.joinv(", ", diffs.to_array());
        }

        private Box _create_request_header_box(WebhookRequest request, string title) {
            var box = new Box(Orientation.VERTICAL, 4);

            var title_label = new Label(title);
            title_label.add_css_class("title-3");
            title_label.set_xalign(0);

            var time_label = new Label(request.timestamp.format("%Y-%m-%d %H:%M:%S"));
            time_label.add_css_class("dim-label");
            time_label.set_xalign(0);

            box.append(title_label);
            box.append(time_label);
            return box;
        }

        private Box _create_comparison_section(string label, string value1, string value2, bool different) {
            var box = new Box(Orientation.VERTICAL, 6);

            var label_widget = new Label(label + (different ? " (changed)" : ""));
            label_widget.add_css_class("heading");
            label_widget.set_xalign(0);
            box.append(label_widget);

            var values_box = new Box(Orientation.HORIZONTAL, 12);
            values_box.set_homogeneous(true);

            var value1_label = new Label(value1);
            value1_label.set_xalign(0);
            value1_label.set_wrap(true);
            value1_label.set_selectable(true);
            value1_label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
            if (different) value1_label.add_css_class("warning");

            var value2_label = new Label(value2);
            value2_label.set_xalign(0);
            value2_label.set_wrap(true);
            value2_label.set_selectable(true);
            value2_label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
            if (different) value2_label.add_css_class("warning");

            values_box.append(value1_label);
            values_box.append(value2_label);
            box.append(values_box);

            return box;
        }

        private Box _create_comparison_text_section(string label, string text1, string text2) {
            bool differs = (text1 != text2);
            var box = new Box(Orientation.VERTICAL, 6);

            var label_widget = new Label(label + (differs ? " (differs)" : " (identical)"));
            label_widget.add_css_class("heading");
            if (differs) label_widget.add_css_class("warning");
            label_widget.set_xalign(0);
            box.append(label_widget);

            var text_box = new Box(Orientation.HORIZONTAL, 12);
            text_box.set_homogeneous(true);

            text_box.append(this._create_readonly_textview(text1));
            text_box.append(this._create_readonly_textview(text2));
            box.append(text_box);

            return box;
        }

        private ScrolledWindow _create_readonly_textview(string text) {
            var scrolled = new ScrolledWindow();
            scrolled.set_vexpand(true);
            scrolled.set_min_content_height(150);
            scrolled.add_css_class("card");

            var text_view = new TextView();
            text_view.set_editable(false);
            text_view.set_monospace(true);
            text_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR);
            text_view.set_top_margin(8);
            text_view.set_bottom_margin(8);
            text_view.set_left_margin(8);
            text_view.set_right_margin(8);
            text_view.get_buffer().set_text(text.length > 0 ? text : "<empty>", -1);

            scrolled.set_child(text_view);
            return scrolled;
        }
    }
}
