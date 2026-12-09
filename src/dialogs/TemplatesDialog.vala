/*
 * Dialog for browsing, creating, editing, deleting, and replaying RequestTemplates.
 */

using Gtk;
using Adw;
using GtkSource;
using Soup;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/templates_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/templates_dialog.ui")]
#endif
    public class TemplatesDialog : Adw.Dialog {
        [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
        [GtkChild] private unowned Adw.NavigationView nav_view;
        [GtkChild] private unowned Adw.NavigationPage editor_page;
        [GtkChild] private unowned Gtk.Stack list_stack;
        [GtkChild] private unowned ListBox templates_list;
        [GtkChild] private unowned Button new_template_button;
        [GtkChild] private unowned Button empty_create_button;
        [GtkChild] private unowned Button save_template_button;
        [GtkChild] private unowned Adw.EntryRow name_entry;
        [GtkChild] private unowned Adw.EntryRow desc_entry;
        [GtkChild] private unowned Adw.ComboRow method_row;
        [GtkChild] private unowned Adw.EntryRow path_entry;
        [GtkChild] private unowned Adw.EntryRow content_type_entry;
        [GtkChild] private unowned TextView headers_view;
        [GtkChild] private unowned GtkSource.View body_view;

        private RequestStorage storage;
        private int server_port;
        private RequestTemplate? editing_template = null;

        public signal void notify_message(string message);

        public TemplatesDialog(RequestStorage storage, int server_port = 8000) {
            Object();
            this.storage = storage;
            this.server_port = server_port;

            this._setup_editor();
            this._connect_signals();
            this._reload_list();
        }

        private void _setup_editor() {
            SourceViewHelper.configure(this.body_view, "json");
        }

        private void _connect_signals() {
            this.new_template_button.clicked.connect(() => this._open_editor(null));
            this.empty_create_button.clicked.connect(() => this._open_editor(null));
            this.save_template_button.clicked.connect(this._save_editor);
            this.storage.templates_changed.connect(this._reload_list);
        }

        private void _reload_list() {
            Widget? child = this.templates_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.templates_list.remove(child);
                child = next;
            }

            var templates = this.storage.get_templates();
            if (templates.size == 0) {
                this.list_stack.set_visible_child_name("empty");
                return;
            }

            this.list_stack.set_visible_child_name("populated");
            foreach (var tmpl in templates) {
                this.templates_list.append(this._build_template_row(tmpl));
            }
        }

        private Adw.ActionRow _build_template_row(RequestTemplate tmpl) {
            var row = new Adw.ActionRow();
            row.set_title(tmpl.name);
            string sub = @"$(tmpl.method) $(tmpl.path)";
            if (tmpl.description.length > 0) {
                sub += @" — $(tmpl.description)";
            }
            row.set_subtitle(sub);
            row.set_activatable(true);
            row.activated.connect(() => this._open_editor(tmpl));

            var method_badge = new Label(tmpl.method);
            method_badge.add_css_class("tag");
            method_badge.set_valign(Align.CENTER);
            row.add_prefix(method_badge);

            var fire_btn = new Button.from_icon_name("media-playback-start-symbolic");
            fire_btn.set_valign(Align.CENTER);
            fire_btn.set_tooltip_text(_("Send Template Request"));
            fire_btn.add_css_class("flat");
            fire_btn.clicked.connect(() => this._prompt_fire_template(tmpl));
            row.add_suffix(fire_btn);

            var edit_btn = new Button.from_icon_name("document-edit-symbolic");
            edit_btn.set_valign(Align.CENTER);
            edit_btn.set_tooltip_text(_("Edit Template"));
            edit_btn.add_css_class("flat");
            edit_btn.clicked.connect(() => this._open_editor(tmpl));
            row.add_suffix(edit_btn);

            var del_btn = new Button.from_icon_name("user-trash-symbolic");
            del_btn.set_valign(Align.CENTER);
            del_btn.set_tooltip_text(_("Delete Template"));
            del_btn.add_css_class("flat");
            del_btn.add_css_class("destructive-action");
            del_btn.clicked.connect(() => this._confirm_delete(tmpl));
            row.add_suffix(del_btn);

            return row;
        }

        private void _open_editor(RequestTemplate? tmpl) {
            this.editing_template = tmpl;
            if (tmpl == null) {
                this.editor_page.set_title(_("New Template"));
                this.name_entry.set_text("");
                this.desc_entry.set_text("");
                this.method_row.set_selected(0);
                this.path_entry.set_text("/webhook");
                this.content_type_entry.set_text("application/json");
                this.headers_view.get_buffer().set_text("", -1);
                this.body_view.get_buffer().set_text("{}", -1);
            } else {
                this.editor_page.set_title(tmpl.name);
                this.name_entry.set_text(tmpl.name);
                this.desc_entry.set_text(tmpl.description);
                this._select_method(tmpl.method);
                this.path_entry.set_text(tmpl.path);
                this.content_type_entry.set_text(tmpl.content_type ?? "application/json");

                var hb = new StringBuilder();
                tmpl.headers.foreach((k, v) => {
                    if (hb.len > 0) hb.append("\n");
                    hb.append(@"$(k): $(v)");
                });
                this.headers_view.get_buffer().set_text(hb.str, -1);
                this.body_view.get_buffer().set_text(tmpl.body, -1);
            }
            this.nav_view.push_by_tag("editor");
        }

        private void _select_method(string method) {
            var model = this.method_row.get_model() as StringList;
            if (model == null) return;
            for (uint i = 0; i < model.get_n_items(); i++) {
                if (model.get_string(i) == method.up()) {
                    this.method_row.set_selected(i);
                    return;
                }
            }
            this.method_row.set_selected(0);
        }

        private void _save_editor() {
            string name = this.name_entry.get_text().strip();
            if (name.length == 0) {
                this._show_toast(_("Template name is required"));
                return;
            }

            bool is_new = (this.editing_template == null);
            var tmpl = is_new ? new RequestTemplate() : this.editing_template;
            tmpl.name = name;
            tmpl.description = this.desc_entry.get_text().strip();

            var methods = (StringList) this.method_row.get_model();
            tmpl.method = methods.get_string(this.method_row.get_selected());

            string path = this.path_entry.get_text().strip();
            tmpl.path = path.length > 0 ? path : "/";

            string ct = this.content_type_entry.get_text().strip();
            tmpl.content_type = ct.length > 0 ? ct : null;

            tmpl.headers = new HashTable<string, string>(str_hash, str_equal);
            TextIter start, end;
            this.headers_view.get_buffer().get_bounds(out start, out end);
            foreach (var line in this.headers_view.get_buffer().get_text(start, end, false).split("\n")) {
                int colon = line.index_of_char(':');
                if (colon > 0) {
                    string k = line.substring(0, colon).strip();
                    string v = line.substring(colon + 1).strip();
                    if (k.length > 0) {
                        tmpl.headers.set(k, v);
                    }
                }
            }

            this.body_view.get_buffer().get_bounds(out start, out end);
            tmpl.body = this.body_view.get_buffer().get_text(start, end, false);

            if (is_new) {
                this.storage.add_template(tmpl);
                this._show_toast(@"Template '$(tmpl.name)' created");
            } else {
                this.storage.update_template(tmpl);
                this._show_toast(@"Template '$(tmpl.name)' updated");
            }
            this.nav_view.pop();
        }

        private void _confirm_delete(RequestTemplate tmpl) {
            var alert = new Adw.AlertDialog(
                _("Delete Template"),
                @"Delete template '$(tmpl.name)'?"
            );
            alert.add_response("cancel", _("Cancel"));
            alert.add_response("delete", _("Delete"));
            alert.set_response_appearance("delete", Adw.ResponseAppearance.DESTRUCTIVE);
            alert.set_default_response("cancel");
            alert.response.connect((resp) => {
                if (resp == "delete") {
                    this.storage.delete_template(tmpl.id);
                    this._show_toast(_("Template deleted"));
                }
            });
            alert.present(this);
        }

        private void _prompt_fire_template(RequestTemplate tmpl) {
            var alert = new Adw.AlertDialog(
                _("Send Template"),
                @"Send $(tmpl.name) ($(tmpl.method)) to URL:"
            );
            alert.add_response("cancel", _("Cancel"));
            alert.add_response("send", _("Send"));
            alert.set_response_appearance("send", Adw.ResponseAppearance.SUGGESTED);
            alert.set_default_response("send");

            var url_entry = new Entry();
            string path_part = tmpl.path.has_prefix("/") ? tmpl.path : "/" + tmpl.path;
            url_entry.set_text(@"http://127.0.0.1:$(this.server_port)$(path_part)");
            url_entry.set_activates_default(true);
            alert.set_extra_child(url_entry);

            alert.response.connect((resp) => {
                if (resp == "send") {
                    string url = url_entry.get_text().strip();
                    if (url.length > 0) {
                        this._fire_template_async.begin(tmpl, url);
                    }
                }
            });
            alert.present(this);
        }

        private async void _fire_template_async(RequestTemplate tmpl, string url) {
            try {
                var session = new Soup.Session();
                var msg = new Soup.Message(tmpl.method, url);
                tmpl.headers.foreach((k, v) => {
                    if (k.down() != "host" && k.down() != "content-length") {
                        msg.request_headers.append(k, v);
                    }
                });
                if (tmpl.body.length > 0) {
                    msg.set_request_body_from_bytes(
                        tmpl.content_type ?? "application/json",
                        new Bytes(tmpl.body.data)
                    );
                }
                yield session.send_async(msg, Priority.DEFAULT, null);
                string status_msg = @"Template sent — HTTP $(msg.status_code)";
                this._show_toast(status_msg);
                notify_message(status_msg);
            } catch (GLib.Error e) {
                this._show_toast(_("Send failed: ") + e.message);
            }
        }

        private void _show_toast(string message) {
            var toast = new Adw.Toast(message);
            toast.set_timeout(2);
            this.toast_overlay.add_toast(toast);
        }

        public delegate void TemplateSavedCallback(string message);

        public static void prompt_save_from_request(
            Gtk.Window parent,
            RequestStorage storage,
            WebhookRequest request,
            owned TemplateSavedCallback on_notify
        ) {
            var alert = new Adw.AlertDialog(
                _("Save as Template"),
                _("Create a reusable template from this request")
            );
            alert.add_response("cancel", _("Cancel"));
            alert.add_response("save", _("Save"));
            alert.set_response_appearance("save", Adw.ResponseAppearance.SUGGESTED);
            alert.set_default_response("save");

            var name_entry = new Entry();
            name_entry.set_placeholder_text(_("Template name"));
            name_entry.set_activates_default(true);
            var desc_entry = new Entry();
            desc_entry.set_placeholder_text(_("Description (optional)"));
            var box = new Box(Orientation.VERTICAL, 10);
            box.append(name_entry);
            box.append(desc_entry);
            alert.set_extra_child(box);

            alert.response.connect((resp) => {
                if (resp == "save") {
                    string name = name_entry.get_text().strip();
                    if (name.length == 0) {
                        on_notify(_("Template name cannot be empty"));
                        return;
                    }
                    var tmpl = new RequestTemplate.from_request(request, name, desc_entry.get_text().strip());
                    storage.add_template(tmpl);
                    on_notify(@"Template '$name' saved successfully");
                }
            });
            alert.present(parent);
        }
    }
}
