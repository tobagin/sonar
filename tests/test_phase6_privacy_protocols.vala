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

public void test_privacy_redactor() {
    var headers = new HashTable<string, string>(str_hash, str_equal);
    headers.set("Authorization", "Bearer my-super-secret-token");
    headers.set("X-Api-Key", "sk_live_9876543210");
    headers.set("X-Hub-Signature-256", "sha256=abcdef");
    headers.set("Content-Type", "application/json");

    string body = """{"password":"hunter2","token":"tok_abc","user":{"email":"alice@example.com"},"note":"Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sig"}""";
    var req = new WebhookRequest.full("POST", "/login", headers, body,
        new HashTable<string, string>(str_hash, str_equal), "application/json", body.length);

    var redacted = PrivacyRedactor.redact_request(req);
    assert(redacted.headers.get("Authorization") == "[REDACTED]");
    assert(redacted.headers.get("X-Api-Key") == "[REDACTED]");
    assert(redacted.headers.get("X-Hub-Signature-256") == "[REDACTED]");
    assert(redacted.headers.get("Content-Type") == "application/json");

    assert(!redacted.body.contains("hunter2"));
    assert(!redacted.body.contains("tok_abc"));
    assert(!redacted.body.contains("alice@example.com"));
    assert(redacted.body.contains("[REDACTED]"));
    assert(redacted.body.contains("[REDACTED_EMAIL]"));

    // Original request stays unmutated for replay
    assert(req.headers.get("Authorization") == "Bearer my-super-secret-token");
    assert(req.body.contains("hunter2"));
}

public void test_collections_tags_and_retention() {
    string tmp_dir = make_tmp_dir("sonar-phase6-ret");
    var cm = new CollectionManager(tmp_dir);
    var col = new RequestCollection.with_details("Stripe Prod", "teal", "Live webhooks");
    cm.add_collection(col);

    var cm_reload = new CollectionManager(tmp_dir);
    assert(cm_reload.get_collections().size == 1);
    assert(cm_reload.get_collections().get(0).name == "Stripe Prod");

    var storage = new RequestStorage(100, tmp_dir);
    var old_unstarred = new WebhookRequest.full("POST", "/old",
        new HashTable<string, string>(str_hash, str_equal), "{}",
        new HashTable<string, string>(str_hash, str_equal), "application/json", 2);
    old_unstarred.timestamp = new DateTime.now_local().add_days(-10);

    var old_starred = new WebhookRequest.full("POST", "/old-star",
        new HashTable<string, string>(str_hash, str_equal), "{}",
        new HashTable<string, string>(str_hash, str_equal), "application/json", 2);
    old_starred.timestamp = new DateTime.now_local().add_days(-15);
    old_starred.is_starred = true;

    var fresh = new WebhookRequest.full("POST", "/fresh",
        new HashTable<string, string>(str_hash, str_equal), "{}",
        new HashTable<string, string>(str_hash, str_equal), "application/json", 2);
    fresh.collection_id = col.id;
    fresh.tags.add("billing");

    storage.add_request(old_unstarred);
    storage.add_request(old_starred);
    storage.add_request(fresh);
    storage.update_request_metadata(fresh);

    int pruned = storage.apply_retention_policy(7, 100);
    assert(pruned == 1);
    assert(storage.get_history_request_by_id(old_unstarred.id) == null);
    assert(storage.get_history_request_by_id(old_starred.id) != null);
    assert(storage.get_history_request_by_id(fresh.id) != null);

    var storage_reload = new RequestStorage(100, tmp_dir);
    var reloaded_fresh = storage_reload.get_history_request_by_id(fresh.id);
    assert(reloaded_fresh != null);
    assert(reloaded_fresh.collection_id == col.id);
    assert(reloaded_fresh.tags.contains("billing"));

    cleanup_dir(tmp_dir);
}

