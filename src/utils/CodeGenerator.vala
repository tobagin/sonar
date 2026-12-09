/*
 * Typed model code generator for TypeScript, Python (Pydantic), Go, Rust (Serde), and Vala.
 */

using GLib;
using Json;

namespace Sonar {

    public enum TargetLanguage {
        TYPESCRIPT,
        PYTHON,
        GO,
        RUST,
        VALA;

        public string to_label() {
            switch (this) {
                case TYPESCRIPT: return "TypeScript";
                case PYTHON: return "Python (Pydantic)";
                case GO: return "Go";
                case RUST: return "Rust (Serde)";
                case VALA: return "Vala";
                default: return "TypeScript";
            }
        }

        public string to_gtksource_id() {
            switch (this) {
                case TYPESCRIPT: return "typescript";
                case PYTHON: return "python3";
                case GO: return "go";
                case RUST: return "rust";
                case VALA: return "vala";
                default: return "typescript";
            }
        }

        public static TargetLanguage from_name(string name) {
            switch (name.down().strip()) {
                case "python":
                case "py":
                case "pydantic":
                    return PYTHON;
                case "go":
                case "golang":
                    return GO;
                case "rust":
                case "rs":
                    return RUST;
                case "vala":
                    return VALA;
                case "typescript":
                case "ts":
                default:
                    return TYPESCRIPT;
            }
        }
    }

    private class CodeGenField : GLib.Object {
        public string raw_name;
        public string kind; // "string", "int", "float", "bool", "object", "any"
        public string? nested_type = null;
        public bool is_array = false;
        public bool nullable = false;

        public CodeGenField(string raw_name, string kind, bool is_array = false, string? nested_type = null, bool nullable = false) {
            this.raw_name = raw_name;
            this.kind = kind;
            this.is_array = is_array;
            this.nested_type = nested_type;
            this.nullable = nullable;
        }
    }

    private class CodeGenModel : GLib.Object {
        public string name;
        public Gee.ArrayList<CodeGenField> fields;

        public CodeGenModel(string name) {
            this.name = name;
            this.fields = new Gee.ArrayList<CodeGenField>();
        }
    }

    /**
     * Generates idiomatic typed structs/classes/interfaces from a JSON webhook payload.
     */
    public class CodeGenerator : GLib.Object {

        public static string generate(string json_str, TargetLanguage lang, string root_name = "WebhookPayload") throws GLib.Error {
            var parser = new Json.Parser();
            parser.load_from_data(json_str);
            var root = parser.get_root();
            if (root == null) {
                throw new IOError.INVALID_ARGUMENT("Empty JSON payload");
            }

            var models = new Gee.ArrayList<CodeGenModel>();
            var used_names = new Gee.HashSet<string>();

            if (root.get_node_type() == Json.NodeType.OBJECT) {
                _collect_object_model(root.get_object(), _to_pascal(root_name), models, used_names);
            } else if (root.get_node_type() == Json.NodeType.ARRAY) {
                var arr = root.get_array();
                if (arr.get_length() > 0 && arr.get_element(0).get_node_type() == Json.NodeType.OBJECT) {
                    _collect_object_model(arr.get_element(0).get_object(), _to_pascal(root_name), models, used_names);
                } else {
                    throw new IOError.INVALID_ARGUMENT("Top-level array does not contain JSON objects");
                }
            } else {
                throw new IOError.INVALID_ARGUMENT("JSON payload must be an object or array of objects");
            }

            switch (lang) {
                case TargetLanguage.TYPESCRIPT: return _emit_typescript(models);
                case TargetLanguage.PYTHON: return _emit_python(models);
                case TargetLanguage.GO: return _emit_go(models);
                case TargetLanguage.RUST: return _emit_rust(models);
                case TargetLanguage.VALA: return _emit_vala(models);
                default: return _emit_typescript(models);
            }
        }

        private static string _collect_object_model(
            Json.Object obj,
            string model_name,
            Gee.ArrayList<CodeGenModel> models,
            Gee.HashSet<string> used_names
        ) {
            string unique_name = model_name;
            int suffix = 2;
            while (used_names.contains(unique_name)) {
                unique_name = @"$model_name$suffix";
                suffix++;
            }
            used_names.add(unique_name);

            var model = new CodeGenModel(unique_name);
            models.add(model);

            var member_names = new Gee.ArrayList<string>();
            foreach (unowned string k in obj.get_members()) {
                member_names.add(k);
            }

            foreach (var key in member_names) {
                var node = obj.get_member(key);
                model.fields.add(_inspect_field(key, node, models, used_names));
            }
            return unique_name;
        }

