/*
 * Inspector tab showing downstream webhook forwarding targets, status codes, latencies, and snippets.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Renders WebhookRequest.forward_results inside RequestInspector.
     */
    public class ForwardingResultsTab : Gtk.Box {
        private Gtk.Stack stack;
        private ListBox list_box;

        public ForwardingResultsTab() {
            Object(orientation: Orientation.VERTICAL, spacing: 8);
            this.set_vexpand(true);
            this.set_hexpand(true);

            this.stack = new Gtk.Stack();
            this.stack.set_vexpand(true);
            this.stack.set_hexpand(true);

            var empty = new Adw.StatusPage();
            empty.set_icon_name("send-to-symbolic");
            empty.set_title(_("No Forwarding Results"));
            empty.set_description(_("Enable forwarding rules in Preferences to route webhooks locally and inspect downstream responses here."));
            this.stack.add_named(empty, "empty");

            var scrolled = new ScrolledWindow();
            scrolled.set_vexpand(true);
            this.list_box = new ListBox();
            this.list_box.set_selection_mode(SelectionMode.NONE);
            this.list_box.add_css_class("boxed-list");
            scrolled.set_child(this.list_box);
            this.stack.add_named(scrolled, "results");

            this.append(this.stack);
        }

        public void show_request(WebhookRequest? request) {
            Widget? child = this.list_box.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.list_box.remove(child);
                child = next;
            }

            if (request == null || request.forward_results.size == 0) {
                this.stack.set_visible_child_name("empty");
                return;
            }

            this.stack.set_visible_child_name("results");
            foreach (var res in request.forward_results) {
                var row = new Adw.ActionRow();
                string title_prefix = res.rule_name.length > 0 ? @"$(res.rule_name) · " : "";
                row.set_title(@"$title_prefix$(res.target_url)");
                row.set_subtitle_selectable(true);

                if (res.error != null) {
                    row.set_subtitle(@"Error: $(res.error)");
                } else if (res.response_preview.length > 0) {
                    row.set_subtitle(res.response_preview);
                } else {
                    row.set_subtitle(_("Completed with empty response body"));
                }

                var suffix_box = new Box(Orientation.HORIZONTAL, 6);
                suffix_box.set_valign(Align.CENTER);

                var status_lbl = new Label(
                    res.error != null ? "ERR" : @"HTTP $(res.status_code)"
                );
                status_lbl.add_css_class("tag");
                if (res.error != null || res.status_code >= 400) {
                    status_lbl.add_css_class("error");
                } else {
                    status_lbl.add_css_class("success");
                }
                suffix_box.append(status_lbl);

                var latency_lbl = new Label(@"$(res.latency_ms) ms");
                latency_lbl.add_css_class("dim-label");
                latency_lbl.add_css_class("caption");
                suffix_box.append(latency_lbl);

                row.add_suffix(suffix_box);
                this.list_box.append(row);
            }
        }
    }
}
