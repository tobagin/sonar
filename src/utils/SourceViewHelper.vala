/*
 * Helper for configuring GtkSource.View syntax highlighting synced with Adw.StyleManager.
 */

using Gtk;
using Adw;
using GtkSource;

namespace Sonar {

    /**
     * Configures syntax language and light/dark scheme tracking for GtkSource.View widgets.
     */
    public class SourceViewHelper : GLib.Object {

        public static void configure(GtkSource.View view, string? language_id = "json") {
            var buffer = view.get_buffer() as GtkSource.Buffer;
            if (buffer == null) return;

            set_language(buffer, language_id);
            apply_theme(buffer);

            var style_mgr = Adw.StyleManager.get_default();
            style_mgr.notify["dark"].connect(() => {
                apply_theme(buffer);
            });
        }

        public static void set_language_for_content_type(GtkSource.View view, string? content_type, string body = "") {
            var buffer = view.get_buffer() as GtkSource.Buffer;
            if (buffer == null) return;

            string? lang_id = detect_language_id(content_type, body);
            set_language(buffer, lang_id);
        }

        public static void set_language_id(GtkSource.View view, string? language_id) {
            var buffer = view.get_buffer() as GtkSource.Buffer;
            if (buffer == null) return;
            set_language(buffer, language_id);
        }

        public static string? detect_language_id(string? content_type, string body = "") {
            string ct = (content_type ?? "").down();
            if (ct.contains("json") || body.strip().has_prefix("{") || body.strip().has_prefix("[")) {
                return "json";
            }
            if (ct.contains("html")) return "html";
            if (ct.contains("xml")) return "xml";
            if (ct.contains("javascript") || ct.contains("ecmascript")) return "js";
            return null;
        }

        private static void set_language(GtkSource.Buffer buffer, string? language_id) {
            if (language_id == null) {
                buffer.set_language(null);
                return;
            }
            var lm = GtkSource.LanguageManager.get_default();
            buffer.set_language(lm.get_language(language_id));
        }

        public static void apply_theme(GtkSource.Buffer buffer) {
            var style_mgr = Adw.StyleManager.get_default();
            var sm = GtkSource.StyleSchemeManager.get_default();

            string[] candidates = style_mgr.dark
                ? new string[] { "Adwaita-dark", "oblivion", "cobalt", "classic-dark" }
                : new string[] { "Adwaita", "classic", "kate", "tango" };

            foreach (var id in candidates) {
                var scheme = sm.get_scheme(id);
                if (scheme != null) {
                    buffer.set_style_scheme(scheme);
                    return;
                }
            }
        }
    }
}
