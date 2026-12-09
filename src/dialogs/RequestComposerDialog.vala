/*
 * Editable request composer and full downstream response inspector dialog.
 */

using Gtk;
using Adw;
using GtkSource;
using Soup;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/request_composer_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/request_composer_dialog.ui")]
#endif
    public class RequestComposerDialog : Adw.Dialog {
        [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
        [GtkChild] private unowned Button save_template_button;
        [GtkChild] private unowned Button send_button;
        [GtkChild] private unowned DropDown method_dropdown;
        [GtkChild] private unowned Entry url_entry;
        [GtkChild] private unowned Paned composer_paned;
        [GtkChild] private unowned Adw.ViewStack req_stack;
        [GtkChild] private unowned GtkSource.View req_body_view;
        [GtkChild] private unowned TextView req_headers_view;
        [GtkChild] private unowned TextView req_query_view;
        [GtkChild] private unowned Box response_box;
        [GtkChild] private unowned Button copy_response_button;
        [GtkChild] private unowned Label resp_status_badge;
        [GtkChild] private unowned Label resp_meta_label;
        [GtkChild] private unowned GtkSource.View resp_body_view;
        [GtkChild] private unowned TextView resp_headers_view;

        private RequestStorage storage;
        private int default_port;
        private bool response_revealed = false;
        private bool last_focus_url = false;

        public signal void notify_message(string message);

        public RequestComposerDialog(WebhookRequest request, RequestStorage storage, int default_port = 8000) {
            Object();
            this.storage = storage;
            this.default_port = default_port;

            SourceViewHelper.configure(this.req_body_view, "json");
            SourceViewHelper.configure(this.resp_body_view, "json");

            this._load_request(request);
            this._setup_variable_menu();
            this.send_button.clicked.connect(() => this._send_async.begin());
            this.url_entry.activate.connect(() => this._send_async.begin());
            this.save_template_button.clicked.connect(this._save_as_template);
            this.copy_response_button.clicked.connect(this._copy_response_body);

            this.url_entry.notify["has-focus"].connect(() => {
                if (this.url_entry.has_focus) this.last_focus_url = true;
            });
            this.req_body_view.notify["has-focus"].connect(() => {
                if (this.req_body_view.has_focus) this.last_focus_url = false;
            });
            this.req_headers_view.notify["has-focus"].connect(() => {
                if (this.req_headers_view.has_focus) this.last_focus_url = false;
            });
            this.req_query_view.notify["has-focus"].connect(() => {
                if (this.req_query_view.has_focus) this.last_focus_url = false;
            });
        }

        private void _setup_variable_menu() {
            var group = new SimpleActionGroup();
            var insert_action = new SimpleAction("insert-var", VariantType.STRING);
            insert_action.activate.connect((param) => {
                if (param != null) {
                    this._insert_variable(param.get_string());
                }
            });
            group.add_action(insert_action);
            this.insert_action_group("composer", group);
        }

        private void _insert_variable(string token) {
            if (this.last_focus_url) {
                int pos = this.url_entry.get_position();
                ((Editable) this.url_entry).insert_text(token, -1, ref pos);
                this.url_entry.set_position(pos);
                this.url_entry.grab_focus();
                return;
            }
            TextView target_view = this.req_body_view;
            string? page = this.req_stack.get_visible_child_name();
            if (page == "headers") {
                target_view = this.req_headers_view;
            } else if (page == "query") {
                target_view = this.req_query_view;
            }
            target_view.get_buffer().insert_at_cursor(token, -1);
            target_view.grab_focus();
        }

        private void _copy_response_body() {
            string text = this._get_buffer_text(this.resp_body_view);
            this.get_clipboard().set_text(text);
            this._show_toast(_("Response body copied"));
        }

        private void _load_request(WebhookRequest request) {
            var methods = (StringList) this.method_dropdown.model;
            for (uint i = 0; i < methods.get_n_items(); i++) {
                if (methods.get_string(i) == request.method.up()) {
                    this.method_dropdown.set_selected(i);
                    break;
                }
            }

            string path = request.path.has_prefix("/") ? request.path : "/" + request.path;
            this.url_entry.set_text(@"http://127.0.0.1:$(this.default_port)$(path)");

            this.req_headers_view.get_buffer().set_text(request.get_formatted_headers(), -1);

            var qb = new StringBuilder();
            request.query_params.foreach((k, v) => {
                if (qb.len > 0) qb.append("\n");
                qb.append(@"$(k)=$(v)");
            });
            this.req_query_view.get_buffer().set_text(qb.str, -1);

            this.req_body_view.get_buffer().set_text(request.get_formatted_body(), -1);
            SourceViewHelper.set_language_for_content_type(this.req_body_view, request.content_type, request.body);
        }

        private string _get_buffer_text(TextView tv) {
            TextIter start, end;
            tv.get_buffer().get_bounds(out start, out end);
            return tv.get_buffer().get_text(start, end, false);
        }

        private string _selected_method() {
            var methods = (StringList) this.method_dropdown.model;
            return methods.get_string(this.method_dropdown.get_selected());
        }

        private HashTable<string, string> _parse_headers(bool expand_vars) {
            var table = new HashTable<string, string>(str_hash, str_equal);
            foreach (var line in this._get_buffer_text(this.req_headers_view).split("\n")) {
                int colon = line.index_of_char(':');
                if (colon > 0) {
                    string k = line.substring(0, colon).strip();
                    string v = line.substring(colon + 1).strip();
                    if (expand_vars) v = TemplateVariables.expand(v);
                    if (k.length > 0) table.set(k, v);
                }
            }
            return table;
        }

        private string _build_target_url(string raw_url) {
            string expanded_url = TemplateVariables.expand(raw_url);
            string query_text = this._get_buffer_text(this.req_query_view).strip();
            if (query_text.length == 0) {
                return expanded_url;
            }
            var qp = new StringBuilder();
            foreach (var line in query_text.split("\n")) {
                string clean = line.strip();
                if (clean.length == 0) continue;
                int eq = clean.index_of_char('=');
                if (qp.len > 0) qp.append("&");
                if (eq > 0) {
                    string k = TemplateVariables.expand(clean.substring(0, eq).strip());
                    string v = TemplateVariables.expand(clean.substring(eq + 1).strip());
                    qp.append(@"$(Uri.escape_string(k))=$(Uri.escape_string(v))");
                } else {
                    qp.append(Uri.escape_string(TemplateVariables.expand(clean)));
                }
            }
            if (qp.len == 0) return expanded_url;
            return expanded_url + (expanded_url.contains("?") ? "&" : "?") + qp.str;
        }

        private async void _send_async() {
            string raw_url = this.url_entry.get_text().strip();
            if (raw_url.length == 0) {
                this._show_toast(_("Target URL is required"));
                return;
            }

            this.send_button.set_sensitive(false);
            string method = this._selected_method();
            string target_url = this._build_target_url(raw_url);
            string body = TemplateVariables.expand(this._get_buffer_text(this.req_body_view));
            var headers = this._parse_headers(true);

            string? content_type = null;
            headers.foreach((k, v) => {
                if (k.down() == "content-type") content_type = v;
            });

            try {
                var session = new Soup.Session();
                var msg = new Soup.Message(method, target_url);
                headers.foreach((k, v) => {
                    string lk = k.down();
                    if (lk != "host" && lk != "content-length") {
                        msg.request_headers.append(k, v);
                    }
                });
                if (body.length > 0 && method != "GET" && method != "HEAD") {
                    msg.set_request_body_from_bytes(
                        content_type ?? "application/json",
                        new Bytes(body.data)
                    );
                }

                int64 start_us = GLib.get_monotonic_time();
                Bytes resp_bytes = yield session.send_and_read_async(msg, Priority.DEFAULT, null);
                int64 elapsed_ms = (GLib.get_monotonic_time() - start_us) / 1000;

                this._display_response(msg, resp_bytes, elapsed_ms);
            } catch (GLib.Error e) {
                this._show_toast(_("Request failed: ") + e.message);
            } finally {
                this.send_button.set_sensitive(true);
            }
        }

        private void _display_response(Soup.Message msg, Bytes resp_bytes, int64 elapsed_ms) {
            uint status = msg.status_code;
            string reason = msg.reason_phrase ?? "";
            this.resp_status_badge.set_label(@"HTTP $status $reason".strip());
            foreach (var cls in new string[] { "success", "warning", "error" }) {
                this.resp_status_badge.remove_css_class(cls);
            }
            if (status >= 200 && status < 300) {
                this.resp_status_badge.add_css_class("success");
            } else if (status >= 500 || status == 0) {
                this.resp_status_badge.add_css_class("error");
            } else {
                this.resp_status_badge.add_css_class("warning");
            }

            uint8[] raw = resp_bytes.get_data();
            this.resp_meta_label.set_label(@"$(elapsed_ms) ms · $(raw.length) B");

            var hb = new StringBuilder();
            msg.get_response_headers().foreach((k, v) => {
                if (hb.len > 0) hb.append("\n");
                hb.append(@"$(k): $(v)");
            });
            this.resp_headers_view.get_buffer().set_text(hb.str, -1);

            var body_sb = new StringBuilder();
            for (int i = 0; i < raw.length; i++) {
                body_sb.append_c((char) raw[i]);
            }
            string resp_text = body_sb.str.validate() ? body_sb.str : _("<binary response>");
            string? resp_ct = msg.get_response_headers().get_content_type(null);
            string display_body = this._pretty_json(resp_text);
            this.resp_body_view.get_buffer().set_text(display_body.length > 0 ? display_body : _("<empty>"), -1);
            SourceViewHelper.set_language_for_content_type(this.resp_body_view, resp_ct, display_body);

            if (!this.response_revealed) {
                this.response_revealed = true;
                this.composer_paned.set_position(240);
            }
            this.response_box.set_visible(true);
        }

        private string _pretty_json(string text) {
            if (!text.strip().has_prefix("{") && !text.strip().has_prefix("[")) {
                return text;
            }
            try {
                var parser = new Json.Parser();
                parser.load_from_data(text);
                var root = parser.get_root();
                if (root == null) return text;
                var gen = new Json.Generator();
                gen.set_root(root);
                gen.pretty = true;
                gen.indent = 2;
                return gen.to_data(null);
            } catch (Error e) {
                return text;
            }
        }

        private void _save_as_template() {
            var alert = new Adw.AlertDialog(_("Save as Template"), _("Enter a name for this edited template"));
            alert.add_response("cancel", _("Cancel"));
            alert.add_response("save", _("Save"));
            alert.set_response_appearance("save", Adw.ResponseAppearance.SUGGESTED);
            alert.set_default_response("save");

            var entry = new Entry();
            entry.set_placeholder_text(_("Template name"));
            entry.set_activates_default(true);
            alert.set_extra_child(entry);

            alert.response.connect((resp) => {
                if (resp == "save") {
                    string name = entry.get_text().strip();
                    if (name.length == 0) {
                        this._show_toast(_("Template name cannot be empty"));
                        return;
                    }
                    var tmpl = new RequestTemplate();
                    tmpl.name = name;
                    tmpl.method = this._selected_method();
                    string raw_url = this.url_entry.get_text().strip();
                    try {
                        var uri = Uri.parse(raw_url, UriFlags.NONE);
                        tmpl.path = uri.get_path().length > 0 ? uri.get_path() : "/";
                    } catch (UriError e) {
                        tmpl.path = "/webhook";
                    }
                    tmpl.headers = this._parse_headers(false);
                    tmpl.body = this._get_buffer_text(this.req_body_view);
                    tmpl.headers.foreach((k, v) => {
                        if (k.down() == "content-type") tmpl.content_type = v;
                    });
                    this.storage.add_template(tmpl);
                    this._show_toast(@"Template '$(name)' saved");
                    notify_message(@"Template '$(name)' saved");
                }
            });
            alert.present(this);
        }

        private void _show_toast(string message) {
            var toast = new Adw.Toast(message);
            toast.set_timeout(2);
            this.toast_overlay.add_toast(toast);
        }
    }
}
