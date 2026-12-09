/*
 * Template interpolation and JSON field extraction for mock rules.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Evaluates dotted JSON field paths and renders {{req.*}} mock templates.
     */
    public class MockTemplateEngine : GLib.Object {

        public static string? extract_json_field(string json_body, string dot_path) {
            if (json_body.strip().length == 0 || dot_path.strip().length == 0) {
                return null;
            }
            try {
                var parser = new Json.Parser();
                parser.load_from_data(json_body);
                Json.Node? current = parser.get_root();
                if (current == null) return null;

                foreach (var segment in dot_path.strip().split(".")) {
                    if (current == null) return null;
                    var ntype = current.get_node_type();
                    if (ntype == Json.NodeType.OBJECT) {
                        var obj = current.get_object();
                        if (!obj.has_member(segment)) return null;
                        current = obj.get_member(segment);
                    } else if (ntype == Json.NodeType.ARRAY) {
                        uint idx;
                        if (!uint.try_parse(segment, out idx)) return null;
                        var arr = current.get_array();
                        if (idx >= arr.get_length()) return null;
                        current = arr.get_element(idx);
                    } else {
                        return null;
                    }
                }

                return node_to_string(current);
            } catch (Error e) {
                return null;
            }
        }

        private static string? node_to_string(Json.Node? node) {
            if (node == null || node.get_node_type() == Json.NodeType.NULL) return null;
            var vtype = node.get_value_type();
            if (vtype == typeof(string)) return node.get_string();
            if (vtype == typeof(int64)) return node.get_int().to_string();
            if (vtype == typeof(double)) return node.get_double().to_string();
            if (vtype == typeof(bool)) return node.get_boolean() ? "true" : "false";
            return null;
        }

        public static string render(string template, WebhookRequest request) {
            if (!template.contains("{{")) {
                return template;
            }

            string result = TemplateVariables.expand(template);
            result = result.replace("{{req.method}}", request.method);
            result = result.replace("{{req.path}}", request.path);
            result = result.replace("{{req.id}}", request.id);

            result = replace_prefixed_tokens(result, "{{req.header.", (key) => {
                return lookup_header_ci(request.headers, key) ?? "";
            });
            result = replace_prefixed_tokens(result, "{{req.query.", (key) => {
                return request.query_params.lookup(key) ?? "";
            });
            result = replace_prefixed_tokens(result, "{{req.body.", (key) => {
                return extract_json_field(request.body, key) ?? "";
            });

            return result;
        }

        private delegate string TokenResolver(string key);

        private static string replace_prefixed_tokens(string source, string prefix, TokenResolver resolver) {
            string cur = source;
            int search_from = 0;
            while (true) {
                int start = cur.index_of(prefix, search_from);
                if (start < 0) break;
                int key_start = start + prefix.length;
                int end = cur.index_of("}}", key_start);
                if (end < 0) break;

                string key = cur.substring(key_start, end - key_start).strip();
                string val = resolver(key);
                cur = cur.substring(0, start) + val + cur.substring(end + 2);
                search_from = start + val.length;
            }
            return cur;
        }

        private static string? lookup_header_ci(HashTable<string, string> headers, string target) {
            string lower = target.down();
            string? found = null;
            headers.foreach((k, v) => {
                if (found == null && k.down() == lower) {
                    found = v;
                }
            });
            return found;
        }
    }
}
