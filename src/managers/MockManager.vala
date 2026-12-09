/*
 * Rule-based mock response and chaos testing manager.
 */

using GLib;
using Json;
using Gee;

namespace Sonar {

    /**
     * Computed response instructions returned when a mock rule or global mock matches.
     */
    public class MockEvaluation : GLib.Object {
        public int status_code { get; set; }
        public string content_type { get; set; }
        public string body { get; set; }
        public HashTable<string, string> headers { get; set; }
        public int delay_ms { get; set; default = 0; }
        public bool allow_forwarding { get; set; default = false; }
        public string matched_rule_name { get; set; default = "Global Mock"; }

        public MockEvaluation() {
            this.headers = new HashTable<string, string>(str_hash, str_equal);
        }
    }

    /**
     * Manages ordered conditional MockRules and the global fallback mock configuration.
     */
    public class MockManager : GLib.Object {
        public bool enabled { get; set; default = false; }
        public int status_code { get; set; default = 200; }
        public string content_type { get; set; default = "application/json"; }
        public string body { get; set; default = "{}"; }
        public int global_delay_ms { get; set; default = 0; }
        public bool global_allow_forwarding { get; set; default = false; }
        public HashTable<string, string> global_headers { get; set; }
        public ArrayList<MockRule> rules { get; private set; }

        private File _data_dir;
        private File _legacy_config_file;
        private File _rules_config_file;

        public signal void config_changed();

        public MockManager(owned string? data_dir_path = null) {
            this.global_headers = new HashTable<string, string>(str_hash, str_equal);
            this.rules = new ArrayList<MockRule>();

            if (data_dir_path == null) {
                var xdg = Environment.get_variable("XDG_DATA_HOME");
                data_dir_path = (xdg != null && xdg.length > 0)
                    ? GLib.Path.build_filename(xdg, "sonar")
                    : GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
            }

            this._data_dir = File.new_for_path(data_dir_path);
            try {
                if (!this._data_dir.query_exists()) {
                    this._data_dir.make_directory_with_parents();
                }
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create mock data dir: %s", e.message);
                }
            }

            this._legacy_config_file = this._data_dir.get_child("mock_config.json");
            this._rules_config_file = this._data_dir.get_child("mock_rules.json");
            this.load_config();
        }

        public void add_rule(MockRule rule) {
            this.rules.add(rule);
            this.save_config();
        }

        public bool update_rule(MockRule updated) {
            for (int i = 0; i < this.rules.size; i++) {
                if (this.rules.get(i).id == updated.id) {
                    this.rules.set(i, updated);
                    this.save_config();
                    return true;
                }
            }
            return false;
        }

        public void remove_rule(string rule_id) {
            for (int i = 0; i < this.rules.size; i++) {
                if (this.rules.get(i).id == rule_id) {
                    this.rules.remove_at(i);
                    this.save_config();
                    return;
                }
            }
        }

        public void move_rule(int from_idx, int to_idx) {
            if (from_idx < 0 || from_idx >= this.rules.size) return;
            if (to_idx < 0 || to_idx >= this.rules.size || from_idx == to_idx) return;
            var item = this.rules.remove_at(from_idx);
            this.rules.insert(to_idx, item);
            this.save_config();
        }

        public void reset_chaos_counters() {
            foreach (var rule in this.rules) {
                rule.hit_count = 0;
            }
        }

        public MockEvaluation? evaluate(WebhookRequest request) {
            foreach (var rule in this.rules) {
                if (!rule.enabled) continue;
                if (!this._matches_rule(rule, request)) continue;

                rule.hit_count++;
                bool is_chaos = (rule.chaos_fail_count > 0 && rule.hit_count <= rule.chaos_fail_count);

                var eval = new MockEvaluation();
                eval.matched_rule_name = rule.name;
                eval.status_code = is_chaos ? rule.chaos_status_code : rule.status_code;
                eval.content_type = rule.content_type;
                eval.body = MockTemplateEngine.render(is_chaos ? rule.chaos_body : rule.body, request);
                eval.allow_forwarding = rule.allow_forwarding;
                eval.delay_ms = rule.delay_ms +
                    (rule.delay_jitter_ms > 0 ? Random.int_range(0, rule.delay_jitter_ms + 1) : 0);

                rule.response_headers.foreach((k, v) => {
                    eval.headers.set(k, MockTemplateEngine.render(v, request));
                });
                return eval;
            }

            if (this.enabled) {
                var eval = new MockEvaluation();
                eval.matched_rule_name = "Global Mock";
                eval.status_code = this.status_code;
                eval.content_type = this.content_type;
                eval.body = MockTemplateEngine.render(this.body, request);
                eval.delay_ms = this.global_delay_ms;
                eval.allow_forwarding = this.global_allow_forwarding;
                this.global_headers.foreach((k, v) => {
                    eval.headers.set(k, MockTemplateEngine.render(v, request));
                });
                return eval;
            }

            return null;
        }

