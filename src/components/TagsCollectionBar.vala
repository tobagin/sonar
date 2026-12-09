/*
 * Collection selector and removable tag chips bar for captured requests.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Lets users assign a named collection and color-coded tags to any WebhookRequest.
     */
    public class TagsCollectionBar : Gtk.Box {
        private DropDown collection_dropdown;
        private Box tags_box;
        private Entry tag_entry;
        private Button add_tag_button;

        private CollectionManager? collection_manager = null;
        private RequestStorage? storage = null;
        private WebhookRequest? current_request = null;
        private Gee.ArrayList<string> collection_ids;
        private bool updating_ui = false;

        public signal void metadata_changed(WebhookRequest request);

        public TagsCollectionBar() {
            Object(orientation: Orientation.HORIZONTAL, spacing: 6);
            this.collection_ids = new Gee.ArrayList<string>();
            this._build_ui();
        }

        private void _build_ui() {
            this.collection_dropdown = new DropDown(new StringList({ _("No Collection") }), null);
            this.collection_dropdown.set_tooltip_text(_("Assign request to collection"));
            this.collection_dropdown.notify["selected"].connect(this._on_collection_selected);
            this.append(this.collection_dropdown);

            this.tags_box = new Box(Orientation.HORIZONTAL, 4);
            this.tags_box.set_hexpand(true);
            this.append(this.tags_box);

            this.tag_entry = new Entry();
            this.tag_entry.set_placeholder_text(_("Add tag..."));
            this.tag_entry.set_width_chars(10);
            this.tag_entry.activate.connect(this._on_add_tag);
            this.append(this.tag_entry);

            this.add_tag_button = new Button.from_icon_name("list-add-symbolic");
            this.add_tag_button.add_css_class("flat");
            this.add_tag_button.set_tooltip_text(_("Add tag"));
            this.add_tag_button.clicked.connect(this._on_add_tag);
            this.append(this.add_tag_button);
        }

        public void set_managers(RequestStorage? storage, CollectionManager? mgr) {
            this.storage = storage;
            this.collection_manager = mgr;
            if (mgr != null) {
                mgr.collections_changed.connect(this._rebuild_collections);
                this._rebuild_collections();
            }
        }

        private void _rebuild_collections() {
            this.updating_ui = true;
            this.collection_ids.clear();
            var labels = new Gee.ArrayList<string>();
            labels.add(_("No Collection"));
            this.collection_ids.add("");

            if (this.collection_manager != null) {
                foreach (var c in this.collection_manager.get_collections()) {
                    this.collection_ids.add(c.id);
                    labels.add(c.name);
                }
            }
            this.collection_dropdown.set_model(new StringList(labels.to_array()));
            this._sync_selected_collection();
            this.updating_ui = false;
        }

        private void _sync_selected_collection() {
            if (this.current_request == null || this.current_request.collection_id == null) {
                this.collection_dropdown.set_selected(0);
                return;
            }
            for (int i = 0; i < this.collection_ids.size; i++) {
                if (this.collection_ids.get(i) == this.current_request.collection_id) {
                    this.collection_dropdown.set_selected((uint) i);
                    return;
                }
            }
            this.collection_dropdown.set_selected(0);
        }

        public void show_request(WebhookRequest? request) {
            this.current_request = request;
            this.updating_ui = true;
            this._sync_selected_collection();
            this._rebuild_tag_chips();
            this.updating_ui = false;
        }

        private void _on_collection_selected() {
            if (this.updating_ui || this.current_request == null) return;
            uint sel = this.collection_dropdown.get_selected();
            string? col_id = (sel > 0 && sel < this.collection_ids.size) ? this.collection_ids.get((int) sel) : null;
            this.current_request.collection_id = col_id;
            if (this.storage != null) {
                this.storage.update_request_metadata(this.current_request);
            }
            metadata_changed(this.current_request);
        }

        private void _on_add_tag() {
            if (this.current_request == null) return;
            string raw = this.tag_entry.get_text().strip().replace(" ", "-");
            if (raw.has_prefix("#")) raw = raw.substring(1);
            if (raw.length == 0) return;

            if (!this.current_request.tags.contains(raw)) {
                this.current_request.tags.add(raw);
                if (this.storage != null) {
                    this.storage.update_request_metadata(this.current_request);
                }
                this._rebuild_tag_chips();
                metadata_changed(this.current_request);
            }
            this.tag_entry.set_text("");
        }

        private void _rebuild_tag_chips() {
            Widget? child = this.tags_box.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.tags_box.remove(child);
                child = next;
            }
            if (this.current_request == null) return;

            foreach (var tag in this.current_request.tags) {
                var chip = new Button.with_label(@"#$tag ×");
                chip.add_css_class("pill");
                chip.add_css_class("flat");
                chip.set_tooltip_text(@"Remove tag #$tag");
                chip.clicked.connect(() => {
                    this.current_request.tags.remove(tag);
                    if (this.storage != null) {
                        this.storage.update_request_metadata(this.current_request);
                    }
                    this._rebuild_tag_chips();
                    metadata_changed(this.current_request);
                });
                this.tags_box.append(chip);
            }
        }
    }
}
