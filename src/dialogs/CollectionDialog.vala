/*
 * Modal dialog for creating a named webhook request collection.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

#if DEVELOPMENT
    [GtkTemplate (ui = "/io/github/tobagin/sonar/Devel/collection_dialog.ui")]
#else
    [GtkTemplate (ui = "/io/github/tobagin/sonar/collection_dialog.ui")]
#endif
    public class CollectionDialog : Adw.Dialog {
        private const string[] COLLECTION_COLORS = { "blue", "teal", "green", "orange", "red", "purple" };

        [GtkChild] private unowned Button add_button;
        [GtkChild] private unowned Adw.EntryRow name_entry;
        [GtkChild] private unowned Adw.ComboRow color_row;

        private CollectionManager collection_manager;

        /**
         * Creates a modal dialog to configure and save a new RequestCollection.
         */
        public CollectionDialog(CollectionManager collection_manager) {
            Object();
            this.collection_manager = collection_manager;

            this.add_button.clicked.connect(this._on_add_clicked);
            this.name_entry.entry_activated.connect(this._on_add_clicked);
        }

        private void _on_add_clicked() {
            string name = this.name_entry.get_text().strip();
            if (name.length == 0) {
                var alert = new Adw.AlertDialog(
                    _("Missing Name"),
                    _("Enter a collection name before saving.")
                );
                alert.add_response("ok", _("OK"));
                alert.present(this);
                return;
            }

            uint cidx = this.color_row.get_selected();
            string color = cidx < COLLECTION_COLORS.length ? COLLECTION_COLORS[cidx] : "blue";
            this.collection_manager.add_collection(new RequestCollection.with_details(name, color));
            this.close();
        }
    }
}
