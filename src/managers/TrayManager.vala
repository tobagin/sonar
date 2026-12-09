/*
 * Pure-GDBus StatusNotifierItem and com.canonical.dbusmenu system tray manager.
 */

using GLib;
using Gdk;

namespace Sonar {

    /**
     * Manages the system tray icon, dynamic context menu, and XDG Background Portal status.
     */
    public class TrayManager : GLib.Object {
        private const string SNI_PATH = "/StatusNotifierItem";
        private const string MENU_PATH = "/MenuBar";
        private const string WATCHER_BUS = "org.kde.StatusNotifierWatcher";
        private const string WATCHER_PATH = "/StatusNotifierWatcher";

        internal TunnelManager tunnel_manager;
        internal McpHttpServer mcp_server;
        private DBusConnection? conn = null;
        private SniItem? sni_obj = null;
        private TrayMenu? menu_obj = null;
        private uint sni_reg_id = 0;
        private uint menu_reg_id = 0;
        private uint watcher_watch_id = 0;

        internal bool window_visible = true;
        internal uint32 menu_revision = 1;
        internal Variant? cached_icon_pixmap = null;

        public signal void toggle_window_requested();
        public signal void toggle_tunnel_requested();
        public signal void copy_tunnel_url_requested();
        public signal void provider_selected(string provider_id);
        public signal void toggle_mcp_requested();
        public signal void copy_mcp_url_requested();
        public signal void preferences_requested();
        public signal void quit_requested();

        public TrayManager(TunnelManager tunnel_manager, McpHttpServer mcp_server) {
            this.tunnel_manager = tunnel_manager;
            this.mcp_server = mcp_server;
            this.cached_icon_pixmap = this._load_icon_pixmaps();

            this.tunnel_manager.status_changed.connect((st) => this.refresh());
            this.tunnel_manager.provider_changed.connect((pid) => this.refresh());
            this.mcp_server.status_changed.connect(() => this.refresh());
        }

        public void start(DBusConnection? connection) {
            if (connection == null || this.sni_reg_id != 0) {
                return;
            }
            this.conn = connection;
            this.sni_obj = new SniItem(this);
            this.menu_obj = new TrayMenu(this);

            try {
                this.sni_reg_id = this.conn.register_object(SNI_PATH, this.sni_obj);
                this.menu_reg_id = this.conn.register_object(MENU_PATH, this.menu_obj);
            } catch (Error e) {
                warning("Failed to export system tray D-Bus objects: %s", e.message);
                return;
            }

            this.watcher_watch_id = Bus.watch_name_on_connection(
                this.conn,
                WATCHER_BUS,
                BusNameWatcherFlags.NONE,
                () => this._register_with_watcher(),
                () => {}
            );
            this._update_portal_status();
        }

        public void stop() {
            if (this.watcher_watch_id != 0) {
                Bus.unwatch_name(this.watcher_watch_id);
                this.watcher_watch_id = 0;
            }
            if (this.conn != null) {
                if (this.sni_reg_id != 0) {
                    this.conn.unregister_object(this.sni_reg_id);
                    this.sni_reg_id = 0;
                }
                if (this.menu_reg_id != 0) {
                    this.conn.unregister_object(this.menu_reg_id);
                    this.menu_reg_id = 0;
                }
            }
            this.sni_obj = null;
            this.menu_obj = null;
            this.conn = null;
        }

        public void set_window_visible(bool visible) {
            if (this.window_visible == visible) {
                return;
            }
            this.window_visible = visible;
            this.refresh();
        }

        public void refresh() {
            this.menu_revision++;
            if (this.menu_obj != null) {
                this.menu_obj.layout_updated(this.menu_revision, 0);
            }
            if (this.sni_obj != null) {
                this.sni_obj.new_tool_tip();
                this.sni_obj.new_status(this.get_sni_status());
            }
            this._update_portal_status();
        }

