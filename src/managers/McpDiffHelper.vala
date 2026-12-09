/*
 * Request comparison helper (meta, headers, query parameters, and structural JSON diff) for MCP.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Compares two captured WebhookRequest instances with optional redaction.
     */
    public class McpDiffHelper : GLib.Object {

        internal static Json.Node diff_requests(
            WebhookRequest? raw_a, string id_a,
            WebhookRequest? raw_b, string id_b,
            bool redact
        ) {
            if (raw_a == null) return McpToolsHelper.tool_text_result(@"Request '$id_a' not found", true);
            if (raw_b == null) return McpToolsHelper.tool_text_result(@"Request '$id_b' not found", true);

            var a = redact ? PrivacyRedactor.redact_request(raw_a) : raw_a;
            var b = redact ? PrivacyRedactor.redact_request(raw_b) : raw_b;

            var root = new Json.Object();
            root.set_string_member("id_a", a.id);
            root.set_string_member("id_b", b.id);
            root.set_boolean_member("redacted", redact);

            var meta = new Json.Object();
            _add_meta_diff(meta, "method", a.method, b.method);
            _add_meta_diff(meta, "path", a.path, b.path);
            _add_meta_diff(meta, "content_type", a.content_type ?? "", b.content_type ?? "");
            _add_meta_diff(meta, "provider", a.provider ?? "", b.provider ?? "");
            _add_meta_diff(meta, "event_type", a.event_type ?? "", b.event_type ?? "");
            root.set_object_member("meta", meta);

            root.set_object_member("headers", _diff_string_maps(a.headers, b.headers));
            root.set_object_member("query_params", _diff_string_maps(a.query_params, b.query_params));
            root.set_object_member("body", _diff_bodies(a.body, b.body));

            var n = new Json.Node(Json.NodeType.OBJECT);
            n.set_object(root);
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(n, true), false);
        }

        private static void _add_meta_diff(Json.Object meta, string key, string val_a, string val_b) {
            if (val_a == val_b) return;
            var entry = new Json.Object();
            entry.set_string_member("from", val_a);
            entry.set_string_member("to", val_b);
            meta.set_object_member(key, entry);
        }

        private static Json.Object _diff_string_maps(HashTable<string, string> map_a, HashTable<string, string> map_b) {
            var a_lower = new HashTable<string, string>(str_hash, str_equal);
            var a_names = new HashTable<string, string>(str_hash, str_equal);
            var b_lower = new HashTable<string, string>(str_hash, str_equal);
            var b_names = new HashTable<string, string>(str_hash, str_equal);

            map_a.foreach((k, v) => { a_lower.set(k.down(), v); a_names.set(k.down(), k); });
            map_b.foreach((k, v) => { b_lower.set(k.down(), v); b_names.set(k.down(), k); });

            var added = new Json.Object();
            var removed = new Json.Object();
            var changed = new Json.Object();

            a_lower.foreach((lk, va) => {
                if (!b_lower.contains(lk)) {
                    removed.set_string_member(a_names.lookup(lk), va);
                } else {
                    string vb = b_lower.lookup(lk);
                    if (va != vb) {
                        var ch = new Json.Object();
                        ch.set_string_member("from", va);
                        ch.set_string_member("to", vb);
                        changed.set_object_member(b_names.lookup(lk), ch);
                    }
                }
            });
            b_lower.foreach((lk, vb) => {
                if (!a_lower.contains(lk)) {
                    added.set_string_member(b_names.lookup(lk), vb);
                }
            });

            var res = new Json.Object();
            res.set_object_member("added", added);
            res.set_object_member("removed", removed);
            res.set_object_member("changed", changed);
            return res;
        }

        private static Json.Object _diff_bodies(string body_a, string body_b) {
            var out_obj = new Json.Object();
            try {
                var pa = new Json.Parser();
                pa.load_from_data(body_a);
                var pb = new Json.Parser();
                pb.load_from_data(body_b);
                var ra = pa.get_root();
                var rb = pb.get_root();
                if (ra != null && rb != null) {
                    var changes = new Json.Array();
                    _diff_json_nodes("", ra, rb, changes);
                    out_obj.set_string_member("format", "json");
                    out_obj.set_boolean_member("equal", changes.get_length() == 0);
                    out_obj.set_array_member("changes", changes);
                    return out_obj;
                }
            } catch (Error e) {
            }
            out_obj.set_string_member("format", "text");
            out_obj.set_boolean_member("equal", body_a == body_b);
            out_obj.set_int_member("length_a", body_a.length);
            out_obj.set_int_member("length_b", body_b.length);
            return out_obj;
        }

        private static void _diff_json_nodes(string path, Json.Node a, Json.Node b, Json.Array out_changes) {
            if (a.get_node_type() != b.get_node_type()) {
                _push_change(out_changes, "type_changed", path, a, b);
                return;
            }
            switch (a.get_node_type()) {
                case Json.NodeType.OBJECT:
                    var oa = a.get_object();
                    var ob = b.get_object();
                    foreach (unowned string k in oa.get_members()) {
                        string child = path == "" ? k : @"$path.$k";
                        if (!ob.has_member(k)) {
                            _push_change(out_changes, "removed", child, oa.get_member(k), null);
                        } else {
                            _diff_json_nodes(child, oa.get_member(k), ob.get_member(k), out_changes);
                        }
                    }
                    foreach (unowned string k in ob.get_members()) {
                        if (!oa.has_member(k)) {
                            string child = path == "" ? k : @"$path.$k";
                            _push_change(out_changes, "added", child, null, ob.get_member(k));
                        }
                    }
                    break;
                case Json.NodeType.ARRAY:
                    var aa = a.get_array();
                    var ab = b.get_array();
                    uint max_len = uint.max(aa.get_length(), ab.get_length());
                    for (uint i = 0; i < max_len; i++) {
                        string elem_path = path == "" ? @"[$i]" : @"$path[$i]";
                        if (i >= aa.get_length()) _push_change(out_changes, "added", elem_path, null, ab.get_element(i));
                        else if (i >= ab.get_length()) _push_change(out_changes, "removed", elem_path, aa.get_element(i), null);
                        else _diff_json_nodes(elem_path, aa.get_element(i), ab.get_element(i), out_changes);
                    }
                    break;
                case Json.NodeType.NULL:
                    break;
                case Json.NodeType.VALUE:
                    if (McpToolsHelper.stringify_node(a, false) != McpToolsHelper.stringify_node(b, false)) {
                        _push_change(out_changes, "changed", path, a, b);
                    }
                    break;
            }
        }

        private static void _push_change(Json.Array arr, string kind, string path, Json.Node? from_n, Json.Node? to_n) {
            var obj = new Json.Object();
            obj.set_string_member("kind", kind);
            obj.set_string_member("path", path == "" ? "$" : path);
            if (from_n != null) obj.set_member("from", from_n.copy());
            if (to_n != null) obj.set_member("to", to_n.copy());
            arr.add_object_element(obj);
        }
    }
}
