using GLib;
using Sonar;
using Soup;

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
        // Ignore cleanup errors
    }
}

private string make_tmp_dir(string prefix) {
    try {
        return DirUtils.make_tmp(prefix + "-XXXXXX");
    } catch (Error e) {
        assert_not_reached();
    }
}

public void test_mock_enabled() {
    string tmp_dir = make_tmp_dir("sonar-mock-global");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    server.mock_manager.enabled = true;
    server.mock_manager.status_code = 418;
    server.mock_manager.content_type = "text/plain";
    server.mock_manager.body = "I am a teapot";

    try {
        var loop = new MainLoop();
        server.start(18090, "127.0.0.1");

        var session = new Session();
        var msg = new Message("GET", "http://127.0.0.1:18090/webhook");

        session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
            try {
                Bytes bytes = session.send_and_read_async.end(res);
                assert(msg.status_code == 418);
                assert(((string) bytes.get_data()) == "I am a teapot");
                assert(storage.count() == 1);
                loop.quit();
            } catch (Error e) {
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
        Test.fail();
    } finally {
        cleanup_dir(tmp_dir);
    }
}

public void test_legacy_migration() {
    string tmp_dir = make_tmp_dir("sonar-mock-migrate");
    string legacy_json = """{"enabled": true, "status_code": 202, "content_type": "text/plain", "body": "migrated"}""";
    try {
        FileUtils.set_contents(GLib.Path.build_filename(tmp_dir, "mock_config.json"), legacy_json);
    } catch (Error e) {
        assert_not_reached();
    }

    var mgr = new MockManager(tmp_dir);
    assert(mgr.enabled);
    assert(mgr.status_code == 202);
    assert(mgr.content_type == "text/plain");
    assert(mgr.body == "migrated");
    assert(FileUtils.test(GLib.Path.build_filename(tmp_dir, "mock_rules.json"), FileTest.EXISTS));

    cleanup_dir(tmp_dir);
}

public void test_rules_templates_chaos_and_delay() {
    string tmp_dir = make_tmp_dir("sonar-mock-rules");
    var storage = new RequestStorage(100, tmp_dir);
    var server = new WebhookServer(storage);

    // Rule 1: Regex + JSON field match + Chaos (fail 2x with 503, then 201) + custom header + template
    var rule1 = new MockRule.with_name("Stripe Retry Rule");
    rule1.method_pattern = "POST";
    rule1.path_pattern = "^/webhooks/stripe/[0-9]+$";
    rule1.path_is_regex = true;
    rule1.header_name = "X-Env";
    rule1.header_value = "prod";
    rule1.json_field_path = "data.object.id";
    rule1.json_field_value = "in_999";
    rule1.status_code = 201;
    rule1.body = "{\"ok\":true,\"obj\":\"{{req.body.data.object.id}}\",\"env\":\"{{req.header.x-env}}\",\"uid\":\"{{uuid}}\"}";
    rule1.response_headers.set("X-Mock-Rule", "stripe-retry");
    rule1.chaos_fail_count = 2;
    rule1.chaos_status_code = 503;
    rule1.chaos_body = "{\"retry\":true}";
    server.mock_manager.add_rule(rule1);

    // Rule 2: Delayed rule (120 ms)
    var rule2 = new MockRule.with_name("Delayed Rule");
    rule2.method_pattern = "POST";
    rule2.path_pattern = "/slow/*";
    rule2.status_code = 202;
    rule2.delay_ms = 120;
    rule2.body = "{\"slow\":true}";
    server.mock_manager.add_rule(rule2);

    try {
        server.start(18095, "127.0.0.1");
        var session = new Session();
        string payload = "{\"data\":{\"object\":{\"id\":\"in_999\"}}}";

        // Fire 3 sequential requests to rule1: expect 503, 503, then 201 + custom header + template body
        uint[] expected_statuses = { 503, 503, 201 };
        for (int i = 0; i < 3; i++) {
            var loop = new MainLoop();
            var msg = new Message("POST", "http://127.0.0.1:18095/webhooks/stripe/42");
            msg.request_headers.append("X-Env", "prod");
            msg.set_request_body_from_bytes("application/json", new Bytes(payload.data));

            uint exp_status = expected_statuses[i];
            session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
                try {
                    Bytes bytes = session.send_and_read_async.end(res);
                    assert(msg.status_code == exp_status);
                    assert(msg.get_response_headers().get_one("X-Mock-Rule") == "stripe-retry");
                    string body_str = (string) bytes.get_data();
                    if (exp_status == 201) {
                        assert(body_str.contains("\"obj\":\"in_999\""));
                        assert(body_str.contains("\"env\":\"prod\""));
                        assert(!body_str.contains("{{"));
                    } else {
                        assert(body_str.contains("\"retry\":true"));
                    }
                    loop.quit();
                } catch (Error e) {
                    Test.fail();
                    loop.quit();
                }
            });
            Timeout.add_seconds(3, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
            loop.run();
        }

        // Reset chaos counters and verify next hit returns 503 again
        server.mock_manager.reset_chaos_counters();
        {
            var loop = new MainLoop();
            var msg = new Message("POST", "http://127.0.0.1:18095/webhooks/stripe/42");
            msg.request_headers.append("X-Env", "prod");
            msg.set_request_body_from_bytes("application/json", new Bytes(payload.data));
            session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
                try {
                    session.send_and_read_async.end(res);
                    assert(msg.status_code == 503);
                    loop.quit();
                } catch (Error e) {
                    Test.fail();
                    loop.quit();
                }
            });
            Timeout.add_seconds(3, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
            loop.run();
        }

        // Verify delayed rule takes >= 100ms and returns 202
        {
            var loop = new MainLoop();
            var msg = new Message("POST", "http://127.0.0.1:18095/slow/test");
            msg.set_request_body_from_bytes("application/json", new Bytes("{}".data));
            int64 t0 = GLib.get_monotonic_time();
            session.send_and_read_async.begin(msg, Priority.DEFAULT, null, (obj, res) => {
                try {
                    Bytes bytes = session.send_and_read_async.end(res);
                    int64 elapsed_ms = (GLib.get_monotonic_time() - t0) / 1000;
                    assert(msg.status_code == 202);
                    assert(elapsed_ms >= 100);
                    assert(((string) bytes.get_data()) == "{\"slow\":true}");
                    loop.quit();
                } catch (Error e) {
                    Test.fail();
                    loop.quit();
                }
            });
            Timeout.add_seconds(3, () => { loop.quit(); Test.fail(); return Source.REMOVE; });
            loop.run();
        }

        server.stop();
    } catch (Error e) {
        server.stop();
        Test.fail();
    } finally {
        cleanup_dir(tmp_dir);
    }
}

