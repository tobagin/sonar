/*
 * Live Light/Dark/System theme synchronization via Adw.StyleManager.
 */

using Adw;
using GLib;

namespace Sonar {

    /**
     * Applies and binds GSettings color-scheme to Adw.StyleManager.
     */
    public class ThemeManager : GLib.Object {

        public static void apply_color_scheme(string scheme) {
            var style_mgr = Adw.StyleManager.get_default();
            switch (scheme.down().strip()) {
                case "light":
                    style_mgr.set_color_scheme(Adw.ColorScheme.FORCE_LIGHT);
                    break;
                case "dark":
                    style_mgr.set_color_scheme(Adw.ColorScheme.FORCE_DARK);
                    break;
                case "system":
                default:
                    style_mgr.set_color_scheme(Adw.ColorScheme.DEFAULT);
                    break;
            }
        }

        public static void bind_settings(GLib.Settings? settings) {
            if (settings == null) return;
            apply_color_scheme(settings.get_string("color-scheme"));
            settings.changed["color-scheme"].connect(() => {
                apply_color_scheme(settings.get_string("color-scheme"));
            });
        }
    }
}