        private static CodeGenField _inspect_field(
            string key,
            Json.Node node,
            Gee.ArrayList<CodeGenModel> models,
            Gee.HashSet<string> used_names
        ) {
            switch (node.get_node_type()) {
                case Json.NodeType.OBJECT:
                    string child_name = _to_pascal(key);
                    string actual_name = _collect_object_model(node.get_object(), child_name, models, used_names);
                    return new CodeGenField(key, "object", false, actual_name);
                case Json.NodeType.ARRAY:
                    var arr = node.get_array();
                    if (arr.get_length() == 0) {
                        return new CodeGenField(key, "any", true);
                    }
                    var first = arr.get_element(0);
                    if (first.get_node_type() == Json.NodeType.OBJECT) {
                        string elem_name = _to_pascal(_singularize(key));
                        string actual_name = _collect_object_model(first.get_object(), elem_name, models, used_names);
                        return new CodeGenField(key, "object", true, actual_name);
                    }
                    var scalar = _inspect_scalar(first);
                    return new CodeGenField(key, scalar, true);
                case Json.NodeType.NULL:
                    return new CodeGenField(key, "any", false, null, true);
                case Json.NodeType.VALUE:
                default:
                    return new CodeGenField(key, _inspect_scalar(node), false);
            }
        }

        private static string _inspect_scalar(Json.Node node) {
            if (node.get_node_type() == Json.NodeType.VALUE) {
                var vt = node.get_value_type();
                if (vt == typeof(bool)) return "bool";
                if (vt == typeof(int64)) return "int";
                if (vt == typeof(double)) return "float";
                if (vt == typeof(string)) return "string";
            }
            return "any";
        }

        private static string _emit_typescript(Gee.ArrayList<CodeGenModel> models) {
            var sb = new StringBuilder();
            for (int i = models.size - 1; i >= 0; i--) {
                var m = models.get(i);
                sb.append(@"export interface $(m.name) {\n");
                foreach (var f in m.fields) {
                    string base_t = f.nested_type ?? _ts_scalar(f.kind);
                    string t = f.is_array ? @"$(base_t)[]" : base_t;
                    if (f.nullable) t += " | null";
                    string prop = _is_simple_ident(f.raw_name) ? f.raw_name : @"\"$(f.raw_name)\"";
                    sb.append(@"  $prop: $t;\n");
                }
                sb.append("}\n\n");
            }
            return sb.str.strip();
        }

        private static string _emit_python(Gee.ArrayList<CodeGenModel> models) {
            var sb = new StringBuilder();
            sb.append("from typing import Any, List, Optional\nfrom pydantic import BaseModel, Field\n\n");
            for (int i = models.size - 1; i >= 0; i--) {
                var m = models.get(i);
                sb.append(@"class $(m.name)(BaseModel):\n");
                if (m.fields.size == 0) {
                    sb.append("    pass\n\n");
                    continue;
                }
                foreach (var f in m.fields) {
                    string py_name = _to_snake(f.raw_name, { "class", "def", "from", "import", "global", "pass", "return", "type" });
                    string base_t = f.nested_type ?? _py_scalar(f.kind);
                    string t = f.is_array ? @"List[$base_t]" : base_t;
                    if (f.nullable) t = @"Optional[$t] = None";
                    if (py_name != f.raw_name) {
                        string suffix = f.nullable ? " = Field(default=None, " : " = Field(";
                        sb.append(@"    $py_name: $t");
                        if (f.nullable) {
                            sb.truncate(sb.len - " = None".length);
                        }
                        sb.append(@"$(suffix)alias=\"$(f.raw_name)\")\n");
                    } else {
                        sb.append(@"    $py_name: $t\n");
                    }
                }
                sb.append("\n");
            }
            return sb.str.strip();
        }

        private static string _emit_go(Gee.ArrayList<CodeGenModel> models) {
            var sb = new StringBuilder();
            for (int i = 0; i < models.size; i++) {
                var m = models.get(i);
                sb.append(@"type $(m.name) struct {\n");
                foreach (var f in m.fields) {
                    string go_field = _to_pascal(f.raw_name);
                    string base_t = f.nested_type != null ? f.nested_type : _go_scalar(f.kind);
                    if (f.nullable && f.nested_type != null) base_t = @"*$base_t";
                    string t = f.is_array ? @"[]$base_t" : base_t;
                    sb.append(@"    $go_field $t `json:\"$(f.raw_name)\"`\n");
                }
                sb.append("}\n\n");
            }
            return sb.str.strip();
        }

