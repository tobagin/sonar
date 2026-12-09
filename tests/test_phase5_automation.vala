using GLib;
using Sonar;
using Soup;
using Json;

private void cleanup_dir(string path) {
    try {
        var dir = File.new_for_path(path);
        var enumerator = dir.enumerate_children("standard::name", FileQueryInfoFlags.NONE);
        FileInfo? info;
        while ((info = enumerator.next_file()) != null) {
            dir.get_child(info.get_name()).delete();
        }
        dir.delete();
    } catch (Error e) {
    }
}

private string make_tmp_dir(string prefix) {
    try {
        return DirUtils.make_tmp(prefix + "-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }
}

public void test_path_based_forwarding_and_result_capture() {
    string tmp_dir = make_tmp_dir("sonar-phase5-fwd");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);
    server.set_forwarding_enabled(true);

    // Downstream mock target server receiving /stripe/* forwarded webhooks
    var downstream = new Soup.Server("server-header", "Downstream-Test");
    bool downstream_hit = false;
    string downstream_body = "";
    downstream.add_handler("/stripe-target", (s, msg, path, q) => {
        downstream_hit = true;
        var b = msg.get_request_body();
        if (b != null && b.length > 0) downstream_body = (string) b.data;
        msg.set_status(201, null);
        msg.set_response("application/json", Soup.MemoryUse.COPY, "{\"forwarded\":true}".data);
    });

    server.forwarding_manager.add_rule(new ForwardRule.with_details(
        "Stripe Local", "/stripe/*", "http://127.0.0.1:18121/stripe-target"
    ));

    try {
        downstream.listen(new InetSocketAddress.from_string("127.0.0.1", 18121), 0);
        server.start(18120, "127.0.0.1");

        var loop = new MainLoop();
        WebhookRequest? completed_req = null;
        server.request_forwarded.connect((req) => {
            completed_req = req;
            loop.quit();
        });

        var session = new Soup.Session();
        var msg = new Soup.Message("POST", "http://127.0.0.1:18120/stripe/events");
        string payload = "{\"type\":\"charge.succeeded\"}";
        msg.set_request_body_from_bytes("application/json", new Bytes(payload.data));
        session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
            try { session.send_and_read_async.end(res); } catch (Error e) {}
        });

        uint timeout_id = Timeout.add_seconds(5, () => {
            loop.quit();
            Test.fail();
            return Source.REMOVE;
        });
        loop.run();
        Source.remove(timeout_id);

        server.stop();
        downstream.disconnect();

        assert(downstream_hit);
        assert(downstream_body == payload);
        assert(completed_req != null);
        assert(completed_req.forward_results.size == 1);
        var fres = completed_req.forward_results.get(0);
        assert(fres.rule_name == "Stripe Local");
        assert(fres.status_code == 201);
        assert(fres.latency_ms >= 0);
        assert(fres.response_preview.contains("\"forwarded\":true"));

        // Verify JSON serialization round-trip preserves forward_results
        var roundtrip = WebhookRequest.from_json(completed_req.to_json());
        assert(roundtrip != null && roundtrip.forward_results.size == 1);
        assert(roundtrip.forward_results.get(0).status_code == 201);
    } catch (Error e) {
        server.stop();
        downstream.disconnect();
        Test.fail();
    } finally {
        cleanup_dir(tmp_dir);
    }
}

public void test_schema_analyzer_and_drift() {
    string payload1 = """{"order_id": "550e8400-e29b-41d4-a716-446655440000", "amount": 42, "meta": {"ok": true}}""";
    string payload2 = """{"order_id": "550e8400-e29b-41d4-a716-446655440001", "amount": "42.00", "extra": 99}""";

    string? baseline = SchemaAnalyzer.infer_schema_from_json(payload1);
    assert(baseline != null);
    assert(baseline.contains("\"format\" : \"uuid\"") || baseline.contains("\"format\":\"uuid\""));

    var drifts = SchemaAnalyzer.detect_drift(baseline, payload2);
    bool saw_type_changed = false;
    bool saw_removed = false;
    bool saw_added = false;
    foreach (var d in drifts) {
        if (d.field_path == "amount" && d.kind == "type_changed") saw_type_changed = true;
        if (d.field_path == "meta" && d.kind == "removed") saw_removed = true;
        if (d.field_path == "extra" && d.kind == "added") saw_added = true;
    }
    assert(saw_type_changed);
    assert(saw_removed);
    assert(saw_added);
}

