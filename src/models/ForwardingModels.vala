/*
 * Data models for path-based webhook forwarding rules and captured forwarding results.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Ordered path-matching forwarding rule mapping incoming webhook paths to target URLs.
     */
    public class ForwardRule : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string path_pattern { get; set; default = "*"; }
        public string target_url { get; set; default = ""; }
        public bool preserve_method { get; set; default = true; }
        public bool forward_headers { get; set; default = true; }
        public bool enabled { get; set; default = true; }

        public ForwardRule() {
            this.id = Uuid.string_random();
            this.name = "Forward Rule";
        }

        public ForwardRule.with_details(string name,
                                        string path_pattern,
                                        string target_url,
                                        bool preserve_method = true,
                                        bool forward_headers = true,
                                        bool enabled = true) {
            this();
            this.name = name;
            this.path_pattern = path_pattern.length > 0 ? path_pattern : "*";
            this.target_url = target_url;
            this.preserve_method = preserve_method;
            this.forward_headers = forward_headers;
            this.enabled = enabled;
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();
            builder.set_member_name("id");
            builder.add_string_value(this.id);
            builder.set_member_name("name");
            builder.add_string_value(this.name);
            builder.set_member_name("path_pattern");
            builder.add_string_value(this.path_pattern);
            builder.set_member_name("target_url");
            builder.add_string_value(this.target_url);
            builder.set_member_name("preserve_method");
            builder.add_boolean_value(this.preserve_method);
            builder.set_member_name("forward_headers");
            builder.add_boolean_value(this.forward_headers);
            builder.set_member_name("enabled");
            builder.add_boolean_value(this.enabled);
            builder.end_object();
            return builder.get_root();
        }

        public static ForwardRule? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object();
            var rule = new ForwardRule();

            if (obj.has_member("id") && !obj.get_null_member("id")) rule.id = obj.get_string_member("id");
            if (obj.has_member("name") && !obj.get_null_member("name")) rule.name = obj.get_string_member("name");
            if (obj.has_member("path_pattern") && !obj.get_null_member("path_pattern")) rule.path_pattern = obj.get_string_member("path_pattern");
            if (obj.has_member("target_url") && !obj.get_null_member("target_url")) rule.target_url = obj.get_string_member("target_url");
            if (obj.has_member("preserve_method") && !obj.get_null_member("preserve_method")) rule.preserve_method = obj.get_boolean_member("preserve_method");
            if (obj.has_member("forward_headers") && !obj.get_null_member("forward_headers")) rule.forward_headers = obj.get_boolean_member("forward_headers");
            if (obj.has_member("enabled") && !obj.get_null_member("enabled")) rule.enabled = obj.get_boolean_member("enabled");

            return rule;
        }
    }

    /**
     * Captured outcome of forwarding a webhook request to one downstream target URL.
     */
    public class ForwardResult : GLib.Object {
        public string rule_name { get; set; default = ""; }
        public string target_url { get; set; default = ""; }
        public uint status_code { get; set; default = 0; }
        public int64 latency_ms { get; set; default = 0; }
        public string response_preview { get; set; default = ""; }
        public string? error { get; set; default = null; }
        public DateTime timestamp { get; set; }

        public ForwardResult() {
            this.timestamp = new DateTime.now_local();
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();
            builder.set_member_name("rule_name");
            builder.add_string_value(this.rule_name);
            builder.set_member_name("target_url");
            builder.add_string_value(this.target_url);
            builder.set_member_name("status_code");
            builder.add_int_value((int64) this.status_code);
            builder.set_member_name("latency_ms");
            builder.add_int_value(this.latency_ms);
            builder.set_member_name("response_preview");
            builder.add_string_value(this.response_preview);
            if (this.error != null) {
                builder.set_member_name("error");
                builder.add_string_value(this.error);
            }
            builder.set_member_name("timestamp");
            builder.add_string_value(this.timestamp.format_iso8601());
            builder.end_object();
            return builder.get_root();
        }

        public static ForwardResult? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object();
            var res = new ForwardResult();

            if (obj.has_member("rule_name") && !obj.get_null_member("rule_name")) res.rule_name = obj.get_string_member("rule_name");
            if (obj.has_member("target_url") && !obj.get_null_member("target_url")) res.target_url = obj.get_string_member("target_url");
            if (obj.has_member("status_code") && !obj.get_null_member("status_code")) res.status_code = (uint) obj.get_int_member("status_code");
            if (obj.has_member("latency_ms") && !obj.get_null_member("latency_ms")) res.latency_ms = obj.get_int_member("latency_ms");
            if (obj.has_member("response_preview") && !obj.get_null_member("response_preview")) res.response_preview = obj.get_string_member("response_preview");
            if (obj.has_member("error") && !obj.get_null_member("error")) res.error = obj.get_string_member("error");
            if (obj.has_member("timestamp") && !obj.get_null_member("timestamp")) {
                var parsed = new DateTime.from_iso8601(obj.get_string_member("timestamp"), null);
                if (parsed != null) res.timestamp = parsed;
            }

            return res;
        }
    }
}