public void test_port_in_use_and_find_available_port() {
    string tmp_dir1 = make_tmp_dir("sonar-port-busy-1");
    string tmp_dir2 = make_tmp_dir("sonar-port-busy-2");
    var storage1 = new RequestStorage(100, tmp_dir1);
    var storage2 = new RequestStorage(100, tmp_dir2);
    var server1 = new WebhookServer(storage1);
    var server2 = new WebhookServer(storage2);

    try {
        server1.start(18096, "127.0.0.1");
        assert(server1.get_is_running());

        bool caught_conflict = false;
        try {
            server2.start(18096, "127.0.0.1");
        } catch (Error e) {
            caught_conflict = WebhookServer.is_address_in_use_error(e);
        }
        assert(caught_conflict);
        assert(!server2.get_is_running());

        int suggested = WebhookServer.find_available_port(18096, "127.0.0.1");
        assert(suggested > 18096);

        server2.start(suggested, "127.0.0.1");
        assert(server2.get_is_running());
    } catch (Error e) {
        Test.fail();
    } finally {
        server2.stop();
        server1.stop();
        cleanup_dir(tmp_dir2);
        cleanup_dir(tmp_dir1);
    }
}

public int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/mock/enabled", test_mock_enabled);
    Test.add_func("/mock/legacy_migration", test_legacy_migration);
    Test.add_func("/mock/rules_templates_chaos_delay", test_rules_templates_chaos_and_delay);
    Test.add_func("/server/port_in_use", test_port_in_use_and_find_available_port);
    return Test.run();
}
