/*
 * Path-based forwarding rules and default fallback URLs controller for PreferencesDialog.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Manages global forwarding toggles, default fallback URLs list, and ordered ForwardRule items.
     */
    public class PreferencesForwardingHelper : GLib.Object {
        private unowned Adw.PreferencesDialog dialog;
        private WebhookServer server;
        private GLib.Settings? settings;

        private unowned Switch enable_forwarding_switch;
        private unowned Switch preserve_method_switch;
        private unowned Switch forward_headers_switch;
        private unowned ListBox forward_urls_list;
        private unowned Button fwd_url_add_button;
        private unowned ListBox forward_rules_list;
        private unowned Button fwd_rule_add_button;

        private Gee.ArrayList<string> default_urls;
        private bool initializing = true;

        public PreferencesForwardingHelper(
            Adw.PreferencesDialog dialog,
            WebhookServer server,
            GLib.Settings? settings,
            Switch enable_forwarding_switch,
            Switch preserve_method_switch,
            Switch forward_headers_switch,
            ListBox forward_urls_list,
            Button fwd_url_add_button,
            ListBox forward_rules_list,
            Button fwd_rule_add_button
        ) {
            this.dialog = dialog;
            this.server = server;
            this.settings = settings;
            this.enable_forwarding_switch = enable_forwarding_switch;
            this.preserve_method_switch = preserve_method_switch;
            this.forward_headers_switch = forward_headers_switch;
            this.forward_urls_list = forward_urls_list;
            this.fwd_url_add_button = fwd_url_add_button;
            this.forward_rules_list = forward_rules_list;
            this.fwd_rule_add_button = fwd_rule_add_button;

            this.default_urls = new Gee.ArrayList<string>();

            this._load_state();
            this._connect_signals();
            this.initializing = false;
        }

        private void _load_state() {
            this.enable_forwarding_switch.set_active(this.server.is_forwarding_enabled());
            this.preserve_method_switch.set_active(this.server.get_preserve_method());
            this.forward_headers_switch.set_active(this.server.get_forward_headers());

            this.default_urls.clear();
            foreach (var u in this.server.get_forward_urls()) {
                if (!this.default_urls.contains(u)) {
                    this.default_urls.add(u);
                }
            }
            this._reload_default_urls();
            this._reload_rules();
        }

        private void _connect_signals() {
            this.enable_forwarding_switch.notify["active"].connect(this._on_options_changed);
            this.preserve_method_switch.notify["active"].connect(this._on_options_changed);
            this.forward_headers_switch.notify["active"].connect(this._on_options_changed);

            this.fwd_url_add_button.clicked.connect(this._on_add_default_url);

            this.fwd_rule_add_button.clicked.connect(this._on_add_rule);
            this.server.forwarding_manager.rules_changed.connect(this._reload_rules);
        }

        private void _on_options_changed() {
            if (this.initializing) return;
            bool enabled = this.enable_forwarding_switch.get_active();
            bool preserve = this.preserve_method_switch.get_active();
            bool headers = this.forward_headers_switch.get_active();

            this.server.set_forwarding_enabled(enabled);
            this.server.set_preserve_method(preserve);
            this.server.set_forward_headers(headers);

            if (this.settings != null) {
                this.settings.set_boolean("forwarding-enabled", enabled);
                this.settings.set_boolean("forwarding-preserve-method", preserve);
                this.settings.set_boolean("forwarding-headers", headers);
            }
        }

        private void _on_add_default_url() {
            var url_dialog = new ForwardUrlDialog(this.default_urls);
            url_dialog.url_added.connect((url) => {
                this.default_urls.add(url);
                this._persist_default_urls();
                this._reload_default_urls();
            });
            url_dialog.present(this.dialog);
        }

        private void _persist_default_urls() {
            this.server.set_forward_urls(this.default_urls);
            if (this.settings != null) {
                this.settings.set_strv("forwarding-urls", this.default_urls.to_array());
            }
        }

        private static string _format_url_title(string url) {
            try {
                var uri = Uri.parse(url, UriFlags.NONE);
                string? host = uri.get_host();
                if (host != null && host.length > 0) {
                    int port = uri.get_port();
                    return port > 0 ? @"$host:$port" : host;
                }
            } catch (Error e) {
                debug("Could not parse forward URL host: %s", e.message);
            }
            return _("Forward Target");
        }

        private void _clear_list_box(ListBox box) {
            Widget? child = box.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                box.remove(child);
                child = next;
            }
        }

        private void _reload_default_urls() {
            this._clear_list_box(this.forward_urls_list);

            if (this.default_urls.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No default forward URLs"));
                empty_row.set_subtitle(_("Click + to add a fallback URL"));
                this.forward_urls_list.append(empty_row);
                return;
            }

            foreach (var url in this.default_urls) {
                var row = new Adw.ActionRow();
                row.set_title(_format_url_title(url));
                row.set_subtitle(url);
                row.set_subtitle_selectable(true);

                string captured_url = url;
                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.set_valign(Align.CENTER);
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.set_tooltip_text(_("Remove forward URL"));
                del_btn.clicked.connect(() => {
                    this.default_urls.remove(captured_url);
                    this._persist_default_urls();
                    this._reload_default_urls();
                });
                row.add_suffix(del_btn);

                this.forward_urls_list.append(row);
            }
        }

        private void _on_add_rule() {
            var rule_dialog = new ForwardRuleDialog();
            rule_dialog.rule_added.connect((name, path_pat, target_url) => {
                var rule = new ForwardRule.with_details(
                    name,
                    path_pat,
                    target_url,
                    this.preserve_method_switch.get_active(),
                    this.forward_headers_switch.get_active(),
                    true
                );
                this.server.forwarding_manager.add_rule(rule);
            });
            rule_dialog.present(this.dialog);
        }

        private void _reload_rules() {
            this._clear_list_box(this.forward_rules_list);

            var rules = this.server.forwarding_manager.get_rules();
            if (rules.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No path routing rules configured"));
                empty_row.set_subtitle(_("Click + to add a path routing rule"));
                this.forward_rules_list.append(empty_row);
                return;
            }

            foreach (var rule in rules) {
                var row = new Adw.ActionRow();
                row.set_title(rule.name);
                row.set_subtitle(@"$(rule.path_pattern) -> $(rule.target_url)");

                var toggle = new Switch();
                toggle.set_active(rule.enabled);
                toggle.set_valign(Align.CENTER);
                toggle.notify["active"].connect(() => {
                    rule.enabled = toggle.get_active();
                    this.server.forwarding_manager.update_rule(rule);
                });
                row.add_suffix(toggle);

                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.set_valign(Align.CENTER);
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.clicked.connect(() => this.server.forwarding_manager.remove_rule(rule.id));
                row.add_suffix(del_btn);

                this.forward_rules_list.append(row);
            }
        }
    }
}
