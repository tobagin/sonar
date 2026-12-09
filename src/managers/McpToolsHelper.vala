/*
 * Tool schema registry, wait/search/diff/forwarding/signature helpers, and ad-hoc sender for MCP.
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    /**
     * Modular helper implementing MCP tool definitions and inspection/HTTP tools.
     */
    public class McpToolsHelper : GLib.Object {

        internal static Json.Node tool_text_result(string text, bool is_error) {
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

        internal static string stringify_node(Json.Node node, bool pretty) {
            var gen = new Json.Generator();
            gen.set_root(node);
            gen.pretty = pretty;
            gen.indent = 2;
            return gen.to_data(null);
        }

        internal static string? get_opt_string(Json.Object args, string key) {
            if (!args.has_member(key) || args.get_null_member(key)) return null;
            var node = args.get_member(key);
            if (node.get_node_type() != Json.NodeType.VALUE || node.get_value_type() != typeof(string)) {
                return null;
            }
            return node.get_string();
        }

        internal static bool get_opt_bool(Json.Object args, string key, bool fallback) {
            if (!args.has_member(key) || args.get_null_member(key)) return fallback;
            var node = args.get_member(key);
            if (node.get_node_type() == Json.NodeType.VALUE && node.get_value_type() == typeof(bool)) {
                return node.get_boolean();
            }
            return fallback;
        }

        internal static int get_opt_int(Json.Object args, string key, int fallback) {
            if (!args.has_member(key) || args.get_null_member(key)) return fallback;
            var node = args.get_member(key);
            if (node.get_node_type() == Json.NodeType.VALUE && node.get_value_type() == typeof(int64)) {
                return (int) node.get_int();
            }
            return fallback;
        }

        internal static bool resolve_redact(Json.Object args, bool redact_default) {
            return get_opt_bool(args, "redact", redact_default);
        }

        internal static bool matches_query(WebhookRequest req, string query_lower, bool redact) {
            var target = redact ? PrivacyRedactor.redact_request(req) : req;
            if (target.method.down().contains(query_lower) ||
                target.path.down().contains(query_lower) ||
                (target.provider ?? "").down().contains(query_lower) ||
                (target.event_type ?? "").down().contains(query_lower) ||
                target.body.down().contains(query_lower)) {
                return true;
            }
            bool matched_header = false;
            target.headers.foreach((k, v) => {
                if (!matched_header && (k.down().contains(query_lower) || v.down().contains(query_lower))) {
                    matched_header = true;
                }
            });
            return matched_header;
        }

        internal static Json.Node build_tools_list(bool read_only_mode) {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("tools");
            b.begin_array();

            _add_tool_def(b, "list_requests", "List captured webhooks with optional filters and full-text search",
                { "method", "path", "provider", "event_type", "query", "starred_only", "limit" });
            _add_tool_def(b, "get_request", "Get full details for a captured webhook by id", { "id", "redact" });
            _add_tool_def(b, "wait_for_request", "Wait for the next matching incoming webhook up to timeout_seconds",
                { "path", "method", "provider", "event_type", "timeout_seconds", "redact" });
            _add_tool_def(b, "diff_requests", "Compare headers, query params, and JSON body of two captured requests",
                { "id_a", "id_b", "redact" });
            _add_tool_def(b, "verify_signature", "Verify a captured webhook signature against saved profiles",
                { "request_id", "profile_name" });
            _add_tool_def(b, "list_mock_rules", "List configured mock response rules", {});
            _add_tool_def(b, "infer_schema", "Infer JSON Schema from captured payloads by path or request_id",
                { "path", "request_id" });
            _add_tool_def(b, "generate_types", "Generate typed structs (TypeScript, Python, Go, Rust, Vala)",
                { "request_id", "language", "root_name" });
            _add_tool_def(b, "get_tunnel_status", "Get active tunnel provider status and public URL", {});
            _add_tool_def(b, "list_tunnel_providers", "List tunnel providers with availability, versions, and config", {});
            _add_tool_def(b, "get_forwarding_status", "Get webhook forwarding settings, default URLs, and routing rules", {});

            if (!read_only_mode) {
                _add_tool_def(b, "replay_request", "Replay a captured webhook to a target URL",
                    { "id", "target_url", "method", "body" });
                _add_tool_def(b, "send_request", "Send an ad-hoc HTTP webhook request to a URL",
                    { "url", "method", "headers", "body", "content_type" });
                _add_tool_def(b, "clear_requests", "Clear all live captured requests from the window", {});
                _add_tool_def(b, "upsert_mock_rule", "Create or update a mock or chaos response rule",
                    { "id", "name", "enabled", "method_pattern", "path_pattern", "status_code",
                      "content_type", "body", "delay_ms", "chaos_fail_count", "chaos_status_code", "allow_forwarding" });
                _add_tool_def(b, "delete_mock_rule", "Delete a mock response rule by id", { "id" });
                _add_tool_def(b, "switch_tunnel_provider", "Switch the active tunnel provider when stopped", { "provider" });
                _add_tool_def(b, "configure_tunnel_provider", "Configure ngrok or Tailscale options without exposing secrets",
                    { "provider", "auth_token", "domain", "region", "hostname", "auth_key", "logout" });
                _add_tool_def(b, "start_tunnel", "Start the active or requested tunnel provider", { "provider" });
                _add_tool_def(b, "stop_tunnel", "Stop the currently active tunnel", {});
            }

            b.end_array();
            b.end_object();
            return b.get_root();
        }

        private static string _prop_type(string prop) {
            if (prop == "limit" || prop == "status_code" || prop == "timeout_seconds" ||
                prop == "delay_ms" || prop == "chaos_fail_count" || prop == "chaos_status_code") {
                return "integer";
            }
            if (prop == "starred_only" || prop == "redact" || prop == "enabled" ||
                prop == "allow_forwarding" || prop == "logout") {
                return "boolean";
            }
            if (prop == "headers") {
                return "object";
            }
            return "string";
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
                b.add_string_value(_prop_type(p));
                b.end_object();
            }
            b.end_object();
            b.end_object();
            b.end_object();
        }

        internal static async Json.Node wait_for_request_async(
            RequestStorage? live_storage,
            Json.Object args,
            bool redact_default
        ) {
            if (live_storage == null) {
                return tool_text_result("wait_for_request requires a live Sonar session", true);
            }

            string? path_f = get_opt_string(args, "path");
            string? method_f = get_opt_string(args, "method");
            if (method_f != null) method_f = method_f.up().strip();
            string? provider_f = get_opt_string(args, "provider");
            if (provider_f != null) provider_f = provider_f.down().strip();
            string? event_f = get_opt_string(args, "event_type");
            if (event_f != null) event_f = event_f.down().strip();

            int timeout_s = get_opt_int(args, "timeout_seconds", 15);
            if (timeout_s < 1) timeout_s = 1;
            if (timeout_s > 60) timeout_s = 60;
            bool redact = resolve_redact(args, redact_default);

            WebhookRequest? matched = null;
            bool finished = false;
            ulong sig_id = 0;
            uint timer_id = 0;

            sig_id = live_storage.request_added.connect((req) => {
                if (finished) return;
                if (method_f != null && method_f.length > 0 && req.method.up() != method_f) return;
                if (path_f != null && path_f.length > 0 && !PatternSpec.match_simple(path_f, req.path)) return;
                if (provider_f != null && provider_f.length > 0 && (req.provider ?? "").down() != provider_f) return;
                if (event_f != null && event_f.length > 0 && !PatternSpec.match_simple(event_f, (req.event_type ?? "").down())) return;

                finished = true;
                matched = req;
                if (sig_id != 0) { live_storage.disconnect(sig_id); sig_id = 0; }
                if (timer_id != 0) { Source.remove(timer_id); timer_id = 0; }
                wait_for_request_async.callback();
            });

            timer_id = Timeout.add_seconds((uint) timeout_s, () => {
                timer_id = 0;
                if (!finished) {
                    finished = true;
                    if (sig_id != 0) { live_storage.disconnect(sig_id); sig_id = 0; }
                    wait_for_request_async.callback();
                }
                return Source.REMOVE;
            });

            yield;

            if (sig_id != 0) { live_storage.disconnect(sig_id); sig_id = 0; }
            if (timer_id != 0) { Source.remove(timer_id); timer_id = 0; }

            var b = new Json.Builder();
            b.begin_object();
            if (matched != null) {
                var out_req = redact ? PrivacyRedactor.redact_request(matched) : matched;
                b.set_member_name("matched"); b.add_boolean_value(true);
                b.set_member_name("request"); b.add_value(out_req.to_json());
            } else {
                b.set_member_name("matched"); b.add_boolean_value(false);
                b.set_member_name("timeout_seconds"); b.add_int_value(timeout_s);
            }
            b.end_object();
            return tool_text_result(stringify_node(b.get_root(), true), false);
        }

        internal static Json.Node get_forwarding_status(WebhookServer? live_server, string? data_dir) {
            var b = new Json.Builder();
            b.begin_object();
            if (live_server != null) {
                b.set_member_name("enabled"); b.add_boolean_value(live_server.is_forwarding_enabled());
                b.set_member_name("preserve_method"); b.add_boolean_value(live_server.get_preserve_method());
                b.set_member_name("forward_headers"); b.add_boolean_value(live_server.get_forward_headers());
                b.set_member_name("default_urls");
                b.begin_array();
                foreach (var u in live_server.get_forward_urls()) b.add_string_value(u);
                b.end_array();
                b.set_member_name("rules");
                b.begin_array();
                foreach (var r in live_server.forwarding_manager.get_rules()) b.add_value(r.to_json());
                b.end_array();
            } else {
                var fm = new ForwardingManager(data_dir);
                b.set_member_name("enabled"); b.add_boolean_value(false);
                b.set_member_name("preserve_method"); b.add_boolean_value(true);
                b.set_member_name("forward_headers"); b.add_boolean_value(true);
                b.set_member_name("default_urls"); b.begin_array(); b.end_array();
                b.set_member_name("rules");
                b.begin_array();
                foreach (var r in fm.get_rules()) b.add_value(r.to_json());
                b.end_array();
            }
            b.end_object();
            return tool_text_result(stringify_node(b.get_root(), true), false);
        }

        internal static Json.Node verify_signature(WebhookRequest req, SignatureProfileManager mgr, string? profile_name) {
            SignatureProfile? chosen = null;
            if (profile_name != null && profile_name.strip().length > 0) {
                string target = profile_name.strip().down();
                foreach (var p in mgr.get_profiles()) {
                    if (p.name.down() == target || p.id == profile_name.strip()) { chosen = p; break; }
                }
                if (chosen == null) return tool_text_result(@"Signature profile '$profile_name' not found", true);
            } else {
                SignatureProfile? fallback = null;
                foreach (var p in mgr.get_profiles()) {
                    if (!p.enabled) continue;
                    string pat = p.path_pattern.strip();
                    if (pat.length > 0 && pat != "*" && !PatternSpec.match_simple(pat, req.path)) continue;
                    if (fallback == null) fallback = p;
                    if (_lookup_header_ci(req.headers, p.header_name) != null) { chosen = p; break; }
                }
                if (chosen == null) chosen = fallback;
            }

            string status = "no_matching_profile";
            bool verified = false;
            bool header_present = false;
            if (chosen != null) {
                string? sig = _lookup_header_ci(req.headers, chosen.header_name);
                header_present = (sig != null && sig.length > 0);
                string? secret = mgr.get_cached_secret(chosen.id);
                if (!header_present) status = "missing_header";
                else if (secret == null || secret.length == 0) status = "missing_secret";
                else {
                    verified = SignatureProfileManager.evaluate_profile(chosen, req.body, sig, secret);
                    status = verified ? "valid" : "invalid";
                }
            }

            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("request_id"); b.add_string_value(req.id);
            b.set_member_name("verified"); b.add_boolean_value(verified);
            b.set_member_name("status"); b.add_string_value(status);
            b.set_member_name("header_present"); b.add_boolean_value(header_present);
            b.set_member_name("profile_name"); if (chosen != null) b.add_string_value(chosen.name); else b.add_null_value();
            b.set_member_name("provider"); if (chosen != null) b.add_string_value(chosen.provider); else b.add_null_value();
            b.set_member_name("header_name"); if (chosen != null) b.add_string_value(chosen.header_name); else b.add_null_value();
            b.set_member_name("available_profiles");
            b.begin_array();
            foreach (var p in mgr.get_profiles()) {
                string? sec = mgr.get_cached_secret(p.id);
                b.begin_object();
                b.set_member_name("id"); b.add_string_value(p.id);
                b.set_member_name("name"); b.add_string_value(p.name);
                b.set_member_name("provider"); b.add_string_value(p.provider);
                b.set_member_name("path_pattern"); b.add_string_value(p.path_pattern);
                b.set_member_name("header_name"); b.add_string_value(p.header_name);
                b.set_member_name("enabled"); b.add_boolean_value(p.enabled);
                b.set_member_name("has_secret"); b.add_boolean_value(sec != null && sec.length > 0);
                b.end_object();
            }
            b.end_array();
            b.end_object();
            return tool_text_result(stringify_node(b.get_root(), true), false);
        }

        private static string? _lookup_header_ci(HashTable<string, string> headers, string name) {
            string target = name.down();
            string? found = null;
            headers.foreach((k, v) => {
                if (found == null && k.down() == target) found = v;
            });
            return found;
        }

        internal static async Json.Node send_request_async(Json.Object args) {
            string? url = get_opt_string(args, "url");
            if (url == null || url.strip().length == 0) {
                return tool_text_result("Missing required argument 'url'", true);
            }
            string? val_err;
            if (!ValidationUtils.validate_forward_url(url.strip(), true, out val_err)) {
                return tool_text_result(@"Invalid url: $(val_err ?? "disallowed")", true);
            }

            string raw_method = get_opt_string(args, "method") ?? "POST";
            string method;
            string? m_err;
            if (!ValidationUtils.validate_method(raw_method, out method, out m_err)) {
                return tool_text_result(m_err ?? "Invalid HTTP method", true);
            }

            string content_type = get_opt_string(args, "content_type") ?? "application/json";
            string body = get_opt_string(args, "body") ?? "";

            int64 start_us = get_monotonic_time();
            try {
                var session = new Soup.Session();
                session.timeout = 10;
                var msg = new Soup.Message(method, url.strip());
                if (args.has_member("headers") && !args.get_null_member("headers") &&
                    args.get_member("headers").get_node_type() == Json.NodeType.OBJECT) {
                    var hdrs = args.get_object_member("headers");
                    foreach (unowned string hk in hdrs.get_members()) {
                        string lower = hk.down();
                        if (lower == "host" || lower == "content-length") continue;
                        string? hv = get_opt_string(hdrs, hk);
                        if (hv != null) {
                            if (lower == "content-type") content_type = hv;
                            msg.request_headers.replace(hk, hv);
                        }
                    }
                }
                if (body.length > 0 && method != "GET" && method != "HEAD") {
                    msg.set_request_body_from_bytes(content_type, new Bytes(body.data));
                }
                Bytes resp = yield session.send_and_read_async(msg, Priority.DEFAULT, null);
                int64 latency_ms = (get_monotonic_time() - start_us) / 1000;

                var b = new Json.Builder();
                b.begin_object();
                b.set_member_name("status_code"); b.add_int_value((int64) msg.status_code);
                b.set_member_name("latency_ms"); b.add_int_value(latency_ms);
                b.set_member_name("response_headers");
                b.begin_object();
                msg.get_response_headers().foreach((k, v) => {
                    b.set_member_name(k); b.add_string_value(v);
                });
                b.end_object();
                b.set_member_name("response_body"); b.add_string_value(_bytes_to_utf8(resp));
                b.end_object();
                return tool_text_result(stringify_node(b.get_root(), true), false);
            } catch (Error e) {
                return tool_text_result(@"Send failed: $(e.message)", true);
            }
        }

        internal static Json.Node clear_requests(RequestStorage storage) {
            int cleared = storage.count();
            storage.clear();
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("cleared"); b.add_boolean_value(true);
            b.set_member_name("cleared_count"); b.add_int_value(cleared);
            b.end_object();
            return tool_text_result(stringify_node(b.get_root(), true), false);
        }

        private static string _bytes_to_utf8(Bytes? raw) {
            if (raw == null || raw.get_size() == 0) return "";
            unowned uint8[] data = raw.get_data();
            var buf = new uint8[data.length + 1];
            Memory.copy(buf, data, data.length);
            buf[data.length] = 0;
            string s = (string) buf;
            return s.validate() ? s : Base64.encode(data);
        }
    }
}
