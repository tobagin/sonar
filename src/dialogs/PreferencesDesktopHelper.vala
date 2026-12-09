/*
 * Desktop, Privacy, Notifications, Retention, and Collections controller for PreferencesDialog.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Manages Desktop and Privacy preferences page controls and persistence.
     */
    public class PreferencesDesktopHelper : GLib.Object {
        private const string[] SCHEMES = { "system", "light", "dark" };
        private const string[] NOTIF_METHODS = { "ALL", "POST", "GET", "PUT", "DELETE", "PATCH" };

        private unowned Adw.PreferencesDialog dialog;
        private CollectionManager collection_manager;
        private RequestStorage? storage;
        private GLib.Settings? settings;

        private unowned Adw.ComboRow color_scheme_row;
        private unowned Adw.SwitchRow run_in_background_switch;
        private unowned Adw.SwitchRow start_in_background_switch;
        private unowned Adw.SwitchRow redaction_default_switch;
        private unowned Adw.SwitchRow notifications_enabled_switch;
        private unowned Adw.ComboRow notifications_method_row;
        private unowned Adw.EntryRow notifications_path_entry;
        private unowned SpinButton retention_days_spin;
        private unowned SpinButton retention_max_spin;
        private unowned Button run_retention_button;
        private unowned ListBox collections_list;
        private unowned Button add_collection_button;

        private bool initializing = true;

        public PreferencesDesktopHelper(
            Adw.PreferencesDialog dialog,
            CollectionManager collection_manager,
            RequestStorage? storage,
            GLib.Settings? settings,
            Adw.ComboRow color_scheme_row,
            Adw.SwitchRow run_in_background_switch,
            Adw.SwitchRow start_in_background_switch,
            Adw.SwitchRow redaction_default_switch,
            Adw.SwitchRow notifications_enabled_switch,
            Adw.ComboRow notifications_method_row,
            Adw.EntryRow notifications_path_entry,
            SpinButton retention_days_spin,
            SpinButton retention_max_spin,
            Button run_retention_button,
            ListBox collections_list,
            Button add_collection_button
        ) {
            this.dialog = dialog;
            this.collection_manager = collection_manager;
            this.storage = storage;
            this.settings = settings;
            this.color_scheme_row = color_scheme_row;
            this.run_in_background_switch = run_in_background_switch;
            this.start_in_background_switch = start_in_background_switch;
            this.redaction_default_switch = redaction_default_switch;
            this.notifications_enabled_switch = notifications_enabled_switch;
            this.notifications_method_row = notifications_method_row;
            this.notifications_path_entry = notifications_path_entry;
            this.retention_days_spin = retention_days_spin;
            this.retention_max_spin = retention_max_spin;
            this.run_retention_button = run_retention_button;
            this.collections_list = collections_list;
            this.add_collection_button = add_collection_button;

            this._load_state();
            this._connect_signals();
            this.initializing = false;
        }

        private void _load_state() {
            if (this.settings != null) {
                string scheme = this.settings.get_string("color-scheme");
                for (int i = 0; i < SCHEMES.length; i++) {
                    if (SCHEMES[i] == scheme) {
                        this.color_scheme_row.set_selected(i);
                        break;
                    }
                }
                this.settings.bind("run-in-background", this.run_in_background_switch, "active", SettingsBindFlags.DEFAULT);
                if (this.settings.settings_schema.has_key("start-in-background")) {
                    this.settings.bind("start-in-background", this.start_in_background_switch, "active", SettingsBindFlags.DEFAULT);
                }
                this.settings.bind("redaction-enabled", this.redaction_default_switch, "active", SettingsBindFlags.DEFAULT);
                this.settings.bind("notifications-enabled", this.notifications_enabled_switch, "active", SettingsBindFlags.DEFAULT);
                this.settings.bind("notifications-path-filter", this.notifications_path_entry, "text", SettingsBindFlags.DEFAULT);
                this.settings.bind("retention-days", this.retention_days_spin, "value", SettingsBindFlags.DEFAULT);
                this.settings.bind("retention-max-count", this.retention_max_spin, "value", SettingsBindFlags.DEFAULT);

                string m = this.settings.get_string("notifications-method-filter").up();
                for (int i = 0; i < NOTIF_METHODS.length; i++) {
                    if (NOTIF_METHODS[i] == m) {
                        this.notifications_method_row.set_selected(i);
                        break;
                    }
                }
            }
            this.run_in_background_switch.bind_property(
                "active", this.start_in_background_switch, "sensitive", BindingFlags.SYNC_CREATE
            );
            this._reload_collections();
        }

        private void _connect_signals() {
            this.color_scheme_row.notify["selected"].connect(() => {
                if (this.initializing) return;
                uint idx = this.color_scheme_row.get_selected();
                if (idx < SCHEMES.length) {
                    ThemeManager.apply_color_scheme(SCHEMES[idx]);
                    if (this.settings != null) {
                        this.settings.set_string("color-scheme", SCHEMES[idx]);
                    }
                }
            });

            this.notifications_method_row.notify["selected"].connect(() => {
                if (this.initializing || this.settings == null) return;
                uint idx = this.notifications_method_row.get_selected();
                if (idx < NOTIF_METHODS.length) {
                    this.settings.set_string("notifications-method-filter", NOTIF_METHODS[idx]);
                }
            });

            this.run_retention_button.clicked.connect(this._on_run_retention);
            this.add_collection_button.clicked.connect(this._on_add_collection);
            this.collection_manager.collections_changed.connect(this._reload_collections);
        }

        private void _on_run_retention() {
            if (this.storage == null) return;
            int days = (int) this.retention_days_spin.get_value();
            int max_count = (int) this.retention_max_spin.get_value();
            this.storage.set_retention_policy(days, max_count);
            int pruned = this.storage.apply_retention_policy(days, max_count);
            var alert = new Adw.AlertDialog(
                _("Retention Cleanup Complete"),
                pruned == 0 ? _("No unstarred expired items needed removal.") : @"Pruned $pruned expired history item(s) (starred items preserved)."
            );
            alert.add_response("ok", _("OK"));
            alert.present(this.dialog);
        }

        private void _on_add_collection() {
            new CollectionDialog(this.collection_manager).present(this.dialog);
        }

        private void _reload_collections() {
            Widget? child = this.collections_list.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.collections_list.remove(child);
                child = next;
            }

            var cols = this.collection_manager.get_collections();
            if (cols.size == 0) {
                var empty_row = new Adw.ActionRow();
                empty_row.set_title(_("No collections defined"));
                empty_row.set_subtitle(_("Click + to create a collection"));
                this.collections_list.append(empty_row);
                return;
            }

            foreach (var col in cols) {
                var row = new Adw.ActionRow();
                row.set_title(col.name);
                row.set_subtitle(@"Color tag: $(col.color)");

                var del_btn = new Button.from_icon_name("user-trash-symbolic");
                del_btn.set_valign(Align.CENTER);
                del_btn.add_css_class("flat");
                del_btn.add_css_class("destructive-action");
                del_btn.clicked.connect(() => this.collection_manager.remove_collection(col.id));
                row.add_suffix(del_btn);

                this.collections_list.append(row);
            }
        }
    }
}
