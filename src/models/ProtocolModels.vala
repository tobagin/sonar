/*
 * WebSocket frame and Server-Sent Events (SSE) models + SSE stream parser.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Directional WebSocket message frame captured by WebhookServer.
     */
    public class WebSocketFrame : GLib.Object {
        public DateTime timestamp { get; set; }
        public string direction { get; set; default = "IN"; } // "IN" or "OUT"
        public string opcode { get; set; default = "TEXT"; }  // "TEXT" or "BINARY"
        public string payload { get; set; default = ""; }

        public WebSocketFrame() {
            this.timestamp = new DateTime.now_local();
        }

        public WebSocketFrame.with_data(string direction, string opcode, string payload) {
            this();
            this.direction = direction;
            this.opcode = opcode;
            this.payload = payload;
        }

        public Json.Node to_json() {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("timestamp"); b.add_string_value(this.timestamp.format_iso8601());
            b.set_member_name("direction"); b.add_string_value(this.direction);
            b.set_member_name("opcode"); b.add_string_value(this.opcode);
            b.set_member_name("payload"); b.add_string_value(this.payload);
            b.end_object();
            return b.get_root();
        }

        public static WebSocketFrame? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) return null;
            var obj = node.get_object();
            var frame = new WebSocketFrame();
            if (obj.has_member("timestamp") && !obj.get_null_member("timestamp")) {
                var dt = new DateTime.from_iso8601(obj.get_string_member("timestamp"), null);
                if (dt != null) frame.timestamp = dt;
            }
            if (obj.has_member("direction") && !obj.get_null_member("direction")) frame.direction = obj.get_string_member("direction");
            if (obj.has_member("opcode") && !obj.get_null_member("opcode")) frame.opcode = obj.get_string_member("opcode");
            if (obj.has_member("payload") && !obj.get_null_member("payload")) frame.payload = obj.get_string_member("payload");
            return frame;
        }
    }

    /**
     * Parsed Server-Sent Event frame from a text/event-stream payload.
     */
    public class SseEvent : GLib.Object {
        public DateTime timestamp { get; set; }
        public string event_name { get; set; default = "message"; }
        public string event_id { get; set; default = ""; }
        public string data { get; set; default = ""; }

        public SseEvent() {
            this.timestamp = new DateTime.now_local();
        }

        public SseEvent.with_data(string event_name, string event_id, string data) {
            this();
            this.event_name = event_name.length > 0 ? event_name : "message";
            this.event_id = event_id;
            this.data = data;
        }

        public Json.Node to_json() {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("timestamp"); b.add_string_value(this.timestamp.format_iso8601());
            b.set_member_name("event_name"); b.add_string_value(this.event_name);
            b.set_member_name("event_id"); b.add_string_value(this.event_id);
            b.set_member_name("data"); b.add_string_value(this.data);
            b.end_object();
            return b.get_root();
        }

        public static SseEvent? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) return null;
            var obj = node.get_object();
            var ev = new SseEvent();
            if (obj.has_member("timestamp") && !obj.get_null_member("timestamp")) {
                var dt = new DateTime.from_iso8601(obj.get_string_member("timestamp"), null);
                if (dt != null) ev.timestamp = dt;
            }
            if (obj.has_member("event_name") && !obj.get_null_member("event_name")) ev.event_name = obj.get_string_member("event_name");
            if (obj.has_member("event_id") && !obj.get_null_member("event_id")) ev.event_id = obj.get_string_member("event_id");
            if (obj.has_member("data") && !obj.get_null_member("data")) ev.data = obj.get_string_member("data");
            return ev;
        }
    }

    /**
     * Parses raw text/event-stream text into structured SseEvent entries.
     */
    public class SseParser : GLib.Object {

        public static Gee.ArrayList<SseEvent> parse(string raw_stream, int max_events = 200) {
            var events = new Gee.ArrayList<SseEvent>();
            if (raw_stream.length == 0) return events;

            string normalized = raw_stream.replace("\r\n", "\n");
            string cur_event = "message";
            string cur_id = "";
            var cur_data = new StringBuilder();
            bool has_fields = false;

            foreach (var line in normalized.split("\n")) {
                if (line.length == 0) {
                    if (has_fields && cur_data.len > 0) {
                        events.add(new SseEvent.with_data(cur_event, cur_id, cur_data.str));
                        if (events.size >= max_events) break;
                    }
                    cur_event = "message";
                    cur_id = "";
                    cur_data.erase();
                    has_fields = false;
                    continue;
                }
                if (line.has_prefix(":")) continue;

                has_fields = true;
                if (line.has_prefix("event:")) {
                    cur_event = line.substring("event:".length).strip();
                } else if (line.has_prefix("id:")) {
                    cur_id = line.substring("id:".length).strip();
                } else if (line.has_prefix("data:")) {
                    string val = line.substring("data:".length);
                    if (val.has_prefix(" ")) val = val.substring(1);
                    if (cur_data.len > 0) cur_data.append_c('\n');
                    cur_data.append(val);
                }
            }

            if (has_fields && cur_data.len > 0 && events.size < max_events) {
                events.add(new SseEvent.with_data(cur_event, cur_id, cur_data.str));
            }
            return events;
        }
    }
}
