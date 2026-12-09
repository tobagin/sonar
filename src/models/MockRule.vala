/*
 * Conditional mock response rule model with delay, custom headers, and chaos sequence support.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Defines one conditional mock response rule evaluated in order by MockManager.
     */
    public class MockRule : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public bool enabled { get; set; default = true; }

        // Match criteria
        public string method_pattern { get; set; default = "ANY"; }
        public string path_pattern { get; set; default = "*"; }
        public bool path_is_regex { get; set; default = false; }
        public string header_name { get; set; default = ""; }
        public string header_value { get; set; default = ""; }
        public string json_field_path { get; set; default = ""; }
        public string json_field_value { get; set; default = ""; }

        // Normal response
        public int status_code { get; set; default = 200; }
        public string content_type { get; set; default = "application/json"; }
        public string body { get; set; default = "{\"status\":\"mocked\"}"; }
        public HashTable<string, string> response_headers { get; set; }

        // Timing & forwarding coexistence
        public int delay_ms { get; set; default = 0; }
        public int delay_jitter_ms { get; set; default = 0; }
        public bool allow_forwarding { get; set; default = false; }

        // Chaos / retry testing
        public int chaos_fail_count { get; set; default = 0; }
        public int chaos_status_code { get; set; default = 503; }
        public string chaos_body { get; set; default = "{\"error\":\"Simulated failure\"}"; }
        public int hit_count { get; set; default = 0; }

        public MockRule() {
            this.id = Uuid.string_random();
            this.name = "New Mock Rule";
            this.response_headers = new HashTable<string, string>(str_hash, str_equal);
        }

        public MockRule.with_name(string name) {
            this();
            this.name = name;
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();
            builder.set_member_name("id"); builder.add_string_value(this.id);
            builder.set_member_name("name"); builder.add_string_value(this.name);
            builder.set_member_name("enabled"); builder.add_boolean_value(this.enabled);
            builder.set_member_name("method_pattern"); builder.add_string_value(this.method_pattern);
            builder.set_member_name("path_pattern"); builder.add_string_value(this.path_pattern);
            builder.set_member_name("path_is_regex"); builder.add_boolean_value(this.path_is_regex);
            builder.set_member_name("header_name"); builder.add_string_value(this.header_name);
            builder.set_member_name("header_value"); builder.add_string_value(this.header_value);
            builder.set_member_name("json_field_path"); builder.add_string_value(this.json_field_path);
            builder.set_member_name("json_field_value"); builder.add_string_value(this.json_field_value);
            builder.set_member_name("status_code"); builder.add_int_value(this.status_code);
            builder.set_member_name("content_type"); builder.add_string_value(this.content_type);
            builder.set_member_name("body"); builder.add_string_value(this.body);
            builder.set_member_name("delay_ms"); builder.add_int_value(this.delay_ms);
            builder.set_member_name("delay_jitter_ms"); builder.add_int_value(this.delay_jitter_ms);
            builder.set_member_name("allow_forwarding"); builder.add_boolean_value(this.allow_forwarding);
            builder.set_member_name("chaos_fail_count"); builder.add_int_value(this.chaos_fail_count);
            builder.set_member_name("chaos_status_code"); builder.add_int_value(this.chaos_status_code);
            builder.set_member_name("chaos_body"); builder.add_string_value(this.chaos_body);

            builder.set_member_name("response_headers");
            builder.begin_object();
            this.response_headers.foreach((k, v) => {
                builder.set_member_name(k);
                builder.add_string_value(v);
            });
            builder.end_object();

            builder.end_object();
            return builder.get_root();
        }

        public static MockRule? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) return null;
            var obj = node.get_object();
            var rule = new MockRule();

            if (obj.has_member("id") && !obj.get_null_member("id")) rule.id = obj.get_string_member("id");
            if (obj.has_member("name") && !obj.get_null_member("name")) rule.name = obj.get_string_member("name");
            if (obj.has_member("enabled") && !obj.get_null_member("enabled")) rule.enabled = obj.get_boolean_member("enabled");
            if (obj.has_member("method_pattern") && !obj.get_null_member("method_pattern")) rule.method_pattern = obj.get_string_member("method_pattern");
            if (obj.has_member("path_pattern") && !obj.get_null_member("path_pattern")) rule.path_pattern = obj.get_string_member("path_pattern");
            if (obj.has_member("path_is_regex") && !obj.get_null_member("path_is_regex")) rule.path_is_regex = obj.get_boolean_member("path_is_regex");
            if (obj.has_member("header_name") && !obj.get_null_member("header_name")) rule.header_name = obj.get_string_member("header_name");
            if (obj.has_member("header_value") && !obj.get_null_member("header_value")) rule.header_value = obj.get_string_member("header_value");
            if (obj.has_member("json_field_path") && !obj.get_null_member("json_field_path")) rule.json_field_path = obj.get_string_member("json_field_path");
            if (obj.has_member("json_field_value") && !obj.get_null_member("json_field_value")) rule.json_field_value = obj.get_string_member("json_field_value");
            if (obj.has_member("status_code") && !obj.get_null_member("status_code")) rule.status_code = (int) obj.get_int_member("status_code");
            if (obj.has_member("content_type") && !obj.get_null_member("content_type")) rule.content_type = obj.get_string_member("content_type");
            if (obj.has_member("body") && !obj.get_null_member("body")) rule.body = obj.get_string_member("body");
            if (obj.has_member("delay_ms") && !obj.get_null_member("delay_ms")) rule.delay_ms = (int) obj.get_int_member("delay_ms");
            if (obj.has_member("delay_jitter_ms") && !obj.get_null_member("delay_jitter_ms")) rule.delay_jitter_ms = (int) obj.get_int_member("delay_jitter_ms");
            if (obj.has_member("allow_forwarding") && !obj.get_null_member("allow_forwarding")) rule.allow_forwarding = obj.get_boolean_member("allow_forwarding");
            if (obj.has_member("chaos_fail_count") && !obj.get_null_member("chaos_fail_count")) rule.chaos_fail_count = (int) obj.get_int_member("chaos_fail_count");
            if (obj.has_member("chaos_status_code") && !obj.get_null_member("chaos_status_code")) rule.chaos_status_code = (int) obj.get_int_member("chaos_status_code");
            if (obj.has_member("chaos_body") && !obj.get_null_member("chaos_body")) rule.chaos_body = obj.get_string_member("chaos_body");

            if (obj.has_member("response_headers") && obj.get_member("response_headers").get_node_type() == Json.NodeType.OBJECT) {
                obj.get_object_member("response_headers").foreach_member((o, k, mnode) => {
                    if (mnode.get_value_type() == typeof(string)) {
                        rule.response_headers.set(k, mnode.get_string());
                    }
                });
            }

            return rule;
        }
    }
}
