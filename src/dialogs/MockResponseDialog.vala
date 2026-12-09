/*
 * Dialog for configuring ordered mock rules, chaos sequences, and global fallback mock.
 */

using Gtk;
using Adw;
using GtkSource;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/mock_response_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/mock_response_dialog.ui")]
#endif
    public class MockResponseDialog : Adw.Dialog {
        private MockManager manager;
        private MockRule? editing_rule = null;

        [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
        [GtkChild] private unowned Adw.NavigationView nav_view;
        [GtkChild] private unowned Adw.NavigationPage rule_editor_page;
        [GtkChild] private unowned Button add_rule_button;
        [GtkChild] private unowned Button reset_chaos_button;
        [GtkChild] private unowned Button save_button;
        [GtkChild] private unowned ListBox rules_list;
        [GtkChild] private unowned Adw.SwitchRow enable_mock_switch;
        [GtkChild] private unowned Adw.SpinRow status_code_spin;
        [GtkChild] private unowned Adw.ComboRow content_type_dropdown;
        [GtkChild] private unowned Adw.SpinRow global_delay_spin;
        [GtkChild] private unowned Adw.SwitchRow global_forward_switch;
        [GtkChild] private unowned TextView global_headers_view;
        [GtkChild] private unowned GtkSource.View body_view;

        [GtkChild] private unowned Button save_rule_button;
        [GtkChild] private unowned Adw.EntryRow rule_name_entry;
        [GtkChild] private unowned Adw.SwitchRow rule_enabled_switch;
        [GtkChild] private unowned Adw.ComboRow rule_method_row;
        [GtkChild] private unowned Adw.EntryRow rule_path_entry;
        [GtkChild] private unowned Adw.SwitchRow rule_regex_switch;
        [GtkChild] private unowned Adw.EntryRow rule_header_name_entry;
        [GtkChild] private unowned Adw.EntryRow rule_header_val_entry;
        [GtkChild] private unowned Adw.EntryRow rule_json_path_entry;
        [GtkChild] private unowned Adw.EntryRow rule_json_val_entry;
        [GtkChild] private unowned Adw.SpinRow rule_status_spin;
        [GtkChild] private unowned Adw.ComboRow rule_ct_row;
        [GtkChild] private unowned Adw.SpinRow rule_delay_spin;
        [GtkChild] private unowned Adw.SpinRow rule_jitter_spin;
        [GtkChild] private unowned Adw.SwitchRow rule_forward_switch;
        [GtkChild] private unowned TextView rule_headers_view;
        [GtkChild] private unowned GtkSource.View rule_body_view;
        [GtkChild] private unowned Adw.SpinRow rule_chaos_count_spin;
        [GtkChild] private unowned Adw.SpinRow rule_chaos_status_spin;
        [GtkChild] private unowned Adw.EntryRow rule_chaos_body_entry;

        public MockResponseDialog(MockManager manager) {
            Object();
            this.manager = manager;

            SourceViewHelper.configure(this.body_view, "json");
            SourceViewHelper.configure(this.rule_body_view, "json");

            this._load_global_state();
            this._reload_rules();
            this._connect_signals();
        }

        private void _connect_signals() {
            this.add_rule_button.clicked.connect(() => this._open_rule_editor(null));
            this.reset_chaos_button.clicked.connect(() => {
                this.manager.reset_chaos_counters();
                this._show_toast(_("Chaos retry counters reset"));
            });
            this.save_button.clicked.connect(() => {
                this._save_global_settings();
                this.close();
            });
            this.save_rule_button.clicked.connect(this._save_rule_editor);
        }

        private void _load_global_state() {
            this.enable_mock_switch.set_active(this.manager.enabled);
            this.status_code_spin.set_value(this.manager.status_code);
            this._select_combo_string(this.content_type_dropdown, this.manager.content_type);
            this.global_delay_spin.set_value(this.manager.global_delay_ms);
            this.global_forward_switch.set_active(this.manager.global_allow_forwarding);
            this.global_headers_view.get_buffer().set_text(this._headers_to_text(this.manager.global_headers), -1);
            this.body_view.get_buffer().set_text(this.manager.body, -1);
        }

        private void _save_global_settings() {
            this.manager.enabled = this.enable_mock_switch.get_active();
            this.manager.status_code = (int) this.status_code_spin.get_value();
            this.manager.content_type = this._combo_string(this.content_type_dropdown);
            this.manager.global_delay_ms = (int) this.global_delay_spin.get_value();
            this.manager.global_allow_forwarding = this.global_forward_switch.get_active();
            this.manager.global_headers = this._parse_headers_text(this._textview_text(this.global_headers_view));
            this.manager.body = this._textview_text(this.body_view);
            this.manager.save_config();
        }

        private void _reload_rules() {
            Widget? child = this.rules_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.rules_list.remove(child);
                child = next;
            }

            if (this.manager.rules.size == 0) {
                var empty = new Adw.ActionRow();
                empty.set_title(_("No conditional rules configured"));
                empty.set_subtitle(_("Click + above to match specific paths, headers, or JSON fields"));
                this.rules_list.append(empty);
                return;
            }

            for (int i = 0; i < this.manager.rules.size; i++) {
                int idx = i;
                var rule = this.manager.rules.get(i);
                var row = new Adw.ActionRow();
                row.set_title(rule.name);
                row.set_subtitle(this._format_rule_subtitle(rule));
                row.set_activatable(true);
                row.activated.connect(() => this._open_rule_editor(rule));

                var sw = new Switch();
                sw.set_active(rule.enabled);
                sw.set_valign(Align.CENTER);
                sw.notify["active"].connect(() => {
                    rule.enabled = sw.get_active();
                    this.manager.save_config();
                });
                row.add_suffix(sw);

                if (idx > 0) {
                    var up_btn = new Button.from_icon_name("go-up-symbolic");
                    up_btn.add_css_class("flat");
                    up_btn.set_valign(Align.CENTER);
                    up_btn.clicked.connect(() => {
                        this.manager.move_rule(idx, idx - 1);
                        this._reload_rules();
                    });
                    row.add_suffix(up_btn);
                }
                if (idx < this.manager.rules.size - 1) {
                    var dn_btn = new Button.from_icon_name("go-down-symbolic");
                    dn_btn.add_css_class("flat");
                    dn_btn.set_valign(Align.CENTER);
                    dn_btn.clicked.connect(() => {
                        this.manager.move_rule(idx, idx + 1);
                        this._reload_rules();
                    });
                    row.add_suffix(dn_btn);
                }

                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.set_valign(Align.CENTER);
                del_btn.clicked.connect(() => {
                    this.manager.remove_rule(rule.id);
                    this._reload_rules();
                });
                row.add_suffix(del_btn);

                this.rules_list.append(row);
            }
        }

        private string _format_rule_subtitle(MockRule rule) {
            var parts = new Gee.ArrayList<string>();
            parts.add(@"$(rule.method_pattern) $(rule.path_pattern)");
            parts.add(@"HTTP $(rule.status_code)");
            if (rule.delay_ms > 0) parts.add(@"$(rule.delay_ms)ms delay");
            if (rule.chaos_fail_count > 0) parts.add(@"fail $(rule.chaos_fail_count)x ($(rule.chaos_status_code))");
            return string.joinv(" · ", parts.to_array());
        }

        private void _open_rule_editor(MockRule? rule) {
            this.editing_rule = rule;
            if (rule == null) {
                this.rule_editor_page.set_title(_("New Mock Rule"));
                this.rule_name_entry.set_text("");
                this.rule_enabled_switch.set_active(true);
                this.rule_method_row.set_selected(0);
                this.rule_path_entry.set_text("/webhooks/*");
                this.rule_regex_switch.set_active(false);
                this.rule_header_name_entry.set_text("");
                this.rule_header_val_entry.set_text("");
                this.rule_json_path_entry.set_text("");
                this.rule_json_val_entry.set_text("");
                this.rule_status_spin.set_value(200);
                this.rule_ct_row.set_selected(0);
                this.rule_delay_spin.set_value(0);
                this.rule_jitter_spin.set_value(0);
                this.rule_forward_switch.set_active(false);
                this.rule_headers_view.get_buffer().set_text("", -1);
                this.rule_body_view.get_buffer().set_text("{\"status\":\"ok\"}", -1);
                this.rule_chaos_count_spin.set_value(0);
                this.rule_chaos_status_spin.set_value(503);
                this.rule_chaos_body_entry.set_text("{\"error\":\"Simulated failure\"}");
            } else {
                this.rule_editor_page.set_title(rule.name);
                this.rule_name_entry.set_text(rule.name);
                this.rule_enabled_switch.set_active(rule.enabled);
                this._select_combo_string(this.rule_method_row, rule.method_pattern);
                this.rule_path_entry.set_text(rule.path_pattern);
                this.rule_regex_switch.set_active(rule.path_is_regex);
                this.rule_header_name_entry.set_text(rule.header_name);
                this.rule_header_val_entry.set_text(rule.header_value);
                this.rule_json_path_entry.set_text(rule.json_field_path);
                this.rule_json_val_entry.set_text(rule.json_field_value);
                this.rule_status_spin.set_value(rule.status_code);
                this._select_combo_string(this.rule_ct_row, rule.content_type);
                this.rule_delay_spin.set_value(rule.delay_ms);
                this.rule_jitter_spin.set_value(rule.delay_jitter_ms);
                this.rule_forward_switch.set_active(rule.allow_forwarding);
                this.rule_headers_view.get_buffer().set_text(this._headers_to_text(rule.response_headers), -1);
                this.rule_body_view.get_buffer().set_text(rule.body, -1);
                this.rule_chaos_count_spin.set_value(rule.chaos_fail_count);
                this.rule_chaos_status_spin.set_value(rule.chaos_status_code);
                this.rule_chaos_body_entry.set_text(rule.chaos_body);
            }
            this.nav_view.push_by_tag("rule_editor");
        }

        private void _save_rule_editor() {
            string name = this.rule_name_entry.get_text().strip();
            if (name.length == 0) name = @"Rule $(this.manager.rules.size + 1)";

            bool is_new = (this.editing_rule == null);
            var rule = is_new ? new MockRule() : this.editing_rule;
            rule.name = name;
            rule.enabled = this.rule_enabled_switch.get_active();
            rule.method_pattern = this._combo_string(this.rule_method_row);
            string path = this.rule_path_entry.get_text().strip();
            rule.path_pattern = path.length > 0 ? path : "*";
            rule.path_is_regex = this.rule_regex_switch.get_active();
            rule.header_name = this.rule_header_name_entry.get_text().strip();
            rule.header_value = this.rule_header_val_entry.get_text().strip();
            rule.json_field_path = this.rule_json_path_entry.get_text().strip();
            rule.json_field_value = this.rule_json_val_entry.get_text().strip();
            rule.status_code = (int) this.rule_status_spin.get_value();
            rule.content_type = this._combo_string(this.rule_ct_row);
            rule.delay_ms = (int) this.rule_delay_spin.get_value();
            rule.delay_jitter_ms = (int) this.rule_jitter_spin.get_value();
            rule.allow_forwarding = this.rule_forward_switch.get_active();
            rule.response_headers = this._parse_headers_text(this._textview_text(this.rule_headers_view));
            rule.body = this._textview_text(this.rule_body_view);
            rule.chaos_fail_count = (int) this.rule_chaos_count_spin.get_value();
            rule.chaos_status_code = (int) this.rule_chaos_status_spin.get_value();
            rule.chaos_body = this.rule_chaos_body_entry.get_text();

            if (is_new) {
                this.manager.add_rule(rule);
            } else {
                this.manager.update_rule(rule);
            }

            this._reload_rules();
            this.nav_view.pop();
            this._show_toast(@"Saved rule '$(rule.name)'");
        }

        private void _select_combo_string(Adw.ComboRow row, string val) {
            var model = (StringList) row.get_model();
            for (uint i = 0; i < model.get_n_items(); i++) {
                if (model.get_string(i) == val) {
                    row.set_selected(i);
                    return;
                }
            }
            row.set_selected(0);
        }

        private string _combo_string(Adw.ComboRow row) {
            var model = (StringList) row.get_model();
            return model.get_string(row.get_selected());
        }

        private string _textview_text(TextView tv) {
            TextIter s, e;
            tv.get_buffer().get_bounds(out s, out e);
            return tv.get_buffer().get_text(s, e, false);
        }

        private string _headers_to_text(HashTable<string, string> headers) {
            var sb = new StringBuilder();
            headers.foreach((k, v) => {
                if (sb.len > 0) sb.append("\n");
                sb.append(@"$(k): $(v)");
            });
            return sb.str;
        }

        private HashTable<string, string> _parse_headers_text(string text) {
            var table = new HashTable<string, string>(str_hash, str_equal);
            foreach (var line in text.split("\n")) {
                int colon = line.index_of_char(':');
                if (colon > 0) {
                    string k = line.substring(0, colon).strip();
                    string v = line.substring(colon + 1).strip();
                    if (k.length > 0) table.set(k, v);
                }
            }
            return table;
        }

        private void _show_toast(string message) {
            var toast = new Adw.Toast(message);
            toast.set_timeout(2);
            this.toast_overlay.add_toast(toast);
        }
    }
}
