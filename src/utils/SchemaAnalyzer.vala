/*
 * JSON Schema inference, persistence, and payload drift detection for webhook endpoints.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Represents a single structural difference between a payload and baseline schema.
     */
    public class SchemaDrift : GLib.Object {
        public string field_path { get; set; }
        public string kind { get; set; } // "added", "removed", "type_changed"
        public string expected_type { get; set; }
        public string actual_type { get; set; }
        public string description { get; set; }

        public SchemaDrift(string field_path, string kind, string expected_type, string actual_type, string description) {
            this.field_path = field_path;
            this.kind = kind;
            this.expected_type = expected_type;
            this.actual_type = actual_type;
            this.description = description;
        }
    }

    /**
     * Schema inference and drift analysis report for a captured request/endpoint.
     */
    public class SchemaAnalysisResult : GLib.Object {
        public string endpoint_path { get; set; }
        public string? schema_json { get; set; default = null; }
        public Gee.ArrayList<SchemaDrift> drifts { get; set; }
        public int sample_count { get; set; default = 0; }
        public bool has_baseline { get; set; default = false; }

        public SchemaAnalysisResult(string endpoint_path) {
            this.endpoint_path = endpoint_path;
            this.drifts = new Gee.ArrayList<SchemaDrift>();
        }
    }

    /**
     * Infers Draft 2020-12 JSON Schemas from webhook payloads and detects schema drift.
     */
    public class SchemaAnalyzer : GLib.Object {
        private Gee.HashMap<string, string> baselines;
        private File? schemas_file = null;
        private File? data_dir = null;

        public SchemaAnalyzer(owned string? data_dir_path = null) {
            this.baselines = new Gee.HashMap<string, string>();
            if (data_dir_path != null && data_dir_path.length > 0) {
                this.data_dir = File.new_for_path(data_dir_path);
                try {
                    if (!this.data_dir.query_exists()) {
                        this.data_dir.make_directory_with_parents();
                    }
                } catch (Error e) {
                    if (e.code != IOError.EXISTS) {
                        warning("Failed to create schema directory: %s", e.message);
                    }
                }
                this.schemas_file = this.data_dir.get_child("schemas.json");
                this._load_baselines();
            }
        }

        public void save_baseline(string endpoint_path, string schema_json) {
            this.baselines.set(endpoint_path, schema_json);
            this._save_baselines();
        }

        public string? get_baseline(string endpoint_path) {
            return this.baselines.get(endpoint_path);
        }

        public static Json.Node? infer_schema_node(string json_str) {
            if (json_str.strip().length == 0) {
                return null;
            }
            try {
                var parser = new Json.Parser();
                parser.load_from_data(json_str);
                var root = parser.get_root();
                if (root == null) return null;

                var schema_obj = _node_to_schema_object(root);
                schema_obj.set_string_member("$schema", "https://json-schema.org/draft/2020-12/schema");
                var out_node = new Json.Node(Json.NodeType.OBJECT);
                out_node.set_object(schema_obj);
                return out_node;
            } catch (Error e) {
                return null;
            }
        }

        public static string? infer_schema_from_json(string json_str) {
            var node = infer_schema_node(json_str);
            return node != null ? _stringify_node(node) : null;
        }

        public static string? infer_schema_for_requests(Gee.List<WebhookRequest> requests) {
            Json.Object? merged = null;
            foreach (var req in requests) {
                if (req.body.strip().length == 0) continue;
                try {
                    var parser = new Json.Parser();
                    parser.load_from_data(req.body);
                    var root = parser.get_root();
                    if (root == null) continue;
                    var obj = _node_to_schema_object(root);
                    if (merged == null) {
                        merged = obj;
                    } else {
                        merged = _merge_schema_objects(merged, obj);
                    }
                } catch (Error e) {
                    continue;
                }
            }
            if (merged == null) return null;
            merged.set_string_member("$schema", "https://json-schema.org/draft/2020-12/schema");
            var node = new Json.Node(Json.NodeType.OBJECT);
            node.set_object(merged);
            return _stringify_node(node);
        }

        public static Gee.ArrayList<SchemaDrift> detect_drift(string baseline_schema_json, string payload_json) {
            var drifts = new Gee.ArrayList<SchemaDrift>();
            try {
                var s_parser = new Json.Parser();
                s_parser.load_from_data(baseline_schema_json);
                var s_root = s_parser.get_root();

                var p_parser = new Json.Parser();
                p_parser.load_from_data(payload_json);
                var p_root = p_parser.get_root();

                if (s_root == null || p_root == null || s_root.get_node_type() != Json.NodeType.OBJECT) {
                    return drifts;
                }
                _compare_schema_against_node("$", s_root.get_object(), p_root, drifts);
            } catch (Error e) {
                debug("Drift detection skipped due to invalid JSON: %s", e.message);
            }
            return drifts;
        }

        public SchemaAnalysisResult analyze_request(WebhookRequest target, Gee.List<WebhookRequest> all_requests) {
            var result = new SchemaAnalysisResult(target.path);
            var peers = new Gee.ArrayList<WebhookRequest>();
            foreach (var req in all_requests) {
                if (req.path == target.path && req.id != target.id && req.body.strip().length > 0) {
                    peers.add(req);
                }
            }

            string? saved_baseline = this.baselines.get(target.path);
            string? baseline = saved_baseline;
            result.has_baseline = (saved_baseline != null);

            if (baseline == null && peers.size > 0) {
                baseline = infer_schema_for_requests(peers);
            }

            if (target.body.strip().length > 0 && baseline != null) {
                result.drifts = detect_drift(baseline, target.body);
            }

            var combined = new Gee.ArrayList<WebhookRequest>();
            foreach (var p in peers) combined.add(p);
            if (target.body.strip().length > 0) combined.add(target);
            result.sample_count = combined.size;
            result.schema_json = infer_schema_for_requests(combined) ?? baseline;
            return result;
        }

        private static Json.Object _node_to_schema_object(Json.Node node) {
            var obj = new Json.Object();
            switch (node.get_node_type()) {
                case Json.NodeType.OBJECT:
                    obj.set_string_member("type", "object");
                    var props = new Json.Object();
                    var req_arr = new Json.Array();
                    var src = node.get_object();
                    foreach (unowned string key in src.get_members()) {
                        var child = src.get_member(key);
                        props.set_object_member(key, _node_to_schema_object(child));
                        req_arr.add_string_element(key);
                    }
                    obj.set_object_member("properties", props);
                    obj.set_array_member("required", req_arr);
                    break;
                case Json.NodeType.ARRAY:
                    obj.set_string_member("type", "array");
                    var arr = node.get_array();
                    if (arr.get_length() > 0) {
                        var item_schema = _node_to_schema_object(arr.get_element(0));
                        for (uint i = 1; i < arr.get_length(); i++) {
                            item_schema = _merge_schema_objects(item_schema, _node_to_schema_object(arr.get_element(i)));
                        }
                        obj.set_object_member("items", item_schema);
                    }
                    break;
                case Json.NodeType.VALUE:
                    var vt = node.get_value_type();
                    if (vt == typeof(string)) {
                        obj.set_string_member("type", "string");
                        string? fmt = _detect_string_format(node.get_string());
                        if (fmt != null) obj.set_string_member("format", fmt);
                    } else if (vt == typeof(bool)) {
                        obj.set_string_member("type", "boolean");
                    } else if (vt == typeof(int64)) {
                        obj.set_string_member("type", "integer");
                    } else if (vt == typeof(double)) {
                        obj.set_string_member("type", "number");
                    } else {
                        obj.set_string_member("type", "string");
                    }
                    break;
                case Json.NodeType.NULL:
                default:
                    obj.set_string_member("type", "null");
                    break;
            }
            return obj;
        }

        private static string? _detect_string_format(string val) {
            if (val.length == 36 && val[8] == '-' && val[13] == '-' && val[18] == '-' && val[23] == '-') {
                return "uuid";
            }
            if (val.has_prefix("http://") || val.has_prefix("https://")) {
                return "uri";
            }
            if (val.length >= 20 && val.contains("T") && (val.has_suffix("Z") || val.contains("+"))) {
                return "date-time";
            }
            if (val.contains("@") && val.contains(".") && !val.contains(" ")) {
                return "email";
            }
            return null;
        }

        private static string _json_node_type_name(Json.Node node) {
            switch (node.get_node_type()) {
                case Json.NodeType.OBJECT: return "object";
                case Json.NodeType.ARRAY: return "array";
                case Json.NodeType.NULL: return "null";
                case Json.NodeType.VALUE:
                    var vt = node.get_value_type();
                    if (vt == typeof(bool)) return "boolean";
                    if (vt == typeof(int64)) return "integer";
                    if (vt == typeof(double)) return "number";
                    return "string";
                default: return "null";
            }
        }

        private static Json.Object _merge_schema_objects(Json.Object a, Json.Object b) {
            var merged = new Json.Object();
            string type_a = a.has_member("type") ? a.get_string_member("type") : "object";
            string type_b = b.has_member("type") ? b.get_string_member("type") : "object";

            if ((type_a == "integer" && type_b == "number") || (type_a == "number" && type_b == "integer")) {
                merged.set_string_member("type", "number");
            } else {
                merged.set_string_member("type", type_a);
            }

            if (type_a == "object" && type_b == "object") {
                var props_a = a.has_member("properties") ? a.get_object_member("properties") : new Json.Object();
                var props_b = b.has_member("properties") ? b.get_object_member("properties") : new Json.Object();
                var out_props = new Json.Object();

                foreach (unowned string key in props_a.get_members()) {
                    if (props_b.has_member(key)) {
                        out_props.set_object_member(key, _merge_schema_objects(
                            props_a.get_object_member(key), props_b.get_object_member(key)
                        ));
                    } else {
                        out_props.set_object_member(key, props_a.get_object_member(key));
                    }
                }
                foreach (unowned string key in props_b.get_members()) {
                    if (!props_a.has_member(key)) {
                        out_props.set_object_member(key, props_b.get_object_member(key));
                    }
                }
                merged.set_object_member("properties", out_props);

                var out_req = new Json.Array();
                if (a.has_member("required") && b.has_member("required")) {
                    var req_b = new Gee.HashSet<string>();
                    b.get_array_member("required").foreach_element((ar, i, el) => req_b.add(el.get_string()));
                    a.get_array_member("required").foreach_element((ar, i, el) => {
                        string k = el.get_string();
                        if (req_b.contains(k)) out_req.add_string_element(k);
                    });
                }
                merged.set_array_member("required", out_req);
            } else if (type_a == "array" && type_b == "array" && a.has_member("items") && b.has_member("items")) {
                merged.set_object_member("items", _merge_schema_objects(
                    a.get_object_member("items"), b.get_object_member("items")
                ));
            }
            return merged;
        }

        private static void _compare_schema_against_node(
            string prefix,
            Json.Object schema,
            Json.Node payload,
            Gee.ArrayList<SchemaDrift> drifts
        ) {
            string expected_type = schema.has_member("type") ? schema.get_string_member("type") : "object";
            string actual_type = _json_node_type_name(payload);

            bool compatible = (expected_type == actual_type) ||
                              (expected_type == "number" && actual_type == "integer");
            if (!compatible) {
                drifts.add(new SchemaDrift(
                    prefix, "type_changed", expected_type, actual_type,
                    @"$(prefix): expected $(expected_type), got $(actual_type)"
                ));
                return;
            }

            if (expected_type == "object" && schema.has_member("properties")) {
                var expected_props = schema.get_object_member("properties");
                var actual_obj = payload.get_object();

                foreach (unowned string key in expected_props.get_members()) {
                    var sub_schema = expected_props.get_object_member(key);
                    string child_path = prefix == "$" ? key : @"$prefix.$key";
                    if (!actual_obj.has_member(key)) {
                        string exp_t = sub_schema.has_member("type") ? sub_schema.get_string_member("type") : "any";
                        drifts.add(new SchemaDrift(
                            child_path, "removed", exp_t, "missing",
                            @"Missing field '$(child_path)' (expected $(exp_t))"
                        ));
                    } else {
                        _compare_schema_against_node(child_path, sub_schema, actual_obj.get_member(key), drifts);
                    }
                }

                foreach (unowned string key in actual_obj.get_members()) {
                    if (!expected_props.has_member(key)) {
                        string child_path = prefix == "$" ? key : @"$prefix.$key";
                        string act_t = _json_node_type_name(actual_obj.get_member(key));
                        drifts.add(new SchemaDrift(
                            child_path, "added", "none", act_t,
                            @"New field '$(child_path)' ($(act_t))"
                        ));
                    }
                }
            } else if (expected_type == "array" && schema.has_member("items")) {
                var arr = payload.get_array();
                if (arr.get_length() > 0) {
                    _compare_schema_against_node(@"$prefix[]", schema.get_object_member("items"), arr.get_element(0), drifts);
                }
            }
        }

        private static string _stringify_node(Json.Node node) {
            var gen = new Json.Generator();
            gen.set_root(node);
            gen.pretty = true;
            gen.indent = 2;
            return gen.to_data(null);
        }

        private void _load_baselines() {
            if (this.schemas_file == null || !this.schemas_file.query_exists()) return;
            try {
                uint8[] contents;
                this.schemas_file.load_contents(null, out contents, null);
                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return;
                root.get_object().foreach_member((o, path, node) => {
                    this.baselines.set(path, _stringify_node(node));
                });
            } catch (Error e) {
                warning("Failed to load schema baselines: %s", e.message);
            }
        }

        private void _save_baselines() {
            if (this.schemas_file == null || this.data_dir == null) return;
            try {
                var root_obj = new Json.Object();
                foreach (var entry in this.baselines.entries) {
                    var parser = new Json.Parser();
                    parser.load_from_data(entry.value);
                    var n = parser.get_root();
                    if (n != null && n.get_node_type() == Json.NodeType.OBJECT) {
                        root_obj.set_object_member(entry.key, n.get_object());
                    }
                }
                var root_node = new Json.Node(Json.NodeType.OBJECT);
                root_node.set_object(root_obj);
                var tmp = this.data_dir.get_child("schemas.json.tmp");
                tmp.replace_contents(_stringify_node(root_node).data, null, false,
                                     FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this.schemas_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save schema baselines: %s", e.message);
            }
        }
    }
}