        private static string _emit_rust(Gee.ArrayList<CodeGenModel> models) {
            var sb = new StringBuilder();
            sb.append("use serde::{Deserialize, Serialize};\n\n");
            for (int i = 0; i < models.size; i++) {
                var m = models.get(i);
                sb.append("#[derive(Debug, Clone, Serialize, Deserialize)]\n");
                sb.append(@"pub struct $(m.name) {\n");
                foreach (var f in m.fields) {
                    string rs_name = _to_snake(f.raw_name, { "type", "match", "ref", "mod", "fn", "let", "loop", "struct", "enum" });
                    string base_t = f.nested_type ?? _rust_scalar(f.kind);
                    string t = f.is_array ? @"Vec<$base_t>" : base_t;
                    if (f.nullable) t = @"Option<$t>";
                    if (rs_name != f.raw_name) {
                        sb.append(@"    #[serde(rename = \"$(f.raw_name)\")]\n");
                    }
                    sb.append(@"    pub $rs_name: $t,\n");
                }
                sb.append("}\n\n");
            }
            return sb.str.strip();
        }

        private static string _emit_vala(Gee.ArrayList<CodeGenModel> models) {
            var sb = new StringBuilder();
            sb.append("using GLib;\nusing Json;\n\n");
            for (int i = models.size - 1; i >= 0; i--) {
                var m = models.get(i);
                sb.append(@"public class $(m.name) : GLib.Object {\n");
                foreach (var f in m.fields) {
                    string prop = _to_snake(f.raw_name, { "class", "interface", "struct", "enum", "namespace", "var", "default", "ref", "out" });
                    string base_t = f.nested_type ?? _vala_scalar(f.kind);
                    string t = f.is_array ? @"Gee.ArrayList<$base_t>" : (f.nullable ? @"$base_t?" : base_t);
                    sb.append(@"    public $t $prop { get; set; }\n");
                }
                sb.append("}\n\n");
            }
            return sb.str.strip();
        }

        private static string _ts_scalar(string k) {
            switch (k) {
                case "int":
                case "float": return "number";
                case "bool": return "boolean";
                case "string": return "string";
                default: return "unknown";
            }
        }

        private static string _py_scalar(string k) {
            switch (k) {
                case "int": return "int";
                case "float": return "float";
                case "bool": return "bool";
                case "string": return "str";
                default: return "Any";
            }
        }

        private static string _go_scalar(string k) {
            switch (k) {
                case "int": return "int64";
                case "float": return "float64";
                case "bool": return "bool";
                case "string": return "string";
                default: return "any";
            }
        }

        private static string _rust_scalar(string k) {
            switch (k) {
                case "int": return "i64";
                case "float": return "f64";
                case "bool": return "bool";
                case "string": return "String";
                default: return "serde_json::Value";
            }
        }

        private static string _vala_scalar(string k) {
            switch (k) {
                case "int": return "int64";
                case "float": return "double";
                case "bool": return "bool";
                case "string": return "string";
                default: return "string?";
            }
        }

        private static bool _is_simple_ident(string s) {
            if (s.length == 0 || s[0].isdigit()) return false;
            for (int i = 0; i < s.length; i++) {
                char c = s[i];
                if (!c.isalnum() && c != '_') return false;
            }
            return true;
        }

        private static string _to_pascal(string raw) {
            var sb = new StringBuilder();
            bool upper_next = true;
            for (int i = 0; i < raw.length; i++) {
                char c = raw[i];
                if (!c.isalnum()) {
                    upper_next = true;
                    continue;
                }
                if (upper_next) {
                    sb.append_c(c.toupper());
                    upper_next = false;
                } else {
                    sb.append_c(c);
                }
            }
            string res = sb.str;
            if (res.length == 0) return "Item";
            if (res[0].isdigit()) return "Item" + res;
            return res;
        }

        private static string _to_snake(string raw, string[] keywords) {
            var sb = new StringBuilder();
            for (int i = 0; i < raw.length; i++) {
                char c = raw[i];
                if (!c.isalnum()) {
                    if (sb.len > 0 && sb.str[sb.len - 1] != '_') sb.append_c('_');
                } else if (c.isupper()) {
                    if (sb.len > 0 && sb.str[sb.len - 1] != '_') sb.append_c('_');
                    sb.append_c(c.tolower());
                } else {
                    sb.append_c(c.tolower());
                }
            }
            string res = sb.str;
            while (res.has_suffix("_")) res = res.substring(0, res.length - 1);
            if (res.length == 0) res = "field";
            if (res[0].isdigit()) res = "field_" + res;
            foreach (var kw in keywords) {
                if (res == kw) return @"$(res)_field";
            }
            return res;
        }

        private static string _singularize(string raw) {
            if (raw.has_suffix("s") && raw.length > 2) {
                return raw.substring(0, raw.length - 1);
            }
            return raw + "_item";
        }
    }
}