        private void _register_with_watcher() {
            var c = this.conn;
            if (c == null) return;
            c.call.begin(
                WATCHER_BUS, WATCHER_PATH, WATCHER_BUS, "RegisterStatusNotifierItem",
                new Variant("(s)", SNI_PATH),
                null, DBusCallFlags.NONE, -1, null,
                (obj, res) => {
                    try {
                        c.call.end(res);
                    } catch (Error e) {
                        debug("StatusNotifierWatcher registration skipped: %s", e.message);
                    }
                }
            );
        }

        private void _update_portal_status() {
            var c = this.conn;
            if (c == null) return;
            var opts = new VariantBuilder(new VariantType("a{sv}"));
            opts.add("{sv}", "message", new Variant.string(this.build_status_summary()));
            c.call.begin(
                "org.freedesktop.portal.Desktop",
                "/org/freedesktop/portal/desktop",
                "org.freedesktop.portal.Background",
                "SetStatus",
                new Variant("(a{sv})", opts),
                null, DBusCallFlags.NONE, -1, null,
                (obj, res) => {
                    try {
                        c.call.end(res);
                    } catch (Error e) {
                        // Portal background status is optional outside GNOME Shell.
                    }
                }
            );
        }

        internal string get_sni_status() {
            return "Active";
        }

        internal string build_status_summary() {
            var prov = this.tunnel_manager.get_active_provider();
            var tst = this.tunnel_manager.get_status();
            string tunnel_part = tst.active
                ? @"Tunnel: $(prov.get_display_name())"
                : _("Tunnel: Stopped");
            string mcp_part = this.mcp_server.is_running
                ? @"MCP: Running (:$(this.mcp_server.port))"
                : _("MCP: Stopped");
            return @"$tunnel_part · $mcp_part";
        }

        internal string get_tunnel_toggle_label() {
            bool is_local = this.tunnel_manager.get_active_provider_id() == "local";
            if (this.tunnel_manager.get_status().active) {
                return is_local ? _("Stop Endpoint") : _("Stop Tunnel");
            }
            return is_local ? _("Start Endpoint") : _("Start Tunnel");
        }

        internal bool is_tunnel_url_copyable() {
            var tst = this.tunnel_manager.get_status();
            return tst.active && tst.public_url != null && tst.public_url.length > 0;
        }

        internal void dispatch_menu_click(int32 id) {
            Idle.add(() => {
                if (id >= TrayMenu.PROVIDER_ID_BASE) {
                    if (!this.tunnel_manager.is_active()) {
                        var providers = this.tunnel_manager.get_all_providers();
                        int idx = id - TrayMenu.PROVIDER_ID_BASE;
                        if (idx >= 0 && idx < providers.size) {
                            provider_selected(providers.get(idx).get_provider_id());
                        }
                    }
                    return Source.REMOVE;
                }
                switch (id) {
                    case 1: toggle_window_requested(); break;
                    case 4: toggle_tunnel_requested(); break;
                    case 5: copy_tunnel_url_requested(); break;
                    case 8: toggle_mcp_requested(); break;
                    case 9: copy_mcp_url_requested(); break;
                    case 11: preferences_requested(); break;
                    case 12: quit_requested(); break;
                }
                return Source.REMOVE;
            });
        }

        private Variant _load_icon_pixmaps() {
            var builder = new VariantBuilder(new VariantType("a(iiay)"));
            string? path = _find_tray_icon_path();
            if (path != null) {
                int[] sizes = { 32, 64 };
                foreach (int size in sizes) {
                    try {
                        var pix = new Gdk.Pixbuf.from_file_at_scale(path, size, size, true);
                        uint8[] argb = _pixbuf_to_argb32(pix);
                        int w = pix.get_width();
                        int h = pix.get_height();
                        builder.open(new VariantType("(iiay)"));
                        builder.add("i", w);
                        builder.add("i", h);
                        builder.open(new VariantType("ay"));
                        foreach (uint8 b in argb) {
                            builder.add("y", b);
                        }
                        builder.close();
                        builder.close();
                    } catch (Error e) {
                        debug("Failed loading tray icon size %d: %s", size, e.message);
                    }
                }
            }
            return builder.end();
        }

