/*
 * Helper to construct and present the Sonar About dialog.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Builds and presents the Adw.AboutDialog with current release notes,
     * developer/contributor credits, and v3.0.0 acknowledgements.
     */
    public class AboutDialogHelper : GLib.Object {

        /**
         * Creates and presents the About dialog relative to the given parent window.
         */
        public static void present(Gtk.Window parent) {
            string[] developers = { "Thiago Fernandes" };
            string[] designers = { "Thiago Fernandes" };
            string[] artists = { "Thiago Fernandes", "@oiimrosabel" };

            string app_name = "Sonar";
            string comments = "A modern, native GTK4/LibAdwaita webhook inspector for capturing and debugging HTTP requests with comprehensive logging and tunnel management capabilities";

            if (Config.APP_ID.contains("Devel")) {
                app_name = "Sonar (Development)";
                comments = "A modern, native GTK4/LibAdwaita webhook inspector for capturing and debugging HTTP requests with comprehensive logging and tunnel management capabilities (Development Version)";
            }

            string release_notes = _generate_release_notes();

            var about = new Adw.AboutDialog() {
                application_name = app_name,
                application_icon = Config.APP_ID,
                developer_name = "Thiago Fernandes",
                version = Config.VERSION,
                developers = developers,
                designers = designers,
                artists = artists,
                license_type = Gtk.License.GPL_3_0,
                website = "https://tobagin.github.io/apps/sonar",
                issue_url = "https://github.com/tobagin/sonar/issues",
                support_url = "https://github.com/tobagin/sonar/discussions",
                comments = comments,
                release_notes = release_notes
            };

            _load_metainfo_release_notes(about);

            about.set_copyright("© 2025–2026 Thiago Fernandes");

            about.add_acknowledgement_section(
                _("Tunnel Providers"),
                {
                    "Cloudflare (cloudflared) https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/",
                    "ngrok https://ngrok.com",
                    "Tailscale https://tailscale.com"
                }
            );

            about.add_acknowledgement_section(
                _("Libraries & Technologies"),
                {
                    "The GNOME Project https://www.gnome.org",
                    "GTK4 https://www.gtk.org",
                    "Libadwaita https://gnome.pages.gitlab.gnome.org/libadwaita/",
                    "GtkSourceView https://gitlab.gnome.org/GNOME/gtksourceview",
                    "Vala https://vala.dev",
                    "Blueprint Compiler https://jwestman.pages.gitlab.gnome.org/blueprint-compiler/",
                    "libsoup https://libsoup.org",
                    "libsecret https://gitlab.gnome.org/GNOME/libsecret",
                    "JSON-GLib https://gitlab.gnome.org/GNOME/json-glib",
                    "Libgee https://gitlab.gnome.org/GNOME/libgee"
                }
            );

            about.set_translator_credits("Thiago Fernandes\nJohn Peter Sa https://github.com/johnpetersa19");
            about.add_link("Source", "https://github.com/tobagin/sonar");

            about.present(parent);
        }

        private static string _generate_release_notes() {
            var notes = new StringBuilder();
            notes.append("""<p><b>What's New in Version %s</b></p>""".printf(Config.VERSION));
            notes.append("<ul>");
            notes.append("<li><b>Workbench Inspector:</b> Adaptive split view with syntax highlighting, JSON tree, JWT/form decoder, editable replay, and schema/codegen</li>");
            notes.append("<li><b>Pluggable Tunnels:</b> Cloudflare, ngrok domains/profiles, Tailscale Funnel, and Local/LAN mode</li>");
            notes.append("<li><b>Mock &amp; Chaos Rules:</b> Ordered rule matching, dynamic templates, async delays, and retry chaos counters</li>");
            notes.append("<li><b>Local MCP &amp; Tray:</b> Built-in localhost HTTP MCP server, system tray background mode, privacy redaction, collections/tags, WebSocket/SSE capture, and Light/Dark themes</li>");
            notes.append("</ul>");
            return notes.str;
        }

        private static void _load_metainfo_release_notes(Adw.AboutDialog about) {
            try {
                string[] possible_paths = {
                    Path.build_filename("/app/share/metainfo", @"$(Config.APP_ID).metainfo.xml"),
                    Path.build_filename("/usr/share/metainfo", @"$(Config.APP_ID).metainfo.xml"),
                    Path.build_filename(Environment.get_user_data_dir(), "metainfo", @"$(Config.APP_ID).metainfo.xml")
                };

                foreach (string metainfo_path in possible_paths) {
                    var file = File.new_for_path(metainfo_path);

                    if (file.query_exists()) {
                        uint8[] contents;
                        file.load_contents(null, out contents, null);
                        string xml_content = (string) contents;

                        var parser = new Regex(
                            "<release version=\"%s\"[^>]*>(.*?)</release>".printf(Regex.escape_string(Config.VERSION)),
                            RegexCompileFlags.DOTALL | RegexCompileFlags.MULTILINE
                        );
                        MatchInfo match_info;

                        if (parser.match(xml_content, 0, out match_info)) {
                            string release_section = match_info.fetch(1);

                            var desc_parser = new Regex(
                                "<description>(.*?)</description>",
                                RegexCompileFlags.DOTALL | RegexCompileFlags.MULTILINE
                            );
                            MatchInfo desc_match;

                            if (desc_parser.match(release_section, 0, out desc_match)) {
                                string metainfo_notes = desc_match.fetch(1).strip();
                                about.set_release_notes(metainfo_notes);
                                about.set_release_notes_version(Config.VERSION);
                            }
                        }
                        break;
                    }
                }
            } catch (Error e) {
                // Fallback to generated release notes if metainfo is unavailable
                warning("Could not load release notes from metainfo: %s", e.message);
            }
        }
    }
}
