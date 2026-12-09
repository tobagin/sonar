/*
 * Model Context Protocol (MCP) JSON-RPC 2.0 request handler and tool dispatcher.
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    /**
     * Exposes captured webhooks, replay, mock rules, tunnel state, schemas,
     * and codegen to coding agents over Streamable HTTP JSON-RPC 2.0.
     */
    public class McpServer : GLib.Object {
        private string? data_dir;
        private RequestStorage? live_storage = null;
        private MockManager? live_mock_manager = null;
        private TunnelManager? live_tunnel_manager = null;
        private WebhookServer? live_server = null;

        public bool read_only { get; set; default = false; }
        public bool redact_default { get; set; default = false; }

        public signal void tool_called(string tool_name, bool success, string summary);

        public McpServer(owned string? data_dir = null) {
            this.data_dir = data_dir;
        }

        public McpServer.live(RequestStorage storage,
                              MockManager mock_manager,
                              TunnelManager? tunnel_manager = null,
                              WebhookServer? webhook_server = null) {
            this.live_storage = storage;
            this.live_mock_manager = mock_manager;
            this.live_tunnel_manager = tunnel_manager;
            this.live_server = webhook_server;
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
                return _result_response(id_node, McpToolsHelper.build_tools_list(this.read_only));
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

        private static bool _is_write_tool(string name) {
            return name == "replay_request" || name == "send_request" || name == "clear_requests" ||
                   name == "upsert_mock_rule" || name == "delete_mock_rule" ||
                   name == "switch_tunnel_provider" || name == "configure_tunnel_provider" ||
                   name == "start_tunnel" || name == "stop_tunnel";
        }

        private async Json.Node _dispatch_tool_async(string name, Json.Object args) {
            Json.Node res_node;
            if (this.read_only && _is_write_tool(name)) {
                res_node = McpToolsHelper.tool_text_result("MCP server is in read-only mode", true);
                tool_called(name, false, "Blocked in read-only mode");
                return res_node;
            }

            switch (name) {
                case "list_requests": res_node = this._tool_list_requests(args); break;
                case "get_request": res_node = this._tool_get_request(args); break;
                case "wait_for_request":
                    res_node = yield McpToolsHelper.wait_for_request_async(this.live_storage, args, this.redact_default);
                    break;
                case "diff_requests": res_node = this._tool_diff_requests(args); break;
                case "verify_signature": res_node = this._tool_verify_signature(args); break;
                case "list_mock_rules": res_node = this._tool_list_mock_rules(); break;
                case "infer_schema": res_node = this._tool_infer_schema(args); break;
                case "generate_types": res_node = this._tool_generate_types(args); break;
                case "get_tunnel_status": res_node = McpTunnelHelper.get_tunnel_status(this.live_tunnel_manager); break;
                case "list_tunnel_providers": res_node = McpTunnelHelper.list_tunnel_providers(this.live_tunnel_manager); break;
                case "get_forwarding_status": res_node = McpToolsHelper.get_forwarding_status(this.live_server, this.data_dir); break;
                case "replay_request": res_node = yield this._tool_replay_request_async(args); break;
                case "send_request": res_node = yield McpToolsHelper.send_request_async(args); break;
                case "clear_requests": res_node = McpToolsHelper.clear_requests(this._open_storage()); break;
                case "upsert_mock_rule": res_node = this._tool_upsert_mock_rule(args); break;
                case "delete_mock_rule": res_node = this._tool_delete_mock_rule(args); break;
                case "switch_tunnel_provider": res_node = McpTunnelHelper.switch_tunnel_provider(this.live_tunnel_manager, args); break;
                case "configure_tunnel_provider":
                    res_node = yield McpTunnelHelper.configure_tunnel_provider_async(this.live_tunnel_manager, args);
                    break;
                case "start_tunnel":
                    res_node = yield McpTunnelHelper.start_tunnel_async(this.live_tunnel_manager, this.live_server, args);
                    break;
                case "stop_tunnel": res_node = McpTunnelHelper.stop_tunnel(this.live_tunnel_manager); break;
                default:
                    res_node = McpToolsHelper.tool_text_result(@"Unknown tool: $name", true);
                    break;
            }

            bool is_err = _extract_is_error(res_node);
            string summary = is_err ? _extract_first_line(res_node) : _summarize_tool_call(name, args);
            tool_called(name, !is_err, summary);
            return res_node;
        }

        private static bool _extract_is_error(Json.Node res_node) {
            var obj = res_node.get_object();
            return obj != null && obj.has_member("isError") && obj.get_boolean_member("isError");
        }

        private static string _extract_first_line(Json.Node res_node) {
            var obj = res_node.get_object();
            if (obj != null && obj.has_member("content")) {
                var arr = obj.get_array_member("content");
                if (arr != null && arr.get_length() > 0) {
                    var item = arr.get_object_element(0);
                    if (item != null && item.has_member("text")) {
                        string t = item.get_string_member("text").strip();
                        return t.length > 72 ? t.substring(0, 69) + "..." : t;
                    }
                }
            }
            return "Error";
        }

        private static string _summarize_tool_call(string name, Json.Object args) {
            switch (name) {
                case "get_request":
                    string? gid = McpToolsHelper.get_opt_string(args, "id");
                    return gid != null ? @"Fetched request $gid" : "Fetched request";
                case "wait_for_request":
                    return "Waited for matching request";
                case "diff_requests":
                    return "Compared two requests";
                case "verify_signature":
                    return "Verified webhook signature";
                case "replay_request":
                    string? rurl = McpToolsHelper.get_opt_string(args, "target_url");
                    return rurl != null ? @"Replayed to $rurl" : "Replayed request";
                case "send_request":
                    string? surl = McpToolsHelper.get_opt_string(args, "url");
                    return surl != null ? @"Sent request to $surl" : "Sent HTTP request";
                case "clear_requests":
                    return "Cleared live requests";
                case "upsert_mock_rule":
                    string? mname = McpToolsHelper.get_opt_string(args, "name");
                    return mname != null ? @"Saved rule $mname" : "Saved mock rule";
                case "delete_mock_rule":
                    string? did = McpToolsHelper.get_opt_string(args, "id");
                    return did != null ? @"Deleted rule $did" : "Deleted mock rule";
                case "infer_schema":
                    string? spath = McpToolsHelper.get_opt_string(args, "path");
                    return spath != null ? @"Inferred schema for $spath" : "Inferred JSON schema";
                case "generate_types":
                    string? lang = McpToolsHelper.get_opt_string(args, "language");
                    return lang != null ? @"Generated $lang types" : "Generated typed code";
                case "list_tunnel_providers":
                    return "Listed tunnel providers";
                case "get_forwarding_status":
                    return "Read forwarding status";
                case "switch_tunnel_provider":
                    string? spid = McpToolsHelper.get_opt_string(args, "provider");
                    return spid != null ? @"Switched provider to $spid" : "Switched tunnel provider";
                case "configure_tunnel_provider":
                    string? cpid = McpToolsHelper.get_opt_string(args, "provider");
                    return cpid != null ? @"Configured $cpid provider" : "Configured tunnel provider";
                case "start_tunnel":
                    return "Started tunnel";
                case "stop_tunnel":
                    return "Stopped tunnel";
                default:
                    return name.replace("_", " ");
            }
        }

        private RequestStorage _open_storage() { return this.live_storage ?? new RequestStorage(1000, this.data_dir); }
        private MockManager _open_mock_manager() { return this.live_mock_manager ?? new MockManager(this.data_dir); }
        private WebhookRequest? _find_request(RequestStorage storage, string id) {
            return storage.get_request_by_id(id) ?? storage.get_history_request_by_id(id);
        }

        private Gee.ArrayList<WebhookRequest> _collect_all_requests(RequestStorage storage) {
            var all = new Gee.ArrayList<WebhookRequest>();
            var seen = new Gee.HashSet<string>();

            var live = storage.get_requests();
            for (int i = live.size - 1; i >= 0; i--) {
                var r = live.get(i);
                if (!seen.contains(r.id)) {
                    seen.add(r.id);
                    all.add(r);
                }
            }
            foreach (var r in storage.get_history()) {
                if (!seen.contains(r.id)) {
                    seen.add(r.id);
                    all.add(r);
                }
            }
            return all;
        }

        private Json.Node _tool_list_requests(Json.Object args) {
            var storage = this._open_storage();
            string? raw_method = McpToolsHelper.get_opt_string(args, "method");
            string? method_f = raw_method != null ? raw_method.up() : null;
            string? path_f = McpToolsHelper.get_opt_string(args, "path");
            string? raw_provider = McpToolsHelper.get_opt_string(args, "provider");
            string? provider_f = raw_provider != null ? raw_provider.down() : null;
            string? raw_event = McpToolsHelper.get_opt_string(args, "event_type");
            string? event_f = raw_event != null ? raw_event.down().strip() : null;
            string? raw_query = McpToolsHelper.get_opt_string(args, "query");
            string? query_lower = (raw_query != null && raw_query.strip().length > 0) ? raw_query.strip().down() : null;
            bool starred_only = McpToolsHelper.get_opt_bool(args, "starred_only", false);
            int limit = McpToolsHelper.get_opt_int(args, "limit", 25);

            var b = new Json.Builder();
            b.begin_array();
            int count = 0;
            foreach (var r in this._collect_all_requests(storage)) {
                if (method_f != null && method_f.length > 0 && r.method.up() != method_f) continue;
                if (path_f != null && path_f.length > 0 && !PatternSpec.match_simple(path_f, r.path)) continue;
                if (provider_f != null && provider_f.length > 0 && (r.provider ?? "").down() != provider_f) continue;
                if (event_f != null && event_f.length > 0 && !PatternSpec.match_simple(event_f, (r.event_type ?? "").down())) continue;
                if (query_lower != null && !McpToolsHelper.matches_query(r, query_lower, this.redact_default)) continue;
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
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        private Json.Node _tool_get_request(Json.Object args) {
            string? id = McpToolsHelper.get_opt_string(args, "id");
            if (id == null || id.length == 0) {
                return McpToolsHelper.tool_text_result("Missing required argument 'id'", true);
            }
            var req = this._find_request(this._open_storage(), id);
            if (req == null) return McpToolsHelper.tool_text_result(@"Request '$id' not found", true);
            bool redact = McpToolsHelper.resolve_redact(args, this.redact_default);
            var out_req = redact ? PrivacyRedactor.redact_request(req) : req;
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(out_req.to_json(), true), false);
        }

        private Json.Node _tool_diff_requests(Json.Object args) {
            string? id_a = McpToolsHelper.get_opt_string(args, "id_a");
            string? id_b = McpToolsHelper.get_opt_string(args, "id_b");
            if (id_a == null || id_a.length == 0 || id_b == null || id_b.length == 0) {
                return McpToolsHelper.tool_text_result("Missing 'id_a' or 'id_b'", true);
            }
            var storage = this._open_storage();
            bool redact = McpToolsHelper.resolve_redact(args, this.redact_default);
            return McpDiffHelper.diff_requests(
                this._find_request(storage, id_a), id_a,
                this._find_request(storage, id_b), id_b,
                redact
            );
        }

        private Json.Node _tool_verify_signature(Json.Object args) {
            string? req_id = McpToolsHelper.get_opt_string(args, "request_id");
            if (req_id == null || req_id.length == 0) {
                return McpToolsHelper.tool_text_result("Missing required argument 'request_id'", true);
            }
            var req = this._find_request(this._open_storage(), req_id);
            if (req == null) return McpToolsHelper.tool_text_result(@"Request '$req_id' not found", true);
            var mgr = this.live_server != null
                ? this.live_server.signature_manager
                : new SignatureProfileManager(this.data_dir);
            return McpToolsHelper.verify_signature(req, mgr, McpToolsHelper.get_opt_string(args, "profile_name"));
        }

        private async Json.Node _tool_replay_request_async(Json.Object args) {
            string? id = McpToolsHelper.get_opt_string(args, "id");
            string? target_url = McpToolsHelper.get_opt_string(args, "target_url");
            if (id == null || target_url == null) {
                return McpToolsHelper.tool_text_result("Missing 'id' or 'target_url'", true);
            }
            var req = this._find_request(this._open_storage(), id);
            if (req == null) return McpToolsHelper.tool_text_result(@"Request '$id' not found", true);

            string? val_err;
            if (!ValidationUtils.validate_forward_url(target_url, true, out val_err)) {
                return McpToolsHelper.tool_text_result(@"Invalid target_url: $(val_err ?? "disallowed")", true);
            }

            string method = McpToolsHelper.get_opt_string(args, "method") ?? req.method;
            method = method.up();
            string body = McpToolsHelper.get_opt_string(args, "body") ?? req.body;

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
                return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
            } catch (Error e) {
                return McpToolsHelper.tool_text_result(@"Replay failed: $(e.message)", true);
            }
        }

        private Json.Node _tool_list_mock_rules() {
            var mm = this._open_mock_manager();
            var b = new Json.Builder();
            b.begin_array();
            foreach (var r in mm.rules) b.add_value(r.to_json());
            b.end_array();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        private Json.Node _tool_upsert_mock_rule(Json.Object args) {
            var mm = this._open_mock_manager();
            MockRule? rule = null;
            string? rid = McpToolsHelper.get_opt_string(args, "id");
            if (rid != null) {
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
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(rule.to_json(), true), false);
        }

        private Json.Node _tool_delete_mock_rule(Json.Object args) {
            string? id = McpToolsHelper.get_opt_string(args, "id");
            if (id == null) return McpToolsHelper.tool_text_result("Missing 'id'", true);
            var mm = this._open_mock_manager();
            mm.remove_rule(id);
            return McpToolsHelper.tool_text_result(@"Deleted mock rule '$id'", false);
        }

        private Json.Node _tool_infer_schema(Json.Object args) {
            var storage = this._open_storage();
            var matching = new Gee.ArrayList<WebhookRequest>();
            string? rid = McpToolsHelper.get_opt_string(args, "request_id");
            string? p = McpToolsHelper.get_opt_string(args, "path");
            if (rid != null) {
                var r = this._find_request(storage, rid);
                if (r != null) matching.add(r);
            } else if (p != null) {
                foreach (var r in this._collect_all_requests(storage)) {
                    if (r.path == p) matching.add(r);
                }
            }
            if (matching.size == 0) return McpToolsHelper.tool_text_result("No matching requests found", true);
            string? schema = SchemaAnalyzer.infer_schema_for_requests(matching);
            if (schema == null) return McpToolsHelper.tool_text_result("Matching requests do not contain valid JSON payloads", true);
            return McpToolsHelper.tool_text_result(schema, false);
        }

        private Json.Node _tool_generate_types(Json.Object args) {
            string? rid = McpToolsHelper.get_opt_string(args, "request_id");
            if (rid == null) return McpToolsHelper.tool_text_result("Missing 'request_id'", true);
            var req = this._find_request(this._open_storage(), rid);
            if (req == null) return McpToolsHelper.tool_text_result("Request not found", true);
            string lang_str = McpToolsHelper.get_opt_string(args, "language") ?? "typescript";
            string root_name = McpToolsHelper.get_opt_string(args, "root_name") ?? "WebhookPayload";
            try {
                string code = CodeGenerator.generate(req.body, TargetLanguage.from_name(lang_str), root_name);
                return McpToolsHelper.tool_text_result(code, false);
            } catch (Error e) {
                return McpToolsHelper.tool_text_result(@"Code generation failed: $(e.message)", true);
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

        private static string _result_response(Json.Node id_node, Json.Node result_node) {
            var root = new Json.Object();
            root.set_string_member("jsonrpc", "2.0");
            root.set_member("id", id_node.copy());
            root.set_member("result", result_node);
            var n = new Json.Node(Json.NodeType.OBJECT);
            n.set_object(root);
            return McpToolsHelper.stringify_node(n, false);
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
            return McpToolsHelper.stringify_node(n, false);
        }
    }
}