public void test_notification_filters() {
    var req = new WebhookRequest.full("POST", "/stripe/invoice",
        new HashTable<string, string>(str_hash, str_equal), "{}",
        new HashTable<string, string>(str_hash, str_equal), "application/json", 2);

    assert(!NotificationManager.should_notify(req, false, "*", "ALL"));
    assert(NotificationManager.should_notify(req, true, "*", "ALL"));
    assert(NotificationManager.should_notify(req, true, "/stripe/*", "POST"));
    assert(!NotificationManager.should_notify(req, true, "/stripe/*", "GET"));
    assert(!NotificationManager.should_notify(req, true, "/github/*", "POST"));
}

public void test_sse_parser_and_capture() {
    string raw = "event: charge.succeeded\nid: evt_10\ndata: {\"ok\":true}\ndata: line2\n\n: keepalive\ndata: ping\n\n";
    var events = SseParser.parse(raw);
    assert(events.size == 2);
    assert(events.get(0).event_name == "charge.succeeded");
    assert(events.get(0).event_id == "evt_10");
    assert(events.get(0).data == "{\"ok\":true}\nline2");
    assert(events.get(1).event_name == "message");
    assert(events.get(1).data == "ping");

    string tmp_dir = make_tmp_dir("sonar-phase6-sse");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    try {
        server.start(18131, "127.0.0.1");
        var loop = new MainLoop();
        var session = new Soup.Session();
        var msg = new Soup.Message("POST", "http://127.0.0.1:18131/events");
        msg.set_request_body_from_bytes("text/event-stream", new Bytes(raw.data));
        session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
            try { session.send_and_read_async.end(res); } catch (Error e) {}
            loop.quit();
        });

        uint tid = Timeout.add_seconds(5, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
        loop.run();
        Source.remove(tid);
        server.stop();

        assert(storage.count() == 1);
        var cap = storage.get_requests().get(0);
        assert(cap.protocol == "SSE");
        assert(cap.sse_events.size == 2);
        var rt = WebhookRequest.from_json(cap.to_json());
        assert(rt != null && rt.protocol == "SSE" && rt.sse_events.size == 2);
    } catch (Error e) {
        server.stop();
        Test.fail();
    } finally {
        cleanup_dir(tmp_dir);
    }
}

public void test_websocket_live_capture() {
    string tmp_dir = make_tmp_dir("sonar-phase6-ws");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    try {
        server.start(18130, "127.0.0.1");
        var loop = new MainLoop();
        WebhookRequest? captured_req = null;
        WebSocketFrame? captured_frame = null;
        Soup.WebsocketConnection? client_conn = null;

        server.ws_frame_received.connect((req, frame) => {
            captured_req = req;
            captured_frame = frame;
            if (client_conn != null) client_conn.close(1000, "done");
            loop.quit();
        });

        var session = new Soup.Session();
        var msg = new Soup.Message("GET", "http://127.0.0.1:18130/ws/live");
        session.websocket_connect_async.begin(msg, null, null, Priority.DEFAULT, null, (obj, res) => {
            try {
                client_conn = session.websocket_connect_async.end(res);
                client_conn.send_text("hello sonar ws");
            } catch (Error e) {
                loop.quit();
                Test.fail();
            }
        });

        uint tid = Timeout.add_seconds(5, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
        loop.run();
        Source.remove(tid);
        server.stop();

        assert(captured_req != null);
        assert(captured_req.protocol == "WEBSOCKET");
        assert(captured_frame != null);
        assert(captured_frame.direction == "IN");
        assert(captured_frame.opcode == "TEXT");
        assert(captured_frame.payload == "hello sonar ws");

        var rt = WebhookRequest.from_json(captured_req.to_json());
        assert(rt != null && rt.protocol == "WEBSOCKET" && rt.ws_frames.size == 1);
        assert(rt.ws_frames.get(0).payload == "hello sonar ws");
    } catch (Error e) {
        server.stop();
        Test.fail();
    } finally {
        cleanup_dir(tmp_dir);
    }
}

public static int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/phase6/privacy_redactor", test_privacy_redactor);
    Test.add_func("/phase6/collections_tags_retention", test_collections_tags_and_retention);
    Test.add_func("/phase6/notification_filters", test_notification_filters);
    Test.add_func("/phase6/sse_parser_and_capture", test_sse_parser_and_capture);
    Test.add_func("/phase6/websocket_live_capture", test_websocket_live_capture);
    return Test.run();
}