public void test_code_generator_languages() {
    string json = """{"event-id": "evt_1", "amount": 1999, "paid": true, "customer": {"email": "a@b.com"}}""";
    try {
        string ts = CodeGenerator.generate(json, TargetLanguage.TYPESCRIPT, "OrderEvent");
        assert(ts.contains("export interface OrderEvent"));
        assert(ts.contains("export interface Customer"));

        string py = CodeGenerator.generate(json, TargetLanguage.PYTHON, "OrderEvent");
        assert(py.contains("class OrderEvent(BaseModel):"));
        assert(py.contains("alias=\"event-id\""));

        string go = CodeGenerator.generate(json, TargetLanguage.GO, "OrderEvent");
        assert(go.contains("type OrderEvent struct"));
        assert(go.contains("json:\"event-id\""));

        string rs = CodeGenerator.generate(json, TargetLanguage.RUST, "OrderEvent");
        assert(rs.contains("pub struct OrderEvent"));
        assert(rs.contains("#[serde(rename = \"event-id\")]"));

        string vala = CodeGenerator.generate(json, TargetLanguage.VALA, "OrderEvent");
        assert(vala.contains("public class OrderEvent : GLib.Object"));

        string nested_json = """{"id":"evt_1","type":"payment_intent.succeeded","data":{"object":{"id":"pi_1","amount":4900}}}""";
        string nested_ts = CodeGenerator.generate(nested_json, TargetLanguage.TYPESCRIPT, "WebhookPayload");
        assert(nested_ts.contains("data: Data;"));
        assert(nested_ts.contains("object: Object;"));
        string nested_py = CodeGenerator.generate(nested_json, TargetLanguage.PYTHON, "WebhookPayload");
        assert(nested_py.contains("data: Data"));
    } catch (Error e) {
        Test.fail();
    }
}

