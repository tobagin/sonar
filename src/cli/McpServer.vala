/*
 * Local Model Context Protocol (MCP) JSON-RPC 2.0 server over stdio.
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    /**
     * Exposes captured webhooks, replay, mock rules, schemas, and codegen to coding agents via stdio MCP.
     */
    public class McpServer : GLib.Object {
        private string? data_dir;

        public McpServer(owned string? data_dir = null) {
            this.data_dir = data_dir;
        }

        public int run_stdio() {
            string? line;
            while ((line = GLib.stdin.read_line()) != null) {
                string trimmed = line.strip();
                if (trimmed.length == 0) continue;

                var loop = new MainLoop();
                string? response = null;
                this.handle_json_rpc_async.begin(trimmed, (obj, res) => {
                    response = this.handle_json_rpc_async.end(res);
                    loop.quit();
                });
                loop.run();

                if (response != null) {
                    stdout.printf("%s\n", response);
                    stdout.flush();
                }
            }
            return 0;
        }

        public async string? handle_json_rpc_async(string raw_line) {
            var parser = new Json.Parser();
            try {
                parser.load_from_data(raw_line);
            } catch (Error e) {
                return _error_response(null, -32700, @"Parse error: $(e.message)");
            }

            var root = parser.get_root();
            if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
                return _error_response(null, -32600, "Invalid Request");
            }

            var obj = root.get_object();
            Json.Node? id_node = obj.has_member("id") ? obj.get_member("id").copy() : null;
            if (!obj.has_member("method") || obj.get_null_member("method")) {
                return id_node != null ? _error_response(id_node, -32600, "Missing method") : null;
            }

            string method = obj.get_string_member("method");
            if (id_node == null || method.has_prefix("notifications/")) {
                return null;
            }

            Json.Object params_obj = (obj.has_member("params") && obj.get_member("params").get_node_type() == Json.NodeType.OBJECT)
                ? obj.get_object_member("params")
                : new Json.Object();

            if (method == "initialize") {
                return _result_response(id_node, _build_initialize_result());
            }
            if (method == "ping") {
                return _result_response(id_node, new Json.Node(Json.NodeType.OBJECT));
            }
            if (method == "tools/list") {
                return _result_response(id_node, _build_tools_list());
            }
            if (method == "tools/call") {
                string tool_name = params_obj.has_member("name") ? params_obj.get_string_member("name") : "";
                var tool_args = (params_obj.has_member("arguments") && params_obj.get_member("arguments").get_node_type() == Json.NodeType.OBJECT)
                    ? params_obj.get_object_member("arguments")
                    : new Json.Object();
                var res_node = yield this._dispatch_tool_async(tool_name, tool_args);
                return _result_response(id_node, res_node);
            }

            return _error_response(id_node, -32601, @"Method not found: $method");
        }

        private async Json.Node _dispatch_tool_async(string name, Json.Object args) {
            switch (name) {
                case "list_requests": return this._tool_list_requests(args);
                case "get_request": return this._tool_get_request(args);
                case "replay_request": return yield this._tool_replay_request_async(args);
                case "list_mock_rules": return this._tool_list_mock_rules();
                case "upsert_mock_rule": return this._tool_upsert_mock_rule(args);
                case "delete_mock_rule": return this._tool_delete_mock_rule(args);
                case "infer_schema": return this._tool_infer_schema(args);
                case "generate_types": return this._tool_generate_types(args);
                default:
                    return _tool_text_result(@"Unknown tool: $name", true);
            }
        }

        private RequestStorage _open_storage() {
            return new RequestStorage(1000, this.data_dir);
        }

        private WebhookRequest? _find_request(RequestStorage storage, string id) {
            return storage.get_request_by_id(id) ?? storage.get_history_request_by_id(id);
        }

        private Json.Node _tool_list_requests(Json.Object args) {
            var storage = this._open_storage();
            string? method_f = args.has_member("method") ? args.get_string_member("method").up() : null;
            string? path_f = args.has_member("path") ? args.get_string_member("path") : null;
            string? provider_f = args.has_member("provider") ? args.get_string_member("provider").down() : null;
            bool starred_only = args.has_member("starred_only") && args.get_boolean_member("starred_only");
            int limit = args.has_member("limit") ? (int) args.get_int_member("limit") : 25;

            var b = new Json.Builder();
            b.begin_array();
            int count = 0;
            foreach (var r in storage.get_history()) {
                if (method_f != null && r.method.up() != method_f) continue;
                if (path_f != null && !PatternSpec.match_simple(path_f, r.path)) continue;
                if (provider_f != null && (r.provider ?? "").down() != provider_f) continue;
                if (starred_only && !r.is_starred) continue;

                b.begin_object();
                b.set_member_name("id"); b.add_string_value(r.id);
                b.set_member_name("timestamp"); b.add_string_value(r.timestamp.format_iso8601());
                b.set_member_name("method"); b.add_string_value(r.method);
                b.set_member_name("path"); b.add_string_value(r.path);
                if (r.provider != null) { b.set_member_name("provider"); b.add_string_value(r.provider); }
                if (r.event_type != null) { b.set_member_name("event_type"); b.add_string_value(r.event_type); }
                b.set_member_name("is_starred"); b.add_boolean_value(r.is_starred);
                b.end_object();
                if (++count >= limit) break;
            }
            b.end_array();
            return _tool_text_result(_stringify_node(b.get_root(), true), false);
        }

        private Json.Node _tool_get_request(Json.Object args) {
            if (!args.has_member("id")) return _tool_text_result("Missing required argument 'id'", true);
            string id = args.get_string_member("id");
            var req = this._find_request(this._open_storage(), id);
            if (req == null) return _tool_text_result(@"Request '$id' not found", true);
            return _tool_text_result(_stringify_node(req.to_json(), true), false);
        }

        private async Json.Node _tool_replay_request_async(Json.Object args) {
            if (!args.has_member("id") || !args.has_member("target_url")) {
                return _tool_text_result("Missing 'id' or 'target_url'", true);
            }
            string id = args.get_string_member("id");
            string target_url = args.get_string_member("target_url");
            var req = this._find_request(this._open_storage(), id);
            if (req == null) return _tool_text_result(@"Request '$id' not found", true);

            string? val_err;
            if (!ValidationUtils.validate_forward_url(target_url, true, out val_err)) {
                return _tool_text_result(@"Invalid target_url: $(val_err ?? "disallowed")", true);
            }

            string method = args.has_member("method") ? args.get_string_member("method").up() : req.method;
            string body = args.has_member("body") ? args.get_string_member("body") : req.body;

            int64 start_us = get_monotonic_time();
            try {
                var session = new Soup.Session();
                session.timeout = 10;
                var msg = new Soup.Message(method, target_url);
                req.headers.foreach((k, v) => {
                    string lower = k.down();
                    if (lower != "host" && lower != "content-length") msg.request_headers.append(k, v);
                });
                if (body.length > 0 && method != "GET" && method != "HEAD") {
                    msg.set_request_body_from_bytes(req.content_type ?? "application/json", new Bytes(body.data));
                }
                Bytes resp = yield session.send_and_read_async(msg, Priority.DEFAULT, null);
                int64 latency_ms = (get_monotonic_time() - start_us) / 1000;
                string resp_str = (resp != null && resp.get_size() > 0) ? (string) resp.get_data() : "";

                var b = new Json.Builder();
                b.begin_object();
                b.set_member_name("status_code"); b.add_int_value((int64) msg.status_code);
                b.set_member_name("latency_ms"); b.add_int_value(latency_ms);
                b.set_member_name("response_body"); b.add_string_value(resp_str);
                b.end_object();
                return _tool_text_result(_stringify_node(b.get_root(), true), false);
            } catch (Error e) {
                return _tool_text_result(@"Replay failed: $(e.message)", true);
            }
        }

        private Json.Node _tool_list_mock_rules() {
            var mm = new MockManager(this.data_dir);
            var b = new Json.Builder();
            b.begin_array();
            foreach (var r in mm.rules) b.add_value(r.to_json());
            b.end_array();
            return _tool_text_result(_stringify_node(b.get_root(), true), false);
        }

        private Json.Node _tool_upsert_mock_rule(Json.Object args) {
            var mm = new MockManager(this.data_dir);
            MockRule? rule = null;
            if (args.has_member("id") && !args.get_null_member("id")) {
                string rid = args.get_string_member("id");
                foreach (var existing in mm.rules) {
                    if (existing.id == rid) { rule = existing; break; }
                }
            }
            bool is_new = (rule == null);
            if (is_new) rule = new MockRule();

            if (args.has_member("name")) rule.name = args.get_string_member("name");
            if (args.has_member("enabled")) rule.enabled = args.get_boolean_member("enabled");
            if (args.has_member("method_pattern")) rule.method_pattern = args.get_string_member("method_pattern");
            if (args.has_member("path_pattern")) rule.path_pattern = args.get_string_member("path_pattern");
            if (args.has_member("status_code")) rule.status_code = (int) args.get_int_member("status_code");
            if (args.has_member("content_type")) rule.content_type = args.get_string_member("content_type");
            if (args.has_member("body")) rule.body = args.get_string_member("body");
            if (args.has_member("delay_ms")) rule.delay_ms = (int) args.get_int_member("delay_ms");
            if (args.has_member("chaos_fail_count")) rule.chaos_fail_count = (int) args.get_int_member("chaos_fail_count");
            if (args.has_member("chaos_status_code")) rule.chaos_status_code = (int) args.get_int_member("chaos_status_code");
            if (args.has_member("allow_forwarding")) rule.allow_forwarding = args.get_boolean_member("allow_forwarding");

            if (is_new) mm.add_rule(rule); else mm.update_rule(rule);
            return _tool_text_result(_stringify_node(rule.to_json(), true), false);
        }

        private Json.Node _tool_delete_mock_rule(Json.Object args) {
            if (!args.has_member("id")) return _tool_text_result("Missing 'id'", true);
            string id = args.get_string_member("id");
            var mm = new MockManager(this.data_dir);
            mm.remove_rule(id);
            return _tool_text_result(@"Deleted mock rule '$id'", false);
        }

        private Json.Node _tool_infer_schema(Json.Object args) {
            var storage = this._open_storage();
            var matching = new Gee.ArrayList<WebhookRequest>();
            if (args.has_member("request_id")) {
                var r = this._find_request(storage, args.get_string_member("request_id"));
                if (r != null) matching.add(r);
            } else if (args.has_member("path")) {
                string p = args.get_string_member("path");
                foreach (var r in storage.get_history()) {
                    if (r.path == p) matching.add(r);
                }
            }
            if (matching.size == 0) return _tool_text_result("No matching requests found", true);
            string? schema = SchemaAnalyzer.infer_schema_for_requests(matching);
            if (schema == null) return _tool_text_result("Matching requests do not contain valid JSON payloads", true);
            return _tool_text_result(schema, false);
        }

        private Json.Node _tool_generate_types(Json.Object args) {
            if (!args.has_member("request_id")) return _tool_text_result("Missing 'request_id'", true);
            var req = this._find_request(this._open_storage(), args.get_string_member("request_id"));
            if (req == null) return _tool_text_result("Request not found", true);
            string lang_str = args.has_member("language") ? args.get_string_member("language") : "typescript";
            string root_name = args.has_member("root_name") ? args.get_string_member("root_name") : "WebhookPayload";
            try {
                string code = CodeGenerator.generate(req.body, TargetLanguage.from_name(lang_str), root_name);
                return _tool_text_result(code, false);
            } catch (Error e) {
                return _tool_text_result(@"Code generation failed: $(e.message)", true);
            }
        }

        private static Json.Node _build_initialize_result() {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("protocolVersion"); b.add_string_value("2024-11-05");
            b.set_member_name("capabilities"); b.begin_object(); b.set_member_name("tools"); b.begin_object(); b.end_object(); b.end_object();
            b.set_member_name("serverInfo"); b.begin_object();
            b.set_member_name("name"); b.add_string_value("sonar-mcp");
            b.set_member_name("version"); b.add_string_value(Config.VERSION);
            b.end_object();
            b.end_object();
            return b.get_root();
        }

        private static Json.Node _build_tools_list() {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("tools");
            b.begin_array();
            _add_tool_def(b, "list_requests", "List captured webhooks with optional filters", { "method", "path", "provider", "limit" });
            _add_tool_def(b, "get_request", "Get full details for a captured webhook by id", { "id" });
            _add_tool_def(b, "replay_request", "Replay a captured webhook to a target URL", { "id", "target_url", "method", "body" });
            _add_tool_def(b, "list_mock_rules", "List configured mock response rules", {});
            _add_tool_def(b, "upsert_mock_rule", "Create or update a mock response rule", { "name", "path_pattern", "status_code", "body" });
            _add_tool_def(b, "delete_mock_rule", "Delete a mock response rule by id", { "id" });
            _add_tool_def(b, "infer_schema", "Infer JSON Schema from captured payloads by path or request_id", { "path", "request_id" });
            _add_tool_def(b, "generate_types", "Generate typed structs (TypeScript, Python, Go, Rust, Vala)", { "request_id", "language", "root_name" });
            b.end_array();
            b.end_object();
            return b.get_root();
        }

        private static void _add_tool_def(Json.Builder b, string name, string desc, string[] props) {
            b.begin_object();
            b.set_member_name("name"); b.add_string_value(name);
            b.set_member_name("description"); b.add_string_value(desc);
            b.set_member_name("inputSchema");
            b.begin_object();
            b.set_member_name("type"); b.add_string_value("object");
            b.set_member_name("properties");
            b.begin_object();
            foreach (var p in props) {
                b.set_member_name(p);
                b.begin_object();
                b.set_member_name("type");
                b.add_string_value((p == "limit" || p == "status_code") ? "integer" : "string");
                b.end_object();
            }
            b.end_object();
            b.end_object();
            b.end_object();
        }

        private static Json.Node _tool_text_result(string text, bool is_error) {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("content");
            b.begin_array();
            b.begin_object();
            b.set_member_name("type"); b.add_string_value("text");
            b.set_member_name("text"); b.add_string_value(text);
            b.end_object();
            b.end_array();
            b.set_member_name("isError"); b.add_boolean_value(is_error);
            b.end_object();
            return b.get_root();
        }

        private static string _result_response(Json.Node id_node, Json.Node result_node) {
            var root = new Json.Object();
            root.set_string_member("jsonrpc", "2.0");
            root.set_member("id", id_node.copy());
            root.set_member("result", result_node);
            var n = new Json.Node(Json.NodeType.OBJECT);
            n.set_object(root);
            return _stringify_node(n, false);
        }

        private static string _error_response(Json.Node? id_node, int code, string message) {
            var root = new Json.Object();
            root.set_string_member("jsonrpc", "2.0");
            if (id_node != null) root.set_member("id", id_node.copy());
            else root.set_null_member("id");
            var err = new Json.Object();
            err.set_int_member("code", code);
            err.set_string_member("message", message);
            root.set_object_member("error", err);
            var n = new Json.Node(Json.NodeType.OBJECT);
            n.set_object(root);
            return _stringify_node(n, false);
        }

        private static string _stringify_node(Json.Node node, bool pretty) {
            var gen = new Json.Generator();
            gen.set_root(node);
            gen.pretty = pretty;
            gen.indent = 2;
            return gen.to_data(null);
        }
    }
}