        private static uint8[] _pixbuf_to_argb32(Gdk.Pixbuf pix) {
            int w = pix.get_width();
            int h = pix.get_height();
            int stride = pix.get_rowstride();
            int ch = pix.get_n_channels();
            bool has_alpha = pix.get_has_alpha();
            unowned uint8[] pixels = pix.get_pixels();

            var argb = new uint8[w * h * 4];
            int dst = 0;
            for (int y = 0; y < h; y++) {
                int row = y * stride;
                for (int x = 0; x < w; x++) {
                    int src = row + x * ch;
                    argb[dst++] = has_alpha ? pixels[src + 3] : 255;
                    argb[dst++] = pixels[src];
                    argb[dst++] = pixels[src + 1];
                    argb[dst++] = pixels[src + 2];
                }
            }
            return argb;
        }

        private static string? _find_tray_icon_path() {
            string sym = @"$(Config.APP_ID)-symbolic.svg";
            string app = @"$(Config.APP_ID).svg";
            string[] candidates = {
                Path.build_filename("/app/share/icons/hicolor/symbolic/apps", sym),
                Path.build_filename("/usr/share/icons/hicolor/symbolic/apps", sym),
                Path.build_filename(Environment.get_current_dir(), "data/icons/hicolor/scalable/apps", "io.github.tobagin.sonar.symbolic.svg"),
                Path.build_filename("/app/share/icons/hicolor/scalable/apps", app),
                Path.build_filename("/usr/share/icons/hicolor/scalable/apps", app),
                Path.build_filename(Environment.get_current_dir(), "data/icons/hicolor/scalable/apps", app)
            };
            foreach (string c in candidates) {
                if (FileUtils.test(c, FileTest.EXISTS)) {
                    return c;
                }
            }
            return null;
        }
    }

    [DBus (name = "org.kde.StatusNotifierItem")]
    private class SniItem : GLib.Object {
        private unowned TrayManager owner;

        public SniItem(TrayManager owner) {
            this.owner = owner;
        }

        public string category { owned get { return "ApplicationStatus"; } }
        public string id { owned get { return "sonar"; } }
        public string title { owned get { return Config.APP_ID.contains("Devel") ? "Sonar (Development)" : "Sonar"; } }
        public string status { owned get { return this.owner.get_sni_status(); } }
        public uint32 window_id { get { return 0; } }
        public string icon_name { owned get { return @"$(Config.APP_ID)-symbolic"; } }
        public string icon_theme_path { owned get { return ""; } }
        public string overlay_icon_name { owned get { return ""; } }
        public string attention_icon_name { owned get { return ""; } }
        public string attention_movie_name { owned get { return ""; } }
        public bool item_is_menu { get { return false; } }
        public ObjectPath menu { owned get { return new ObjectPath("/MenuBar"); } }

        [DBus (signature = "a(iiay)")]
        public Variant icon_pixmap {
            owned get {
                return this.owner.cached_icon_pixmap ?? new VariantBuilder(new VariantType("a(iiay)")).end();
            }
        }

        [DBus (signature = "a(iiay)")]
        public Variant overlay_icon_pixmap {
            owned get {
                return new VariantBuilder(new VariantType("a(iiay)")).end();
            }
        }

        [DBus (signature = "a(iiay)")]
        public Variant attention_icon_pixmap {
            owned get {
                return new VariantBuilder(new VariantType("a(iiay)")).end();
            }
        }

        [DBus (signature = "(sa(iiay)ss)")]
        public Variant tool_tip {
            owned get {
                var empty_pix = new VariantBuilder(new VariantType("a(iiay)")).end();
                return new Variant.tuple({
                    new Variant.string(@"$(Config.APP_ID)-symbolic"),
                    empty_pix,
                    new Variant.string("Sonar"),
                    new Variant.string(this.owner.build_status_summary())
                });
            }
        }

        public void context_menu(int x, int y) throws Error {}
        public void secondary_activate(int x, int y) throws Error { this.activate(x, y); }
        public void scroll(int delta, string orientation) throws Error {}

        public void activate(int x, int y) throws Error {
            Idle.add(() => {
                this.owner.toggle_window_requested();
                return Source.REMOVE;
            });
        }

        public signal void new_tool_tip();
        public signal void new_status(string status);
    }
}
