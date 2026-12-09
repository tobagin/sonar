/*
 * Compact sidebar row widget representing a captured webhook request.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/request_row.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/request_row.ui")]
#endif
    public class RequestRow : Adw.ActionRow {
        [GtkChild] private unowned CheckButton select_check;
        [GtkChild] private unowned Label method_label;
        [GtkChild] private unowned Label signature_badge;
        [GtkChild] private unowned Button star_button;

        private WebhookRequest request;
        private unowned MainWindow main_window;
        private bool is_history_mode;
        private Button? delete_button = null;

        public string method_path { get; private set; }
        public string subtitle_text { get; private set; }
        public string method { get; private set; }

        public signal void row_selected(WebhookRequest request);

        public RequestRow(WebhookRequest request, MainWindow main_window, bool is_history_mode = false) {
            Object();
            this.request = request;
            this.main_window = main_window;
            this.is_history_mode = is_history_mode;

            this.method = request.method;
            this.method_path = request.path;
            this.subtitle_text = this._format_subtitle();

            this._setup_ui();
        }

        public WebhookRequest get_request() {
            return this.request;
        }

        private string _format_subtitle() {
            var parts = new Gee.ArrayList<string>();
            parts.add(this.request.timestamp.format("%H:%M:%S"));
            if (this.request.protocol != "HTTP") {
                parts.add(this.request.protocol);
            }
            if (this.request.provider != null && this.request.provider.length > 0) {
                parts.add(this.request.provider);
            }
            if (this.request.event_type != null && this.request.event_type.length > 0) {
                parts.add(this.request.event_type);
            }
            foreach (var t in this.request.tags) {
                parts.add(@"#$t");
            }
            return string.joinv(" · ", parts.to_array());
        }

        private void _setup_ui() {
            switch (this.request.method.up()) {
                case "GET":
                    this.method_label.add_css_class("success");
                    break;
                case "POST":
                case "PATCH":
                case "WS":
                    this.method_label.add_css_class("accent");
                    break;
                case "PUT":
                    this.method_label.add_css_class("warning");
                    break;
                case "DELETE":
                    this.method_label.add_css_class("error");
                    break;
                default:
                    if (this.request.protocol == "SSE") this.method_label.add_css_class("warning");
                    else this.method_label.add_css_class("neutral");
                    break;
            }

            this.activated.connect(() => {
                row_selected(this.request);
            });

            this.star_button.clicked.connect(this._on_star_clicked);
            this.update_starred_state();
            this.update_signature_badge();

            if (this.is_history_mode) {
                this.delete_button = new Button.from_icon_name("user-trash-symbolic");
                this.delete_button.set_tooltip_text(_("Delete from History"));
                this.delete_button.set_valign(Align.CENTER);
                this.delete_button.add_css_class("flat");
                this.delete_button.add_css_class("destructive-action");
                this.delete_button.clicked.connect(() => {
                    this.main_window.delete_from_history(this.request.id);
                });
                this.add_suffix(this.delete_button);
            }
        }

        private void _on_star_clicked() {
            this.request.is_starred = !this.request.is_starred;
            this.update_starred_state();
            this.main_window.on_request_starred_changed(this.request);
        }

        public void update_starred_state() {
            if (this.request.is_starred) {
                this.star_button.set_icon_name("starred-symbolic");
                this.star_button.set_tooltip_text(_("Unstar Request"));
                this.star_button.add_css_class("accent");
            } else {
                this.star_button.set_icon_name("non-starred-symbolic");
                this.star_button.set_tooltip_text(_("Star Request"));
                this.star_button.remove_css_class("accent");
            }
        }

        public void update_signature_badge() {
            this.signature_badge.remove_css_class("success");
            this.signature_badge.remove_css_class("error");
            if (this.request.signature_status == "valid") {
                this.signature_badge.set_label(_("Verified"));
                this.signature_badge.add_css_class("success");
                this.signature_badge.set_visible(true);
            } else if (this.request.signature_status == "invalid") {
                this.signature_badge.set_label(_("Invalid Sig"));
                this.signature_badge.add_css_class("error");
                this.signature_badge.set_visible(true);
            } else {
                this.signature_badge.set_visible(false);
            }
        }

        public void set_bulk_mode(bool active) {
            this.select_check.set_visible(active);
            if (!active) {
                this.select_check.set_active(false);
            }
        }

        public bool get_selected_for_bulk() {
            return this.select_check.get_active();
        }

        public void set_selected_for_bulk(bool selected) {
            this.select_check.set_active(selected);
        }

        public void refresh_subtitle() {
            this.subtitle_text = this._format_subtitle();
        }
    }
}
