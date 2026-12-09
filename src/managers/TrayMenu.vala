/*
 * com.canonical.dbusmenu implementation for the Sonar system tray menu.
 */

using GLib;

namespace Sonar {

    public struct DbusMenuEvent {
        public int32 id;
        public string event_id;
        public Variant data;
        public uint32 timestamp;
    }

    [DBus (name = "com.canonical.dbusmenu")]
    public class TrayMenu : GLib.Object {
        internal const int32 PROVIDER_SUBMENU_ID = 13;
        internal const int32 PROVIDER_ID_BASE = 100;

        private unowned TrayManager owner;

        public TrayMenu(TrayManager owner) {
            this.owner = owner;
        }

        public uint32 version { get { return 3; } }
        public string text_direction { owned get { return "ltr"; } }
        public string status { owned get { return "normal"; } }
        public string[] icon_theme_path { owned get { return new string[0]; } }

        public void get_layout(int32 parent_id, int32 recursion_depth, string[] property_names,
                               out uint32 revision, [DBus (signature = "(ia{sv}av)")] out Variant layout) throws Error {
            revision = this.owner.menu_revision;
            layout = this._build_node(parent_id, recursion_depth);
        }

        public void get_group_properties(int32[] ids, string[] property_names,
                                         [DBus (signature = "a(ia{sv})")] out Variant properties) throws Error {
            var b = new VariantBuilder(new VariantType("a(ia{sv})"));
            foreach (int32 id in ids) {
                b.open(new VariantType("(ia{sv})"));
                b.add("i", id);
                b.add_value(this._props_variant(id));
                b.close();
            }
            properties = b.end();
        }

        public new void get_property(int32 id, string name, out Variant value) throws Error {
            Variant props = this._props_variant(id);
            Variant? found = props.lookup_value(name, null);
            value = found ?? new Variant.string("");
        }

        public void event(int32 id, string event_id, Variant data, uint32 timestamp) throws Error {
            if (event_id == "clicked") {
                this.owner.dispatch_menu_click(id);
            }
        }

        public void event_group(DbusMenuEvent[] events, out int32[] id_errors) throws Error {
            foreach (var ev in events) {
                if (ev.event_id == "clicked") {
                    this.owner.dispatch_menu_click(ev.id);
                }
            }
            id_errors = new int32[0];
        }

        public void about_to_show(int32 id, out bool need_update) throws Error { need_update = false; }

        public void about_to_show_group(int32[] ids, out int32[] updates_needed, out int32[] id_errors) throws Error {
            updates_needed = new int32[0];
            id_errors = new int32[0];
        }

        public signal void layout_updated(uint32 revision, int32 parent_id);

        private Variant _build_node(int32 id, int32 depth) {
            var children = new VariantBuilder(new VariantType("av"));
            int32 next_depth = depth > 0 ? depth - 1 : -1;
            if (id == 0 && (depth < 0 || depth > 0)) {
                int32[] ids = { 1, 2, 3, PROVIDER_SUBMENU_ID, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
                foreach (int32 cid in ids) {
                    children.add("v", this._build_node(cid, next_depth));
                }
            } else if (id == PROVIDER_SUBMENU_ID && (depth < 0 || depth > 0)) {
                var providers = this.owner.tunnel_manager.get_all_providers();
                for (int i = 0; i < providers.size; i++) {
                    children.add("v", this._build_node(PROVIDER_ID_BASE + i, next_depth));
                }
            }
            return new Variant.tuple({
                new Variant.int32(id),
                this._props_variant(id),
                children.end()
            });
        }

        private Variant _props_variant(int32 id) {
            var b = new VariantBuilder(new VariantType("a{sv}"));
            var prov = this.owner.tunnel_manager.get_active_provider();
            var tst = this.owner.tunnel_manager.get_status();
            var mcp = this.owner.mcp_server;

            if (id >= PROVIDER_ID_BASE) {
                var providers = this.owner.tunnel_manager.get_all_providers();
                int idx = id - PROVIDER_ID_BASE;
                if (idx >= 0 && idx < providers.size) {
                    var p = providers.get(idx);
                    string active_id = this.owner.tunnel_manager.get_active_provider_id();
                    b.add("{sv}", "label", new Variant.string(p.get_display_name()));
                    b.add("{sv}", "toggle-type", new Variant.string("radio"));
                    b.add("{sv}", "toggle-state", new Variant.int32(p.get_provider_id() == active_id ? 1 : 0));
                    b.add("{sv}", "enabled", new Variant.boolean(!tst.active));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                }
                return b.end();
            }

            switch (id) {
                case 0:
                    b.add("{sv}", "children-display", new Variant.string("submenu"));
                    break;
                case 1:
                    b.add("{sv}", "label", new Variant.string(this.owner.window_visible ? _("Hide Sonar") : _("Show Sonar")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 2: case 6: case 10:
                    b.add("{sv}", "type", new Variant.string("separator"));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 3:
                    string lbl = tst.active ? _("Tunnel: Active") : _("Tunnel: Stopped");
                    b.add("{sv}", "label", new Variant.string(lbl));
                    b.add("{sv}", "enabled", new Variant.boolean(false));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 13:
                    b.add("{sv}", "label", new Variant.string(@"Provider: $(prov.get_display_name())"));
                    b.add("{sv}", "children-display", new Variant.string("submenu"));
                    b.add("{sv}", "enabled", new Variant.boolean(!tst.active));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 4:
                    b.add("{sv}", "label", new Variant.string(this.owner.get_tunnel_toggle_label()));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 5:
                    b.add("{sv}", "label", new Variant.string(_("Copy Public URL")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(this.owner.is_tunnel_url_copyable()));
                    break;
                case 7:
                    string mlbl = mcp.is_running ? @"MCP: Running (:$(mcp.port))" : _("MCP: Stopped");
                    b.add("{sv}", "label", new Variant.string(mlbl));
                    b.add("{sv}", "enabled", new Variant.boolean(false));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 8:
                    b.add("{sv}", "label", new Variant.string(mcp.is_running ? _("Stop MCP Server") : _("Start MCP Server")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 9:
                    b.add("{sv}", "label", new Variant.string(_("Copy MCP Endpoint")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(mcp.is_running));
                    break;
                case 11:
                    b.add("{sv}", "label", new Variant.string(_("Preferences")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
                case 12:
                    b.add("{sv}", "label", new Variant.string(_("Quit")));
                    b.add("{sv}", "enabled", new Variant.boolean(true));
                    b.add("{sv}", "visible", new Variant.boolean(true));
                    break;
            }
            return b.end();
        }
    }
}
