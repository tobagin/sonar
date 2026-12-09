/*
 * Collapsible JSON tree viewer widget using GTK4 expanders and boxes.
 */

using Gtk;
using Json;
using GLib;

namespace Sonar {

    /**
     * Renders parsed JSON interactively as collapsible nodes with type styling and copy actions.
     */
    public class JsonTreeView : Gtk.Box {
        private const int MAX_DEPTH = 16;
        private const int MAX_NODES = 800;
        private int rendered_nodes = 0;

        public signal void value_copied(string message);

        public JsonTreeView() {
            GLib.Object(orientation: Orientation.VERTICAL, spacing: 4);
            this.set_margin_top(8);
            this.set_margin_bottom(8);
            this.set_margin_start(8);
            this.set_margin_end(8);
        }

        public bool load_json(string json_text) {
            this.clear();
            this.rendered_nodes = 0;

            if (json_text.strip().length == 0) {
                return false;
            }

            try {
                var parser = new Json.Parser();
                parser.load_from_data(json_text);
                var root = parser.get_root();
                if (root == null) {
                    return false;
                }
                if (root.get_node_type() != Json.NodeType.OBJECT &&
                    root.get_node_type() != Json.NodeType.ARRAY) {
                    return false;
                }
                this.append(this._build_node("$", root, 0));
                return true;
            } catch (Error e) {
                return false;
            }
        }

        public void clear() {
            Widget? child = this.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.remove(child);
                child = next;
            }
        }

        private Widget _build_node(string key, Json.Node node, int depth) {
            if (this.rendered_nodes >= MAX_NODES) {
                var limit_lbl = new Label(_("... (node display limit reached)"));
                limit_lbl.add_css_class("dim-label");
                limit_lbl.set_xalign(0);
                return limit_lbl;
            }
            this.rendered_nodes++;

            var ntype = node.get_node_type();
            if (ntype == Json.NodeType.OBJECT) {
                var obj = node.get_object();
                uint len = obj.get_size();
                if (depth >= MAX_DEPTH || len == 0) {
                    return this._make_leaf_row(key, @"{$len}", "dim-label", "{}");
                }
                var expander = new Gtk.Expander(@"$key  {$len}");
                expander.set_expanded(depth < 2);
                var children_box = new Box(Orientation.VERTICAL, 2);
                children_box.set_margin_start(16);
                obj.foreach_member((o, member_name, member_node) => {
                    children_box.append(this._build_node(member_name, member_node, depth + 1));
                });
                expander.set_child(children_box);
                return expander;
            }

            if (ntype == Json.NodeType.ARRAY) {
                var arr = node.get_array();
                uint len = arr.get_length();
                if (depth >= MAX_DEPTH || len == 0) {
                    return this._make_leaf_row(key, @"[$len]", "dim-label", "[]");
                }
                var expander = new Gtk.Expander(@"$key  [$len]");
                expander.set_expanded(depth < 2);
                var children_box = new Box(Orientation.VERTICAL, 2);
                children_box.set_margin_start(16);
                for (uint i = 0; i < len; i++) {
                    children_box.append(this._build_node(@"[$i]", arr.get_element(i), depth + 1));
                }
                expander.set_child(children_box);
                return expander;
            }

            if (ntype == Json.NodeType.NULL) {
                return this._make_leaf_row(key, "null", "dim-label", "null");
            }

            var vtype = node.get_value_type();
            if (vtype == typeof(string)) {
                string raw = node.get_string();
                string display = raw.length > 160 ? raw.substring(0, 160) + "…" : raw;
                return this._make_leaf_row(key, @"\"$display\"", "success", raw);
            }
            if (vtype == typeof(bool)) {
                string val = node.get_boolean() ? "true" : "false";
                return this._make_leaf_row(key, val, "warning", val);
            }
            if (vtype == typeof(int64)) {
                string val = node.get_int().to_string();
                return this._make_leaf_row(key, val, "warning", val);
            }
            if (vtype == typeof(double)) {
                string val = node.get_double().to_string();
                return this._make_leaf_row(key, val, "warning", val);
            }

            return this._make_leaf_row(key, "<value>", "dim-label", "");
        }

        private Box _make_leaf_row(string key, string display_val, string css_class, string raw_val) {
            var row = new Box(Orientation.HORIZONTAL, 8);
            row.set_margin_top(2);
            row.set_margin_bottom(2);

            var key_lbl = new Label(@"$key:");
            key_lbl.add_css_class("accent");
            key_lbl.add_css_class("monospace");
            key_lbl.set_valign(Align.START);
            row.append(key_lbl);

            var val_lbl = new Label(display_val);
            val_lbl.add_css_class(css_class);
            val_lbl.add_css_class("monospace");
            val_lbl.set_wrap(true);
            val_lbl.set_selectable(true);
            val_lbl.set_xalign(0);
            val_lbl.set_hexpand(true);
            row.append(val_lbl);

            var copy_btn = new Button.from_icon_name("edit-copy-symbolic");
            copy_btn.add_css_class("flat");
            copy_btn.set_valign(Align.CENTER);
            copy_btn.set_tooltip_text(_("Copy value"));
            copy_btn.clicked.connect(() => {
                var win = this.get_root() as Gtk.Window;
                if (win != null) {
                    win.get_clipboard().set_text(raw_val);
                    value_copied(@"Copied '$key' value");
                }
            });
            row.append(copy_btn);

            return row;
        }
    }
}
