/*
 * Preferences dialog coordinating tunnels, forwarding rules, signature profiles, and desktop privacy.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/preferences.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/preferences.ui")]
#endif
    public class PreferencesDialog : Adw.PreferencesDialog {
        private WebhookServer server;
        private GLib.Settings? settings;
        private PreferencesTunnelHelper tunnel_helper;
        private PreferencesForwardingHelper forwarding_helper;
        private PreferencesDesktopHelper desktop_helper;

        [GtkChild] private unowned SpinButton port_spin;
        [GtkChild] private unowned Adw.ComboRow provider_combo_row;
        [GtkChild] private unowned Adw.ActionRow configure_provider_row;
        [GtkChild] private unowned Button configure_provider_button;
        [GtkChild] private unowned Adw.ActionRow provider_availability_row;
        [GtkChild] private unowned Label provider_status_label;
        [GtkChild] private unowned Label provider_version_label;
        [GtkChild] private unowned ListBox tunnel_profiles_list;
        [GtkChild] private unowned Button add_profile_button;

        [GtkChild] private unowned Switch enable_forwarding_switch;
        [GtkChild] private unowned ListBox forward_rules_list;
        [GtkChild] private unowned Button fwd_rule_add_button;
        [GtkChild] private unowned ListBox forward_urls_list;
        [GtkChild] private unowned Button fwd_url_add_button;
        [GtkChild] private unowned Switch preserve_method_switch;
        [GtkChild] private unowned Switch forward_headers_switch;

        [GtkChild] private unowned ListBox sig_profiles_list;
        [GtkChild] private unowned Button sig_add_button;

        [GtkChild] private unowned Adw.ComboRow color_scheme_row;
        [GtkChild] private unowned Adw.SwitchRow redaction_default_switch;
        [GtkChild] private unowned Adw.SwitchRow notifications_enabled_switch;
        [GtkChild] private unowned Adw.ComboRow notifications_method_row;
        [GtkChild] private unowned Adw.EntryRow notifications_path_entry;
        [GtkChild] private unowned SpinButton retention_days_spin;
        [GtkChild] private unowned SpinButton retention_max_spin;
        [GtkChild] private unowned Button run_retention_button;
        [GtkChild] private unowned ListBox collections_list;
        [GtkChild] private unowned Button add_collection_button;

        public PreferencesDialog(
            Gtk.Window parent,
            TunnelManager tunnel_manager,
            WebhookServer server,
            RequestStorage? storage = null
        ) {
            Object();
            this.server = server;

            var schema_source = SettingsSchemaSource.get_default();
            if (schema_source != null && schema_source.lookup(Config.APP_ID, true) != null) {
                this.settings = new GLib.Settings(Config.APP_ID);
                this.settings.bind("forwarded-port", this.port_spin, "value", SettingsBindFlags.DEFAULT);
            }

            this.tunnel_helper = new PreferencesTunnelHelper(
                this, tunnel_manager,
                this.provider_combo_row, this.configure_provider_row, this.configure_provider_button,
                this.provider_availability_row, this.provider_status_label, this.provider_version_label,
                this.tunnel_profiles_list, this.add_profile_button
            );

            this.forwarding_helper = new PreferencesForwardingHelper(
                this, this.server, this.settings,
                this.enable_forwarding_switch, this.preserve_method_switch,
                this.forward_headers_switch, this.forward_urls_list,
                this.fwd_url_add_button, this.forward_rules_list, this.fwd_rule_add_button
            );

            this.desktop_helper = new PreferencesDesktopHelper(
                this, this.server.collection_manager, storage, this.settings,
                this.color_scheme_row, this.redaction_default_switch,
                this.notifications_enabled_switch, this.notifications_method_row,
                this.notifications_path_entry, this.retention_days_spin,
                this.retention_max_spin, this.run_retention_button,
                this.collections_list, this.add_collection_button
            );

            this.sig_add_button.clicked.connect(this._on_add_signature_profile);
            this.server.signature_manager.profiles_changed.connect(this._reload_signature_profiles);
            this._reload_signature_profiles();
        }

        private void _on_add_signature_profile() {
            var dialog = new SignatureProfileDialog(this.server.signature_manager);
            dialog.present(this);
        }

        private void _reload_signature_profiles() {
            Widget? child = this.sig_profiles_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.sig_profiles_list.remove(child);
                child = next;
            }

            var profiles = this.server.signature_manager.get_profiles();
            if (profiles.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No signature profiles configured"));
                empty_row.set_subtitle(_("Click + to add a signature profile"));
                this.sig_profiles_list.append(empty_row);
                return;
            }

            foreach (var profile in profiles) {
                var row = new Adw.ActionRow();
                row.set_title(profile.name);
                row.set_subtitle(@"$(profile.provider) · $(profile.header_name) · $(profile.path_pattern)");

                var toggle = new Switch();
                toggle.set_active(profile.enabled);
                toggle.set_valign(Align.CENTER);
                toggle.notify["active"].connect(() => {
                    profile.enabled = toggle.get_active();
                    this.server.signature_manager.update_profile(profile);
                });
                row.add_suffix(toggle);

                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.set_valign(Align.CENTER);
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.clicked.connect(() => {
                    this.server.signature_manager.delete_profile_async.begin(profile.id);
                });
                row.add_suffix(del_btn);

                this.sig_profiles_list.append(row);
            }
        }
    }
}
