/*
 * Chronological WebSocket frames and Server-Sent Events (SSE) timeline inspector tab.
 */

using Gtk;
using Adw;
using GLib;

namespace Sonar {

    /**
     * Displays captured WebSocket frames or parsed SSE events in chronological order.
     */
    public class ProtocolStreamTab : Gtk.Box {
        private Gtk.Stack stack;
        private ListBox list_box;
        private Label summary_label;

        public ProtocolStreamTab() {
            Object(orientation: Orientation.VERTICAL, spacing: 8);
            this.set_vexpand(true);
            this.set_hexpand(true);

            this.stack = new Gtk.Stack();
            this.stack.set_vexpand(true);
            this.stack.set_hexpand(true);

            var empty = new Adw.StatusPage();
            empty.set_icon_name("network-transmit-receive-symbolic");
            empty.set_title(_("No Stream Frames"));
            empty.set_description(_("Connect a WebSocket client to /ws or send a text/event-stream SSE payload to inspect live frames here."));
            this.stack.add_named(empty, "empty");

            var stream_box = new Box(Orientation.VERTICAL, 8);
            this.summary_label = new Label("");
            this.summary_label.set_xalign(0);
            this.summary_label.add_css_class("caption");
            this.summary_label.add_css_class("dim-label");
            stream_box.append(this.summary_label);

            var scrolled = new ScrolledWindow();
            scrolled.set_vexpand(true);
            this.list_box = new ListBox();
            this.list_box.set_selection_mode(SelectionMode.NONE);
            this.list_box.add_css_class("boxed-list");
            scrolled.set_child(this.list_box);
            stream_box.append(scrolled);

            this.stack.add_named(stream_box, "stream");
            this.append(this.stack);
        }

        public void show_request(WebhookRequest? request) {
            Widget? child = this.list_box.get_first_child();
            while (child != null) {
                var next = child.get_next_sibling();
                this.list_box.remove(child);
                child = next;
            }

            if (request == null) {
                this.stack.set_visible_child_name("empty");
                return;
            }

            if (request.ws_frames.size > 0) {
                this.stack.set_visible_child_name("stream");
                this.summary_label.set_text(@"WebSocket · $(request.ws_frames.size) frame(s)");
                foreach (var frame in request.ws_frames) {
                    var row = new Adw.ActionRow();
                    row.set_title(frame.payload.length > 0 ? frame.payload : _("<empty frame>"));
                    row.set_title_selectable(true);
                    row.set_subtitle(@"$(frame.timestamp.format("%H:%M:%S")) · $(frame.opcode)");

                    var dir_lbl = new Label(frame.direction);
                    dir_lbl.add_css_class("tag");
                    dir_lbl.add_css_class(frame.direction == "IN" ? "accent" : "success");
                    dir_lbl.set_valign(Align.CENTER);
                    row.add_suffix(dir_lbl);
                    this.list_box.append(row);
                }
                return;
            }

            if (request.sse_events.size > 0) {
                this.stack.set_visible_child_name("stream");
                this.summary_label.set_text(@"Server-Sent Events · $(request.sse_events.size) event(s)");
                foreach (var ev in request.sse_events) {
                    var row = new Adw.ActionRow();
                    row.set_title(ev.data);
                    row.set_title_selectable(true);
                    string id_part = ev.event_id.length > 0 ? @" · id: $(ev.event_id)" : "";
                    row.set_subtitle(@"$(ev.timestamp.format("%H:%M:%S"))$id_part");

                    var name_lbl = new Label(ev.event_name);
                    name_lbl.add_css_class("tag");
                    name_lbl.add_css_class("warning");
                    name_lbl.set_valign(Align.CENTER);
                    row.add_suffix(name_lbl);
                    this.list_box.append(row);
                }
                return;
            }

            this.stack.set_visible_child_name("empty");
        }
    }
}