public void test_mcp_server_json_rpc() {
    string tmp_dir = make_tmp_dir("sonar-phase5-mcp");
    var storage = new RequestStorage(100, tmp_dir);

    var req = new WebhookRequest.full(
        "POST", "/webhooks/github",
        new HashTable<string, string>(str_hash, str_equal),
        """{"action":"opened","number":7}""",
        new HashTable<string, string>(str_hash, str_equal),
        "application/json", 30
    );
    ProviderDetector.annotate_request(req);
    storage.add_request(req);

    // Downstream target for MCP replay_request check
    var replay_target = new Soup.Server("server-header", "Replay-Target");
    replay_target.add_handler("/replay", (s, msg, p, q) => {
        msg.set_status(202, null);
        msg.set_response("text/plain", Soup.MemoryUse.COPY, "replayed-ok".data);
    });
    try {
        replay_target.listen(new InetSocketAddress.from_string("127.0.0.1", 18122), 0);
    } catch (Error e) {
        Test.fail();
    }

    // McpServer JSON-RPC checks
    var mcp = new McpServer(tmp_dir);
    var loop = new MainLoop();
    _run_mcp_checks.begin(mcp, req.id, (obj, res) => {
        _run_mcp_checks.end(res);
        loop.quit();
    });
    uint tid = Timeout.add_seconds(5, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
    loop.run();
    Source.remove(tid);
    replay_target.disconnect();

    cleanup_dir(tmp_dir);
}

private async void _run_mcp_checks(McpServer mcp, string req_id) {
    string? init_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}""");
    assert(init_resp != null && init_resp.contains("sonar-mcp"));

    string? notif_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","method":"notifications/initialized"}""");
    assert(notif_resp == null);

    string? list_tools = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}""");
    assert(list_tools != null && list_tools.contains("replay_request") && list_tools.contains("generate_types"));

    string? list_reqs = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_requests","arguments":{"method":"POST"}}}""");
    assert(list_reqs != null && list_reqs.contains(req_id));

    string? replay_resp = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":31,\"method\":\"tools/call\",\"params\":{\"name\":\"replay_request\",\"arguments\":{\"id\":\"$req_id\",\"target_url\":\"http://127.0.0.1:18122/replay\"}}}");
    assert(replay_resp != null && replay_resp.contains("202") && replay_resp.contains("replayed-ok"));

    string? gen_types = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"generate_types\",\"arguments\":{\"request_id\":\"$req_id\",\"language\":\"rust\"}}}");
    assert(gen_types != null && gen_types.contains("pub struct WebhookPayload"));

    string? add_rule = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"upsert_mock_rule","arguments":{"name":"MCP Rule","path_pattern":"/mcp/*","status_code":202}}}""");
    assert(add_rule != null && add_rule.contains("MCP Rule"));
}

private string _read_msg_text(Soup.Message msg, Bytes? raw) {
    if (raw == null || raw.get_size() == 0) return "";
    unowned uint8[] data = raw.get_data();
    var buf = new uint8[data.length + 1];
    Memory.copy(buf, data, data.length);
    buf[data.length] = 0;
    return (string) buf;
}

private class McpHttpResp : GLib.Object {
    public uint status;
    public string? session_id;
    public string body;
}

private async McpHttpResp _post_mcp(Soup.Session session, string body, string? origin = null) throws Error {
    var msg = new Soup.Message("POST", "http://127.0.0.1:18125/mcp");
    if (origin != null) {
        msg.request_headers.append("Origin", origin);
    }
    msg.set_request_body_from_bytes("application/json", new Bytes(body.data));
    Bytes resp = yield session.send_and_read_async(msg, Priority.DEFAULT, null);
    var r = new McpHttpResp();
    r.status = msg.status_code;
    r.session_id = msg.get_response_headers().get_one("Mcp-Session-Id");
    r.body = _read_msg_text(msg, resp);
    return r;
}

public void test_mcp_http_server() {
    string tmp_dir = make_tmp_dir("sonar-phase5-http-mcp");
    var storage = new RequestStorage(100, tmp_dir);
    var req = new WebhookRequest.full(
        "POST", "/webhooks/github",
        new HashTable<string, string>(str_hash, str_equal),
        """{"action":"opened","number":9}""",
        new HashTable<string, string>(str_hash, str_equal),
        "application/json", 29
    );
    ProviderDetector.annotate_request(req);
    storage.add_request(req);

    var mock_mgr = new MockManager(tmp_dir);
    var tunnel_mgr = new TunnelManager(tmp_dir, false);
    var http_mcp = new McpHttpServer(storage, mock_mgr, tunnel_mgr);

    bool collision_caught = false;
    try {
        http_mcp.start(18125, 18125);
    } catch (Error e) {
        collision_caught = true;
    }
    assert(collision_caught);

    try {
        http_mcp.start(18125, 8000);
    } catch (Error e) {
        Test.fail();
    }
    assert(http_mcp.is_running);

    var loop = new MainLoop();
    _run_mcp_http_checks.begin(http_mcp, mock_mgr, req.id, (obj, res) => {
        _run_mcp_http_checks.end(res);
        loop.quit();
    });
    uint tid = Timeout.add_seconds(5, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
    loop.run();
    Source.remove(tid);

    http_mcp.stop();
    assert(!http_mcp.is_running);
    cleanup_dir(tmp_dir);
}

private async void _run_mcp_http_checks(McpHttpServer http_mcp, MockManager mock_mgr, string req_id) {
    var session = new Soup.Session();
    try {
        var health_msg = new Soup.Message("GET", "http://127.0.0.1:18125/health");
        Bytes health_bytes = yield session.send_and_read_async(health_msg, Priority.DEFAULT, null);
        assert(health_msg.status_code == 200);
        string health_text = _read_msg_text(health_msg, health_bytes);
        assert(health_text.contains("sonar-mcp"));

        var init_r = yield _post_mcp(session, """{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}""");
        assert(init_r.status == 200);
        assert(init_r.session_id != null && init_r.session_id.length > 0);
        assert(init_r.body.contains("sonar-mcp"));

        var notif_r = yield _post_mcp(session, """{"jsonrpc":"2.0","method":"notifications/initialized"}""");
        assert(notif_r.status == 202 && notif_r.body == "");

        var list_r = yield _post_mcp(session, """{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_requests","arguments":{}}}""");
        assert(list_r.status == 200 && list_r.body.contains(req_id));

        var tunnel_r = yield _post_mcp(session, """{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_tunnel_status","arguments":{}}}""");
        assert(tunnel_r.status == 200 && tunnel_r.body.contains("provider_id"));

        var rule_r = yield _post_mcp(session, """{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"upsert_mock_rule","arguments":{"name":"Live Rule","path_pattern":"/live/*","status_code":201}}}""");
        assert(rule_r.status == 200 && rule_r.body.contains("Live Rule"));
        assert(mock_mgr.rules.size == 1);

        http_mcp.read_only = true;
        var ro_tools = yield _post_mcp(session, """{"jsonrpc":"2.0","id":5,"method":"tools/list","params":{}}""");
        assert(ro_tools.status == 200 && !ro_tools.body.contains("upsert_mock_rule") && ro_tools.body.contains("get_tunnel_status"));

        var ro_blocked = yield _post_mcp(session, """{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"upsert_mock_rule","arguments":{"name":"Blocked"}}}""");
        assert(ro_blocked.status == 200 && ro_blocked.body.contains("read-only mode"));
        assert(mock_mgr.rules.size == 1);

        var evil_r = yield _post_mcp(session, """{"jsonrpc":"2.0","id":7,"method":"ping"}""", "https://evil.example");
        assert(evil_r.status == 403 && evil_r.body.contains("Forbidden origin"));
        assert(http_mcp.recent_activity.size > 0);
    } catch (Error e) {
        Test.fail();
    }
}

