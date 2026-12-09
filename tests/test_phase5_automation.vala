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
    } catch (Error e) {
        Test.fail();
    }
}

public void test_assert_command_and_mcp_server() {
    string tmp_dir = make_tmp_dir("sonar-phase5-cli-mcp");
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

    // AssertCommand checks
    var list = new Gee.ArrayList<WebhookRequest>();
    list.add(req);

    var pass_opts = new AssertOptions();
    pass_opts.min_count = 1;
    pass_opts.method = "POST";
    pass_opts.path = "/webhooks/*";
    pass_opts.json_field = "action=opened";
    assert(AssertCommand.evaluate_requests(list, pass_opts).passed);

    var fail_opts = new AssertOptions();
    fail_opts.min_count = 1;
    fail_opts.json_field = "action=closed";
    assert(!AssertCommand.evaluate_requests(list, fail_opts).passed);

    // Schema drift failure via AssertOptions
    var schema_fail_opts = new AssertOptions();
    schema_fail_opts.min_count = 1;
    schema_fail_opts.baseline_schema_json = SchemaAnalyzer.infer_schema_from_json("""{"action":123}""");
    assert(!AssertCommand.evaluate_requests(list, schema_fail_opts).passed);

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

public static int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/phase5/forwarding_results_and_rules", test_path_based_forwarding_and_result_capture);
    Test.add_func("/phase5/schema_analyzer_and_drift", test_schema_analyzer_and_drift);
    Test.add_func("/phase5/code_generator_languages", test_code_generator_languages);
    Test.add_func("/phase5/assert_command_and_mcp", test_assert_command_and_mcp_server);
    return Test.run();
}
