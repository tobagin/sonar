using GLib;
using Sonar;
using Soup;
using Gee;

private void cleanup_test_dir(string path) {
    try {
        var dir = File.new_for_path(path);
        var enumerator = dir.enumerate_children("standard::name", FileQueryInfoFlags.NONE);
        FileInfo? info;
        while ((info = enumerator.next_file()) != null) {
            dir.get_child(info.get_name()).delete();
        }
        dir.delete();
    } catch (Error e) {
        // Ignore cleanup errors
    }
}

void test_storage_persistence_and_templates() {
    string tmp_dir = "";
    try {
        tmp_dir = DirUtils.make_tmp("sonar-p1-storage-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }

    var storage = new RequestStorage(100, tmp_dir);
    var h1 = new HashTable<string, string>(str_hash, str_equal);
    h1.set("content-type", "application/json");
    var q1 = new HashTable<string, string>(str_hash, str_equal);

    var req1 = new WebhookRequest.full("POST", "/events/1", h1, "{\"ok\":true}", q1, "application/json", 11);
    var req2 = new WebhookRequest.full("GET", "/events/2", h1, "", q1, null, 0);
    storage.add_request(req1);
    storage.add_request(req2);

    req1.is_starred = true;
    storage.update_starred_status(req1);

    assert(storage.count_history() == 2);
    assert(storage.remove_from_history(req2.id));
    assert(storage.count_history() == 1);

    // Template CRUD
    var tmpl = new RequestTemplate.from_request(req1, "Order Created", "Test template");
    storage.add_template(tmpl);
    assert(storage.get_templates().size == 1);

    tmpl.name = "Order Updated";
    assert(storage.update_template(tmpl));

    // Reload from disk and verify persistence
    var reloaded = new RequestStorage(100, tmp_dir);
    assert(reloaded.count_history() == 1);
    var loaded_req = reloaded.get_history_request_by_id(req1.id);
    assert(loaded_req != null);
    assert(loaded_req.is_starred);
    assert(reloaded.get_templates().size == 1);
    assert(reloaded.get_templates().get(0).name == "Order Updated");

    reloaded.delete_template(tmpl.id);
    assert(reloaded.get_templates().size == 0);

    cleanup_test_dir(tmp_dir);
}

void test_export_formats_and_starred() {
    string tmp_dir = "";
    try {
        tmp_dir = DirUtils.make_tmp("sonar-p1-export-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }

    var storage = new RequestStorage(100, tmp_dir);
    var headers = new HashTable<string, string>(str_hash, str_equal);
    headers.set("X-Test", "abc");
    var query = new HashTable<string, string>(str_hash, str_equal);
    query.set("env", "dev");

    var req1 = new WebhookRequest.full("POST", "/hook", headers, "{\"a\":1}", query, "application/json", 7);
    req1.is_starred = true;
    var req2 = new WebhookRequest.full("GET", "/ping", headers, "", query, "text/plain", 0);
    storage.add_request(req1);
    storage.add_request(req2);

    try {
        string json_out = ExportUtils.export_request(req1, ExportFormat.JSON);
        assert(json_out.contains("\"/hook\""));

        string har_out = storage.export_current_requests(ExportFormat.HAR);
        var har_parser = new Json.Parser();
        har_parser.load_from_data(har_out);
        var har_log = har_parser.get_root().get_object().get_object_member("log");
        assert(har_log.get_string_member("version") == "1.2");
        assert(har_out.contains("/ping"));

        string csv_out = storage.export_current_requests(ExportFormat.CSV);
        assert(csv_out.contains("ID,Timestamp,Method,Path"));
        assert(csv_out.contains("/hook"));

        string curl_out = storage.export_starred_requests(ExportFormat.CURL);
        assert(curl_out.contains("curl -X POST"));
        assert(!curl_out.contains("/ping"));
    } catch (Error e) {
        Test.message("Export failed: %s", e.message);
        assert_not_reached();
    } finally {
        cleanup_test_dir(tmp_dir);
    }
}

void test_signature_profile_manager() {
    string tmp_dir = "";
    try {
        tmp_dir = DirUtils.make_tmp("sonar-p1-sig-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }

    var mgr = new SignatureProfileManager(tmp_dir);
    var gh_profile = new SignatureProfile.with_details(
        "GitHub Hook", "github", "X-Hub-Signature-256", "sha256=", "/webhooks/github*"
    );
    mgr.add_profile(gh_profile);
    mgr.set_secret_in_memory(gh_profile.id, "my_secret");

    string body = "{\"event\":\"push\"}";
    var hmac = new Hmac(ChecksumType.SHA256, "my_secret".data);
    hmac.update(body.data);
    string valid_sig = "sha256=" + hmac.get_string();

    var headers = new HashTable<string, string>(str_hash, str_equal);
    headers.set("x-hub-signature-256", valid_sig);
    var req = new WebhookRequest.full("POST", "/webhooks/github/repo", headers, body,
        new HashTable<string, string>(str_hash, str_equal), "application/json", body.length);

    mgr.verify_request(req);
    assert(req.signature_status == "valid");
    assert(req.signature_profile_name == "GitHub Hook");

    // Invalid signature test
    headers.set("x-hub-signature-256", "sha256=deadbeef");
    mgr.verify_request(req);
    assert(req.signature_status == "invalid");

    // Non-matching path test
    var other_req = new WebhookRequest.full("POST", "/other/path", headers, body,
        new HashTable<string, string>(str_hash, str_equal), "application/json", body.length);
    mgr.verify_request(other_req);
    assert(other_req.signature_status == "none");

    // Reload metadata persistence check
    var reloaded = new SignatureProfileManager(tmp_dir);
    assert(reloaded.get_profiles().size == 1);
    assert(reloaded.get_profiles().get(0).name == "GitHub Hook");

    cleanup_test_dir(tmp_dir);
}

void test_server_live_port_restart() {
    string tmp_dir = "";
    try {
        tmp_dir = DirUtils.make_tmp("sonar-p1-srv-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }

    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    try {
        server.start(18110, "127.0.0.1");
        assert(server.get_is_running());
        assert(server.get_port() == 18110);

        server.stop();
        assert(!server.get_is_running());

        server.start(18111, "127.0.0.1");
        assert(server.get_is_running());
        assert(server.get_port() == 18111);

        var loop = new MainLoop();
        var session = new Session();
        var msg = new Message("GET", "http://127.0.0.1:18111/health");
        session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
            try {
                Bytes bytes = session.send_and_read_async.end(res);
                assert(msg.status_code == 200);
                assert(((string) bytes.get_data()).contains("healthy"));
                loop.quit();
            } catch (Error e) {
                Test.message("Health request failed: %s", e.message);
                Test.fail();
                loop.quit();
            }
        });

        Timeout.add_seconds(3, () => {
            loop.quit();
            Test.fail();
            return Source.REMOVE;
        });

        loop.run();
        server.stop();
    } catch (Error e) {
        server.stop();
        Test.message("Server restart error: %s", e.message);
        Test.fail();
    } finally {
        cleanup_test_dir(tmp_dir);
    }
}

public int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/phase1/storage_and_templates", test_storage_persistence_and_templates);
    Test.add_func("/phase1/export_formats", test_export_formats_and_starred);
    Test.add_func("/phase1/signature_profile_manager", test_signature_profile_manager);
    Test.add_func("/phase1/server_live_port_restart", test_server_live_port_restart);
    return Test.run();
}