private string _compute_sha256_hex(string payload, string secret) {
    var hmac = new Hmac(ChecksumType.SHA256, secret.data);
    hmac.update(payload.data);
    return hmac.get_string();
}

private string _unwrap_mcp_text(string rpc_response) {
    try {
        var parser = new Json.Parser();
        parser.load_from_data(rpc_response);
        var root = parser.get_root().get_object();
        var res = root.get_object_member("result");
        var arr = res.get_array_member("content");
        return arr.get_object_element(0).get_string_member("text");
    } catch (Error e) {
        assert_not_reached();
    }
}

public void test_mcp_extended_tools() {
    string tmp_dir = make_tmp_dir("sonar-phase5-mcp-ext");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    server.forwarding_manager.add_rule(new ForwardRule.with_details(
        "Local App", "/webhooks/*", "http://127.0.0.1:18129/downstream"
    ));

    var sig_prof = new SignatureProfile.with_details(
        "GitHub Verify", "github", "X-Hub-Signature-256", "sha256=", "/webhooks/github"
    );
    server.signature_manager.add_profile(sig_prof);
    server.signature_manager.set_secret_in_memory(sig_prof.id, "whsec_test_123");

    var send_target = new Soup.Server("server-header", "Send-Target");
    send_target.add_handler("/send-test", (s, msg, p, q) => {
        msg.set_status(201, null);
        msg.set_response("application/json", Soup.MemoryUse.COPY, "{\"ok\":true}".data);
    });

    try {
        send_target.listen(new InetSocketAddress.from_string("127.0.0.1", 18129), 0);
        server.start(18128, "127.0.0.1");
    } catch (Error e) {
        Test.fail();
    }

    string body1 = """{"ref":"refs/heads/main","data":{"object":{"id":"pi_test_a","amount":100,"email":"alice@example.com"}}}""";
    var hdr1 = new HashTable<string, string>(str_hash, str_equal);
    hdr1.set("X-GitHub-Event", "push");
    hdr1.set("Authorization", "Bearer sk_test_secret999");
    hdr1.set("X-Hub-Signature-256", "sha256=" + _compute_sha256_hex(body1, "whsec_test_123"));
    var req1 = new WebhookRequest.full("POST", "/webhooks/github", hdr1, body1, new HashTable<string, string>(str_hash, str_equal), "application/json", body1.length);
    ProviderDetector.annotate_request(req1);
    storage.add_request(req1);

    string body2 = """{"ref":"refs/heads/dev","data":{"object":{"id":"pi_test_a","amount":250,"email":"bob@example.com"}}}""";
    var hdr2 = new HashTable<string, string>(str_hash, str_equal);
    hdr2.set("X-GitHub-Event", "pull_request");
    hdr2.set("Authorization", "Bearer sk_test_other888");
    hdr2.set("X-Custom", "newval");
    hdr2.set("X-Hub-Signature-256", "sha256=bad_signature_value");
    var req2 = new WebhookRequest.full("POST", "/webhooks/github", hdr2, body2, new HashTable<string, string>(str_hash, str_equal), "application/json", body2.length);
    ProviderDetector.annotate_request(req2);
    storage.add_request(req2);

    var tunnel_mgr = new TunnelManager(tmp_dir, false);
    var mcp = new McpServer.live(storage, server.mock_manager, tunnel_mgr, server);

    var loop = new MainLoop();
    _run_mcp_extended_checks.begin(mcp, storage, server, tunnel_mgr, req1.id, req2.id, (obj, res) => {
        _run_mcp_extended_checks.end(res);
        loop.quit();
    });
    uint tid = Timeout.add_seconds(10, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
    loop.run();
    Source.remove(tid);

    server.stop();
    send_target.disconnect();
    tunnel_mgr.kill_all();
    cleanup_dir(tmp_dir);
}

private async void _run_mcp_extended_checks(
    McpServer mcp,
    RequestStorage storage,
    WebhookServer server,
    TunnelManager tm,
    string id1,
    string id2
) {
    string? tl_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}""");
    assert(tl_resp != null && tl_resp.contains("delay_ms") && tl_resp.contains("chaos_fail_count"));
    try {
        var p = new Json.Parser();
        p.load_from_data(tl_resp);
        var tools = p.get_root().get_object().get_object_member("result").get_array_member("tools");
        assert(tools.get_length() == 20);
    } catch (Error e) {
        Test.fail();
    }

    mcp.read_only = true;
    string? ro_list = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}""");
    try {
        var p = new Json.Parser();
        p.load_from_data(ro_list);
        var tools = p.get_root().get_object().get_object_member("result").get_array_member("tools");
        assert(tools.get_length() == 11);
    } catch (Error e) {
        Test.fail();
    }
    string[] ro_writes = { "clear_requests", "start_tunnel", "stop_tunnel", "send_request", "switch_tunnel_provider", "configure_tunnel_provider" };
    foreach (string wt in ro_writes) {
        string? blk = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"$wt\",\"arguments\":{}}}");
        assert(blk != null && blk.contains("read-only mode"));
    }
    mcp.read_only = false;

    string? q_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_requests","arguments":{"query":"alice"}}}""");
    assert(q_resp != null && q_resp.contains(id1) && !q_resp.contains(id2));
    string? ev_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_requests","arguments":{"event_type":"pull_request"}}}""");
    assert(ev_resp != null && ev_resp.contains(id2) && !ev_resp.contains(id1));

    string? red_resp = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"tools/call\",\"params\":{\"name\":\"get_request\",\"arguments\":{\"id\":\"$id1\",\"redact\":true}}}");
    assert(red_resp != null && !red_resp.contains("sk_test_secret999") && !red_resp.contains("alice@example.com") && red_resp.contains("[REDACTED]"));

    mcp.redact_default = true;
    string? red_def = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"get_request\",\"arguments\":{\"id\":\"$id1\"}}}");
    assert(red_def != null && !red_def.contains("sk_test_secret999") && red_def.contains("[REDACTED]"));
    string? red_ovr = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"get_request\",\"arguments\":{\"id\":\"$id1\",\"redact\":false}}}");
    assert(red_ovr != null && red_ovr.contains("sk_test_secret999"));
    mcp.redact_default = false;

    var waited_req = new WebhookRequest.full("POST", "/webhooks/wait-hit", new HashTable<string, string>(str_hash, str_equal), "{\"ok\":1}", new HashTable<string, string>(str_hash, str_equal), "application/json", 8);
    Timeout.add(100, () => {
        storage.add_request(waited_req);
        return Source.REMOVE;
    });
    string? w_hit = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"wait_for_request","arguments":{"path":"/webhooks/wait-hit","method":"POST","timeout_seconds":5}}}""");
    assert(w_hit != null && _unwrap_mcp_text(w_hit).contains(waited_req.id) && _unwrap_mcp_text(w_hit).contains("\"matched\" : true"));

    string? w_miss = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"wait_for_request","arguments":{"path":"/webhooks/never","timeout_seconds":1}}}""");
    assert(w_miss != null && _unwrap_mcp_text(w_miss).contains("\"matched\" : false"));

    string? diff_resp = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"tools/call\",\"params\":{\"name\":\"diff_requests\",\"arguments\":{\"id_a\":\"$id1\",\"id_b\":\"$id2\",\"redact\":true}}}");
    string diff_txt = _unwrap_mcp_text(diff_resp);
    assert(diff_txt.contains("data.object.amount") && diff_txt.contains("X-Custom") && !diff_txt.contains("sk_test_secret999"));

    string? sig_ok = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":12,\"method\":\"tools/call\",\"params\":{\"name\":\"verify_signature\",\"arguments\":{\"request_id\":\"$id1\"}}}");
    string sig_ok_txt = _unwrap_mcp_text(sig_ok);
    assert(sig_ok_txt.contains("\"verified\" : true") && sig_ok_txt.contains("\"status\" : \"valid\"") && !sig_ok_txt.contains("whsec_test_123"));

    string? sig_bad = yield mcp.handle_json_rpc_async(@"{\"jsonrpc\":\"2.0\",\"id\":13,\"method\":\"tools/call\",\"params\":{\"name\":\"verify_signature\",\"arguments\":{\"request_id\":\"$id2\"}}}");
    string sig_bad_txt = _unwrap_mcp_text(sig_bad);
    assert(sig_bad_txt.contains("\"verified\" : false") && sig_bad_txt.contains("\"status\" : \"invalid\"") && !sig_bad_txt.contains("whsec_test_123"));

    string? fwd_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"get_forwarding_status","arguments":{}}}""");
    assert(fwd_resp != null && _unwrap_mcp_text(fwd_resp).contains("Local App"));

    string? send_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"send_request","arguments":{"url":"http://127.0.0.1:18129/send-test","method":"POST","headers":{"X-Agent":"mcp"},"body":"{\"hello\":true}"}}}""");
    assert(send_resp != null && _unwrap_mcp_text(send_resp).contains("201") && _unwrap_mcp_text(send_resp).contains("ok"));

    string? lp_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"list_tunnel_providers","arguments":{}}}""");
    assert(lp_resp != null && _unwrap_mcp_text(lp_resp).contains("cloudflared") && _unwrap_mcp_text(lp_resp).contains("local"));

    string? sw_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":17,"method":"tools/call","params":{"name":"switch_tunnel_provider","arguments":{"provider":"local"}}}""");
    assert(sw_resp != null && tm.get_active_provider_id() == "local");

    string? cfg_ng = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":18,"method":"tools/call","params":{"name":"configure_tunnel_provider","arguments":{"provider":"ngrok","domain":"custom.ngrok.app","region":"eu"}}}""");
    assert(cfg_ng != null && tm.get_ngrok_domain() == "custom.ngrok.app" && tm.get_ngrok_region() == "eu");

    string? cfg_ts = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":19,"method":"tools/call","params":{"name":"configure_tunnel_provider","arguments":{"provider":"tailscale","hostname":"sonar-mcp"}}}""");
    assert(cfg_ts != null && tm.get_tailscale_hostname() == "sonar-mcp");

    string? st_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"start_tunnel","arguments":{}}}""");
    string st_txt = _unwrap_mcp_text(st_resp);
    assert(st_txt.contains("127.0.0.1:18128") && tm.is_active());

    string? sw_locked = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":21,"method":"tools/call","params":{"name":"switch_tunnel_provider","arguments":{"provider":"cloudflared"}}}""");
    assert(sw_locked != null && sw_locked.contains("Stop the active tunnel"));

    string? cfg_locked = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":22,"method":"tools/call","params":{"name":"configure_tunnel_provider","arguments":{"provider":"local"}}}""");
    assert(cfg_locked != null && cfg_locked.contains("Stop the active tunnel"));

    string? sp_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":23,"method":"tools/call","params":{"name":"stop_tunnel","arguments":{}}}""");
    assert(sp_resp != null && !tm.is_active());

    string? clr_resp = yield mcp.handle_json_rpc_async("""{"jsonrpc":"2.0","id":24,"method":"tools/call","params":{"name":"clear_requests","arguments":{}}}""");
    assert(clr_resp != null && storage.count() == 0);
}

public static int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/phase5/forwarding_results_and_rules", test_path_based_forwarding_and_result_capture);
    Test.add_func("/phase5/schema_analyzer_and_drift", test_schema_analyzer_and_drift);
    Test.add_func("/phase5/code_generator_languages", test_code_generator_languages);
    Test.add_func("/phase5/mcp_server_json_rpc", test_mcp_server_json_rpc);
    Test.add_func("/phase5/mcp_http_server", test_mcp_http_server);
    Test.add_func("/phase5/mcp_extended_tools", test_mcp_extended_tools);
    return Test.run();
}