        private bool _matches_rule(MockRule rule, WebhookRequest request) {
            string method_pat = rule.method_pattern.strip().up();
            if (method_pat.length > 0 && method_pat != "ANY" && method_pat != "*") {
                if (request.method.up() != method_pat) return false;
            }

            string path_pat = rule.path_pattern.strip();
            if (path_pat.length > 0 && path_pat != "*") {
                if (rule.path_is_regex) {
                    try {
                        var rx = new Regex(path_pat);
                        if (!rx.match(request.path)) return false;
                    } catch (RegexError e) {
                        return false;
                    }
                } else {
                    if (!PatternSpec.match_simple(path_pat, request.path)) return false;
                }
            }

            string hname = rule.header_name.strip();
            if (hname.length > 0) {
                string? actual = this._lookup_header_ci(request.headers, hname);
                if (actual == null) return false;
                string hval = rule.header_value.strip();
                if (hval.length > 0 && !actual.contains(hval)) return false;
            }

            string jpath = rule.json_field_path.strip();
            if (jpath.length > 0) {
                string? extracted = MockTemplateEngine.extract_json_field(request.body, jpath);
                if (extracted == null) return false;
                string jval = rule.json_field_value.strip();
                if (jval.length > 0 && extracted != jval) return false;
            }

            return true;
        }

        private string? _lookup_header_ci(HashTable<string, string> headers, string target) {
            string lower = target.down();
            string? found = null;
            headers.foreach((k, v) => {
                if (found == null && k.down() == lower) found = v;
            });
            return found;
        }

        public void save_config() {
            try {
                var builder = new Json.Builder();
                builder.begin_object();
                builder.set_member_name("enabled"); builder.add_boolean_value(this.enabled);
                builder.set_member_name("status_code"); builder.add_int_value(this.status_code);
                builder.set_member_name("content_type"); builder.add_string_value(this.content_type);
                builder.set_member_name("body"); builder.add_string_value(this.body);
                builder.set_member_name("global_delay_ms"); builder.add_int_value(this.global_delay_ms);
                builder.set_member_name("global_allow_forwarding"); builder.add_boolean_value(this.global_allow_forwarding);

                builder.set_member_name("global_headers");
                builder.begin_object();
                this.global_headers.foreach((k, v) => {
                    builder.set_member_name(k);
                    builder.add_string_value(v);
                });
                builder.end_object();

                builder.set_member_name("rules");
                builder.begin_array();
                foreach (var rule in this.rules) {
                    builder.add_value(rule.to_json());
                }
                builder.end_array();

                builder.end_object();

                var gen = new Json.Generator();
                gen.set_root(builder.get_root());
                gen.pretty = true;
                gen.indent = 2;

                var data = gen.to_data(null);
                var tmp = this._data_dir.get_child("mock_rules.json.tmp");
                tmp.replace_contents(data.data, null, false, FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this._rules_config_file, FileCopyFlags.OVERWRITE);
                config_changed();
            } catch (Error e) {
                warning("Failed to save mock rules config: %s", e.message);
            }
        }

        public void load_config() {
            if (this._rules_config_file.query_exists()) {
                this._load_from_file(this._rules_config_file);
                return;
            }
            if (this._legacy_config_file.query_exists()) {
                this._load_from_file(this._legacy_config_file);
                this.save_config(); // Automatic migration to mock_rules.json
            }
        }

        private void _load_from_file(File file) {
            try {
                uint8[] contents;
                file.load_contents(null, out contents, null);

                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root_node = parser.get_root();
                if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT) return;
                var root = root_node.get_object();

                if (root.has_member("enabled") && !root.get_null_member("enabled")) this.enabled = root.get_boolean_member("enabled");
                if (root.has_member("status_code") && !root.get_null_member("status_code")) this.status_code = (int) root.get_int_member("status_code");
                if (root.has_member("content_type") && !root.get_null_member("content_type")) this.content_type = root.get_string_member("content_type");
                if (root.has_member("body") && !root.get_null_member("body")) this.body = root.get_string_member("body");
                if (root.has_member("global_delay_ms") && !root.get_null_member("global_delay_ms")) this.global_delay_ms = (int) root.get_int_member("global_delay_ms");
                if (root.has_member("global_allow_forwarding") && !root.get_null_member("global_allow_forwarding")) this.global_allow_forwarding = root.get_boolean_member("global_allow_forwarding");

                this.global_headers.remove_all();
                if (root.has_member("global_headers") && root.get_member("global_headers").get_node_type() == Json.NodeType.OBJECT) {
                    root.get_object_member("global_headers").foreach_member((o, k, mnode) => {
                        if (mnode.get_value_type() == typeof(string)) {
                            this.global_headers.set(k, mnode.get_string());
                        }
                    });
                }

                this.rules.clear();
                if (root.has_member("rules") && root.get_member("rules").get_node_type() == Json.NodeType.ARRAY) {
                    root.get_array_member("rules").foreach_element((arr, idx, node) => {
                        var rule = MockRule.from_json(node);
                        if (rule != null) this.rules.add(rule);
                    });
                }
            } catch (Error e) {
                warning("Failed to load mock config from %s: %s", file.get_path(), e.message);
            }
        }
    }
}
