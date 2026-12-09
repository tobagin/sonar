/*
 * Core data models for the Sonar webhook inspector application.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Model representing a received webhook request.
     */
    public class WebhookRequest : GLib.Object {
        public string id { get; set; }
        public DateTime timestamp { get; set; }
        public string method { get; set; }
        public string path { get; set; }
        public HashTable<string, string> headers { get; set; }
        public string body { get; set; }
        public HashTable<string, string> query_params { get; set; }
        public string? content_type { get; set; }
        public int64 content_length { get; set; default = -1; }
        public bool is_starred { get; set; default = false; }
        public string signature_status { get; set; default = "none"; }
        public string? signature_profile_name { get; set; default = null; }
        public string? provider { get; set; default = null; }
        public string? event_type { get; set; default = null; }
        public string protocol { get; set; default = "HTTP"; }
        public string? collection_id { get; set; default = null; }
        public Gee.ArrayList<string> tags { get; set; }
        public Gee.ArrayList<ForwardResult> forward_results { get; set; }
        public Gee.ArrayList<WebSocketFrame> ws_frames { get; set; }
        public Gee.ArrayList<SseEvent> sse_events { get; set; }

        // Cache for formatted body (performance optimization)
        private string? _cached_formatted_body = null;

        public WebhookRequest() {
            this.id = Uuid.string_random();
            this.timestamp = new DateTime.now_local();
            this.method = "GET";
            this.path = "/";
            this.body = "";
            this.headers = new HashTable<string, string>(str_hash, str_equal);
            this.query_params = new HashTable<string, string>(str_hash, str_equal);
            this.tags = new Gee.ArrayList<string>();
            this.forward_results = new Gee.ArrayList<ForwardResult>();
            this.ws_frames = new Gee.ArrayList<WebSocketFrame>();
            this.sse_events = new Gee.ArrayList<SseEvent>();
        }

        public WebhookRequest.full(string method, string path,
                                 HashTable<string, string> headers,
                                 string body,
                                 HashTable<string, string> query_params,
                                 string? content_type = null,
                                 int64 content_length = -1) {
            this.id = Uuid.string_random();
            this.timestamp = new DateTime.now_local();
            this.method = method;
            this.path = path;
            this.headers = headers;
            this.body = body;
            this.query_params = query_params;
            this.content_type = content_type;
            this.content_length = content_length;
            this.tags = new Gee.ArrayList<string>();
            this.forward_results = new Gee.ArrayList<ForwardResult>();
            this.ws_frames = new Gee.ArrayList<WebSocketFrame>();
            this.sse_events = new Gee.ArrayList<SseEvent>();
        }

        public string to_string() {
            return @"$(method) $(path) at $(timestamp.format("%H:%M:%S"))";
        }

        public string get_formatted_body() {
            if (_cached_formatted_body != null) {
                return _cached_formatted_body;
            }

            if (body.length == 0) {
                _cached_formatted_body = "";
                return "";
            }

            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var root = parser.get_root();
                if (root == null) {
                    _cached_formatted_body = body;
                    return body;
                }
                var gen = new Json.Generator();
                gen.set_root(root);
                gen.pretty = true;
                gen.indent = 2;
                _cached_formatted_body = gen.to_data(null);
                return _cached_formatted_body;
            } catch (Error e) {
                _cached_formatted_body = body;
                return body;
            }
        }

        public string get_formatted_headers() {
            var builder = new StringBuilder();
            headers.foreach((key, value) => {
                if (builder.len > 0) {
                    builder.append("\n");
                }
                builder.append(@"$(key): $(value)");
            });
            return builder.str;
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();

            builder.set_member_name("id");
            builder.add_string_value(id);

            builder.set_member_name("timestamp");
            builder.add_string_value(timestamp.format_iso8601());

            builder.set_member_name("method");
            builder.add_string_value(method);

            builder.set_member_name("path");
            builder.add_string_value(path);

            builder.set_member_name("body");
            builder.add_string_value(body);

            if (content_type != null) {
                builder.set_member_name("content_type");
                builder.add_string_value(content_type);
            }

            if (content_length >= 0) {
                builder.set_member_name("content_length");
                builder.add_int_value(content_length);
            }

            builder.set_member_name("is_starred");
            builder.add_boolean_value(is_starred);

            builder.set_member_name("signature_status");
            builder.add_string_value(signature_status);

            if (signature_profile_name != null) {
                builder.set_member_name("signature_profile_name");
                builder.add_string_value(signature_profile_name);
            }

            if (provider != null) {
                builder.set_member_name("provider");
                builder.add_string_value(provider);
            }

            if (event_type != null) {
                builder.set_member_name("event_type");
                builder.add_string_value(event_type);
            }

            builder.set_member_name("protocol");
            builder.add_string_value(protocol);

            if (collection_id != null) {
                builder.set_member_name("collection_id");
                builder.add_string_value(collection_id);
            }

            if (tags.size > 0) {
                builder.set_member_name("tags");
                builder.begin_array();
                foreach (var t in tags) builder.add_string_value(t);
                builder.end_array();
            }

            builder.set_member_name("headers");
            builder.begin_object();
            headers.foreach((key, value) => {
                builder.set_member_name(key);
                builder.add_string_value(value);
            });
            builder.end_object();

            builder.set_member_name("query_params");
            builder.begin_object();
            query_params.foreach((key, value) => {
                builder.set_member_name(key);
                builder.add_string_value(value);
            });
            builder.end_object();

            if (forward_results.size > 0) {
                builder.set_member_name("forward_results");
                builder.begin_array();
                foreach (var res in forward_results) {
                    builder.add_value(res.to_json());
                }
                builder.end_array();
            }

            if (ws_frames.size > 0) {
                builder.set_member_name("ws_frames");
                builder.begin_array();
                foreach (var frame in ws_frames) builder.add_value(frame.to_json());
                builder.end_array();
            }

            if (sse_events.size > 0) {
                builder.set_member_name("sse_events");
                builder.begin_array();
                foreach (var ev in sse_events) builder.add_value(ev.to_json());
                builder.end_array();
            }

            builder.end_object();
            return builder.get_root();
        }

        public static WebhookRequest? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }

            var obj = node.get_object();
            var request = new WebhookRequest();

            if (obj.has_member("id") && !obj.get_null_member("id")) {
                request.id = obj.get_string_member("id");
            }

            if (obj.has_member("timestamp") && !obj.get_null_member("timestamp")) {
                var timestamp_str = obj.get_string_member("timestamp");
                var parsed = new DateTime.from_iso8601(timestamp_str, null);
                if (parsed != null) {
                    request.timestamp = parsed;
                }
            }

            if (obj.has_member("method") && !obj.get_null_member("method")) {
                request.method = obj.get_string_member("method");
            } else {
                request.method = "UNKNOWN";
            }

            if (obj.has_member("path") && !obj.get_null_member("path")) {
                request.path = obj.get_string_member("path");
            }

            if (obj.has_member("body") && !obj.get_null_member("body")) {
                request.body = obj.get_string_member("body");
            } else {
                request.body = "";
            }

            if (obj.has_member("content_type") && !obj.get_null_member("content_type")) {
                request.content_type = obj.get_string_member("content_type");
            }

            if (obj.has_member("content_length") && !obj.get_null_member("content_length")) {
                request.content_length = obj.get_int_member("content_length");
            }

            if (obj.has_member("is_starred") && !obj.get_null_member("is_starred")) {
                request.is_starred = obj.get_boolean_member("is_starred");
            }

            if (obj.has_member("signature_status") && !obj.get_null_member("signature_status")) {
                request.signature_status = obj.get_string_member("signature_status");
            }

            if (obj.has_member("signature_profile_name") && !obj.get_null_member("signature_profile_name")) {
                request.signature_profile_name = obj.get_string_member("signature_profile_name");
            }

            if (obj.has_member("provider") && !obj.get_null_member("provider")) {
                request.provider = obj.get_string_member("provider");
            }

            if (obj.has_member("event_type") && !obj.get_null_member("event_type")) {
                request.event_type = obj.get_string_member("event_type");
            }

            if (obj.has_member("protocol") && !obj.get_null_member("protocol")) {
                request.protocol = obj.get_string_member("protocol");
            }

            if (obj.has_member("collection_id") && !obj.get_null_member("collection_id")) {
                request.collection_id = obj.get_string_member("collection_id");
            }

            if (obj.has_member("tags") && obj.get_member("tags").get_node_type() == Json.NodeType.ARRAY) {
                obj.get_array_member("tags").foreach_element((arr, idx, elem) => {
                    if (elem.get_value_type() == typeof(string)) request.tags.add(elem.get_string());
                });
            }

            if (obj.has_member("headers") && obj.get_member("headers").get_node_type() == Json.NodeType.OBJECT) {
                var headers_obj = obj.get_object_member("headers");
                headers_obj.foreach_member((o, name, member_node) => {
                    if (member_node.get_value_type() == typeof(string)) {
                        request.headers.set(name, member_node.get_string());
                    }
                });
            }

            if (obj.has_member("query_params") && obj.get_member("query_params").get_node_type() == Json.NodeType.OBJECT) {
                var params_obj = obj.get_object_member("query_params");
                params_obj.foreach_member((o, name, member_node) => {
                    if (member_node.get_value_type() == typeof(string)) {
                        request.query_params.set(name, member_node.get_string());
                    }
                });
            }

            if (obj.has_member("forward_results") && obj.get_member("forward_results").get_node_type() == Json.NodeType.ARRAY) {
                obj.get_array_member("forward_results").foreach_element((arr, idx, elem) => {
                    var res = ForwardResult.from_json(elem);
                    if (res != null) {
                        request.forward_results.add(res);
                    }
                });
            }

            if (obj.has_member("ws_frames") && obj.get_member("ws_frames").get_node_type() == Json.NodeType.ARRAY) {
                obj.get_array_member("ws_frames").foreach_element((arr, idx, elem) => {
                    var f = WebSocketFrame.from_json(elem);
                    if (f != null) request.ws_frames.add(f);
                });
            }

            if (obj.has_member("sse_events") && obj.get_member("sse_events").get_node_type() == Json.NodeType.ARRAY) {
                obj.get_array_member("sse_events").foreach_element((arr, idx, elem) => {
                    var ev = SseEvent.from_json(elem);
                    if (ev != null) request.sse_events.add(ev);
                });
            }

            return request;
        }
    }

    /**
     * Model representing the current tunnel status.
     */
    public class TunnelStatus : GLib.Object {
        public bool active { get; set; default = false; }
        public string? public_url { get; set; default = null; }
        public DateTime? start_time { get; set; default = null; }
        public string? error { get; set; default = null; }
        public string provider_id { get; set; default = ""; }
        public Gee.ArrayList<string> extra_urls { get; set; }

        public TunnelStatus() {
            this.extra_urls = new Gee.ArrayList<string>();
        }

        public TunnelStatus.with_url(string public_url, string provider_id = "") {
            this.active = true;
            this.public_url = public_url;
            this.start_time = new DateTime.now_local();
            this.error = null;
            this.provider_id = provider_id;
            this.extra_urls = new Gee.ArrayList<string>();
        }

        public TunnelStatus.with_error(string error, string provider_id = "") {
            this.active = false;
            this.public_url = null;
            this.start_time = null;
            this.error = error;
            this.provider_id = provider_id;
            this.extra_urls = new Gee.ArrayList<string>();
        }

        public string to_string() {
            if (active && public_url != null) {
                return @"Active: $(public_url)";
            } else if (error != null) {
                return @"Error: $(error)";
            }
            return "Inactive";
        }
    }
}
