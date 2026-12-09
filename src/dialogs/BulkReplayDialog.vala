/*
 * Sequential bulk replay dialog for multiple selected or filtered webhook requests.
 */

using Gtk;
using Adw;
using Soup;
using GLib;

namespace Sonar {

    /**
     * Replays a sequence of captured requests with configurable delay and variable expansion.
     */
    public class BulkReplayDialog : Adw.Dialog {
        private Gee.ArrayList<WebhookRequest> requests;
        private Adw.EntryRow base_url_row;
        private Adw.SpinRow delay_row;
        private Adw.SwitchRow expand_vars_row;
        private Button start_button;
        private Button cancel_button;
        private ProgressBar progress_bar;
        private ListBox results_list;
        private Cancellable? cancellable = null;

        public BulkReplayDialog(Gee.ArrayList<WebhookRequest> requests, int default_port = 8000) {
            Object();
            this.requests = requests;
            this.set_title(@"Bulk Replay ($(requests.size) requests)");
            this.set_content_width(580);
            this.set_content_height(520);

            this._build_ui(default_port);
        }

        private void _build_ui(int default_port) {
            var toolbar = new Adw.ToolbarView();
            var header = new Adw.HeaderBar();
            toolbar.add_top_bar(header);

            var bottom_bar = new Adw.HeaderBar();
            bottom_bar.set_show_start_title_buttons(false);
            bottom_bar.set_show_end_title_buttons(false);

            this.cancel_button = new Button.from_icon_name("media-playback-stop-symbolic");
            this.cancel_button.set_tooltip_text(_("Stop Replay"));
            this.cancel_button.set_valign(Align.CENTER);
            this.cancel_button.add_css_class("flat");
            this.cancel_button.add_css_class("destructive-action");
            this.cancel_button.set_sensitive(false);
            this.cancel_button.clicked.connect(() => {
                if (this.cancellable != null) this.cancellable.cancel();
            });
            bottom_bar.pack_start(this.cancel_button);

            this.start_button = new Button.with_label(_("Replay All"));
            this.start_button.set_valign(Align.CENTER);
            this.start_button.add_css_class("suggested-action");
            this.start_button.set_sensitive(this.requests.size > 0);
            this.start_button.clicked.connect(() => this._run_bulk_async.begin());
            bottom_bar.set_title_widget(this.start_button);

            var box = new Box(Orientation.VERTICAL, 12);
            box.set_margin_top(16);
            box.set_margin_bottom(16);
            box.set_margin_start(16);
            box.set_margin_end(16);

            var group = new Adw.PreferencesGroup();
            group.set_title(_("Replay Configuration"));

            this.base_url_row = new Adw.EntryRow();
            this.base_url_row.set_title(_("Target Base URL"));
            this.base_url_row.set_text(@"http://127.0.0.1:$(default_port)");
            group.add(this.base_url_row);

            this.delay_row = new Adw.SpinRow.with_range(0, 5000, 50);
            this.delay_row.set_title(_("Delay Between Requests (ms)"));
            this.delay_row.set_value(150);
            group.add(this.delay_row);

            this.expand_vars_row = new Adw.SwitchRow();
            this.expand_vars_row.set_title(_("Expand Template Variables"));
            this.expand_vars_row.set_subtitle(_("Replace {{timestamp}}, {{uuid}}, and {{random}}"));
            this.expand_vars_row.set_active(true);
            group.add(this.expand_vars_row);
            box.append(group);

            this.progress_bar = new ProgressBar();
            this.progress_bar.set_show_text(true);
            this.progress_bar.set_text(@"0 / $(this.requests.size)");
            box.append(this.progress_bar);

            var scroll = new ScrolledWindow();
            scroll.set_vexpand(true);
            this.results_list = new ListBox();
            this.results_list.set_selection_mode(SelectionMode.NONE);
            this.results_list.add_css_class("boxed-list");
            scroll.set_child(this.results_list);
            box.append(scroll);

            toolbar.set_content(box);
            toolbar.add_bottom_bar(bottom_bar);
            this.set_child(toolbar);
        }

        private async void _run_bulk_async() {
            string base_url = this.base_url_row.get_text().strip();
            while (base_url.has_suffix("/")) {
                base_url = base_url.substring(0, base_url.length - 1);
            }
            if (base_url.length == 0) return;

            this._clear_results();
            this.cancellable = new Cancellable();
            this.start_button.set_sensitive(false);
            this.cancel_button.set_sensitive(true);

            bool expand = this.expand_vars_row.get_active();
            int delay_ms = (int) this.delay_row.get_value();
            var session = new Soup.Session();
            int total = this.requests.size;

            for (int i = 0; i < total; i++) {
                if (this.cancellable.is_cancelled()) break;

                var req = this.requests.get(i);
                string target_url = this._compose_url(base_url, req);
                var row = new Adw.ActionRow();
                row.set_title(@"$(req.method) $(req.path)");

                try {
                    var msg = new Soup.Message(req.method, target_url);
                    req.headers.foreach((k, v) => {
                        string lk = k.down();
                        if (lk != "host" && lk != "content-length") {
                            msg.request_headers.append(k, expand ? TemplateVariables.expand(v) : v);
                        }
                    });
                    string body = expand ? TemplateVariables.expand(req.body) : req.body;
                    if (body.length > 0 && req.method != "GET" && req.method != "HEAD") {
                        msg.set_request_body_from_bytes(
                            req.content_type ?? "application/json",
                            new Bytes(body.data)
                        );
                    }

                    int64 t0 = GLib.get_monotonic_time();
                    yield session.send_and_read_async(msg, Priority.DEFAULT, this.cancellable);
                    int64 ms = (GLib.get_monotonic_time() - t0) / 1000;

                    row.set_subtitle(@"HTTP $(msg.status_code) ($(ms) ms)");
                } catch (GLib.Error e) {
                    row.set_subtitle(@"Failed: $(e.message)");
                }

                this.results_list.append(row);
                this.progress_bar.set_fraction((double) (i + 1) / total);
                this.progress_bar.set_text(@"$(i + 1) / $total");

                if (delay_ms > 0 && i + 1 < total && !this.cancellable.is_cancelled()) {
                    yield this._sleep_async(delay_ms);
                }
            }

            this.start_button.set_sensitive(true);
            this.cancel_button.set_sensitive(false);
        }

        private string _compose_url(string base_url, WebhookRequest req) {
            string path = req.path.has_prefix("/") ? req.path : "/" + req.path;
            if (req.query_params.size() == 0) return base_url + path;

            var qb = new StringBuilder();
            req.query_params.foreach((k, v) => {
                qb.append(qb.len == 0 ? "?" : "&");
                qb.append(@"$(Uri.escape_string(k))=$(Uri.escape_string(v))");
            });
            return base_url + path + qb.str;
        }

        private async void _sleep_async(int ms) {
            Timeout.add((uint) ms, () => {
                this._sleep_async.callback();
                return Source.REMOVE;
            });
            yield;
        }

        private void _clear_results() {
            Widget? child = this.results_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.results_list.remove(child);
                child = next;
            }
        }
    }
}
