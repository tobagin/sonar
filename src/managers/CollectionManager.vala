/*
 * Persistence manager for named webhook collections.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Loads and atomically saves named collections in collections.json.
     */
    public class CollectionManager : GLib.Object {
        private Gee.ArrayList<RequestCollection> collections;
        private File data_dir;
        private File collections_file;

        public signal void collections_changed();

        public CollectionManager(owned string? data_dir_path = null) {
            this.collections = new Gee.ArrayList<RequestCollection>();

            if (data_dir_path == null) {
                var xdg = Environment.get_variable("XDG_DATA_HOME");
                data_dir_path = (xdg != null && xdg.length > 0)
                    ? GLib.Path.build_filename(xdg, "sonar")
                    : GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
            }

            this.data_dir = File.new_for_path(data_dir_path);
            try {
                if (!this.data_dir.query_exists()) {
                    this.data_dir.make_directory_with_parents();
                }
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create collections directory: %s", e.message);
                }
            }

            this.collections_file = this.data_dir.get_child("collections.json");
            this._load();
        }

        public Gee.List<RequestCollection> get_collections() {
            return this.collections.read_only_view;
        }

        public RequestCollection? get_by_id(string id) {
            foreach (var c in this.collections) {
                if (c.id == id) return c;
            }
            return null;
        }

        public void add_collection(RequestCollection collection) {
            this.collections.add(collection);
            this._save();
            this.collections_changed();
        }

        public bool remove_collection(string id) {
            for (int i = 0; i < this.collections.size; i++) {
                if (this.collections.get(i).id == id) {
                    this.collections.remove_at(i);
                    this._save();
                    this.collections_changed();
                    return true;
                }
            }
            return false;
        }

        private void _load() {
            if (!this.collections_file.query_exists()) return;
            try {
                uint8[] contents;
                this.collections_file.load_contents(null, out contents, null);
                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) return;

                root.get_array().foreach_element((arr, idx, elem) => {
                    var c = RequestCollection.from_json(elem);
                    if (c != null) this.collections.add(c);
                });
            } catch (Error e) {
                warning("Failed to load collections: %s", e.message);
            }
        }

        private void _save() {
            try {
                var builder = new Json.Builder();
                builder.begin_array();
                foreach (var c in this.collections) {
                    builder.add_value(c.to_json());
                }
                builder.end_array();

                var gen = new Json.Generator();
                gen.set_root(builder.get_root());
                gen.pretty = true;
                gen.indent = 2;

                var tmp = this.data_dir.get_child("collections.json.tmp");
                tmp.replace_contents(gen.to_data(null).data, null, false,
                                     FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this.collections_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save collections: %s", e.message);
            }
        }
    }
}
