using GLib;
using Sonar;

private void cleanup_dir(string path) {
    try {
        var dir = File.new_for_path(path);
        var enumerator = dir.enumerate_children("standard::name,standard::type", FileQueryInfoFlags.NONE);
        FileInfo? info;
        while ((info = enumerator.next_file()) != null) {
            var child = dir.get_child(info.get_name());
            if (info.get_file_type() == FileType.DIRECTORY) {
                cleanup_dir(child.get_path());
            } else {
                child.delete();
            }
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

public void test_local_provider_endpoints_and_lifecycle() {
    var local = new LocalProvider();
    assert(local.get_provider_id() == "local");
    assert(local.is_available());
    assert(local.get_availability() == TunnelAvailability.READY);
    assert(!local.requires_auth_token());

    string ip_sample = "2: wlan0    inet 192.168.1.42/24 brd 192.168.1.255 scope global wlan0\n" +
                       "1: lo       inet 127.0.0.1/8 scope host lo\n" +
                       "3: docker0  inet 172.17.0.1/16 scope global docker0";
    var parsed = LocalProvider.parse_ip_addr_output(ip_sample, 8085);
    assert(parsed.size == 2);
    assert(parsed.contains("http://192.168.1.42:8085"));
    assert(parsed.contains("http://172.17.0.1:8085"));
    assert(!parsed.contains("http://127.0.0.1:8085"));

    var loop = new MainLoop();
    TunnelStatus? st = null;
    local.start_async.begin(8085, null, null, (obj, res) => {
        st = local.start_async.end(res);
        loop.quit();
    });
    loop.run();

    assert(st != null && st.active);
    assert(st.provider_id == "local");
    assert(st.public_url == "http://127.0.0.1:8085");
    assert(st.extra_urls.contains("http://127.0.0.1:8085"));
    assert(local.is_active());

    local.stop();
    assert(!local.is_active());
    assert(local.get_public_url() == null);
}

public void test_cloudflared_parser_and_args() {
    var args = CloudflaredProvider.build_command_args(8123);
    assert(args.length == 5);
    assert(args[0] == "cloudflared");
    assert(args[2] == "--url");
    assert(args[3] == "http://127.0.0.1:8123");
    assert(args[4] == "--no-autoupdate");

    string log_line = "2026-12-09T10:00:00Z INF |  https://solar-radar-test-42.trycloudflare.com  |";
    string? url = CloudflaredProvider.parse_quick_tunnel_url(log_line);
    assert(url == "https://solar-radar-test-42.trycloudflare.com");
    assert(CloudflaredProvider.parse_quick_tunnel_url("unrelated startup log") == null);
    assert(CloudflaredProvider.parse_version("cloudflared version 2026.12.0 (built 2026-12-03-14:52 UTC)") == "2026.12.0");
    assert(CloudflaredProvider.parse_version("2026.12.0") == "2026.12.0");

    var cf = new CloudflaredProvider();
    assert(cf.get_provider_id() == "cloudflared");
    assert(!cf.requires_auth_token());
}

public void test_ngrok_args_and_api_parser() {
    var profile = new TunnelProfile.with_details("Staging Domain", "ngrok", "hooks.example.ngrok.app", "eu");
    var args = NgrokProvider.build_command_args(8000, "http", profile);
    bool has_url_flag = false;
    bool has_region_flag = false;
    foreach (var a in args) {
        if (a == "--url=hooks.example.ngrok.app") has_url_flag = true;
        if (a == "--region=eu") has_region_flag = true;
    }
    assert(has_url_flag);
    assert(has_region_flag);

    string api_json = """{"tunnels":[{"name":"command_line","public_url":"https://abc.ngrok-free.app","proto":"https"}]}""";
    assert(NgrokProvider.parse_tunnels_api_json(api_json) == "https://abc.ngrok-free.app");
    assert(NgrokProvider.parse_tunnels_api_json("{}") == null);

    var ngrok = new NgrokProvider(false);
    assert(ngrok.requires_auth_token());
    var ngrok_avail = ngrok.get_availability();
    assert(ngrok_avail == TunnelAvailability.NOT_READY || ngrok_avail == TunnelAvailability.UNAVAILABLE);
}

public void test_tailscale_parser_and_diagnostics() {
    string cli_out = "Available on the internet:\nhttps://workstation.tail12345.ts.net/\n|-- proxy http://127.0.0.1:8000";
    assert(TailscaleProvider.parse_funnel_url(cli_out) == "https://workstation.tail12345.ts.net");

    string status_json = """{"Self":{"DNSName":"laptop.tailabc.ts.net."}}""";
    assert(TailscaleProvider.parse_funnel_url(status_json) == "https://laptop.tailabc.ts.net");

    var ts = new TailscaleProvider();
    assert(ts.get_provider_id() == "tailscale");
    assert(!ts.requires_auth_token());
    assert(ts.get_diagnostic_message().length > 10);
    var ts_avail = ts.get_availability();
    assert(ts_avail == TunnelAvailability.READY || ts_avail == TunnelAvailability.NOT_READY || ts_avail == TunnelAvailability.UNAVAILABLE);

    var d_args = TailscaleDaemon.build_daemon_args("/tmp/sonar-state", "/tmp/ts.sock");
    assert(d_args.length == 5);
    assert(d_args[0] == "tailscaled");
    assert(d_args[1] == "--tun=userspace-networking");
    assert(d_args[2] == "--statedir=/tmp/sonar-state");
    assert(d_args[3] == "--socket=/tmp/ts.sock");
    assert(d_args[4] == "--no-logs-no-support");

    var c_args = TailscaleDaemon.build_cli_args("/tmp/ts.sock", { "funnel", "--bg", "http://127.0.0.1:8000" });
    assert(c_args.length == 5);
    assert(c_args[0] == "tailscale");
    assert(c_args[1] == "--socket=/tmp/ts.sock");
    assert(c_args[2] == "funnel");
    assert(c_args[4] == "http://127.0.0.1:8000");

    string needs_login_json = """{"BackendState":"NeedsLogin","AuthURL":"https://login.tailscale.com/a/abc123","Self":{"DNSName":""}}""";
    var st_login = TailscaleDaemon.parse_status_json(needs_login_json);
    assert(st_login.daemon_running);
    assert(st_login.backend_state == "NeedsLogin");
    assert(st_login.auth_url == "https://login.tailscale.com/a/abc123");
    assert(!st_login.is_logged_in);

    string running_json = """{"BackendState":"Running","Self":{"DNSName":"sonar.tail123.ts.net.","UserID":42,"CapMap":{"https://tailscale.com/cap/funnel-ports":[{}]}},"User":{"42":{"LoginName":"alice@example.com"}}}""";
    var st_run = TailscaleDaemon.parse_status_json(running_json);
    assert(st_run.daemon_running);
    assert(st_run.is_logged_in);
    assert(st_run.dns_name == "sonar.tail123.ts.net");
    assert(st_run.account_name == "alice@example.com");
    assert(st_run.has_funnel_capability);

    string auth_json_line = """{"AuthURL":"https://login.tailscale.com/a/gc7ee205b92572614","BackendState":"NeedsLogin"}""";
    assert(TailscaleProvider.extract_login_url(auth_json_line) == "https://login.tailscale.com/a/gc7ee205b92572614");
    string funnel_prompt = "Funnel is not enabled. To enable, visit: https://login.tailscale.com/f/funnel?node=n123abc.";
    assert(TailscaleProvider.extract_login_url(funnel_prompt) == "https://login.tailscale.com/f/funnel?node=n123abc");
    assert(TailscaleProvider.extract_login_url("visit https://example.com") == null);
}

public void test_tailscale_sandboxed_daemon_lifecycle() {
    if (Environment.find_program_in_path("tailscale") == null ||
        Environment.find_program_in_path("tailscaled") == null) {
        return;
    }

    string tmp_dir = make_tmp_dir("sonar-ts-daemon");
    var daemon = new TailscaleDaemon(tmp_dir, true);
    assert(daemon.is_embedded_mode());

    var start_loop = new MainLoop();
    bool started = false;
    daemon.ensure_running_async.begin(null, (obj, res) => {
        started = daemon.ensure_running_async.end(res);
        start_loop.quit();
    });
    start_loop.run();
    assert(started);
    assert(FileUtils.test(daemon.get_socket_path(), FileTest.EXISTS));

    var status_loop = new MainLoop();
    TailscaleNodeStatus? node = null;
    daemon.query_status_async.begin(null, (obj, res) => {
        node = daemon.query_status_async.end(res);
        status_loop.quit();
    });
    status_loop.run();
    assert(node != null);
    assert(node.daemon_running);
    assert(node.backend_state == "NeedsLogin");
    assert(!node.is_logged_in);

    daemon.shutdown();
    assert(!FileUtils.test(daemon.get_socket_path(), FileTest.EXISTS));
    cleanup_dir(tmp_dir);
}

public void test_tailscale_login_cancel_no_crash() {
    if (Environment.find_program_in_path("tailscale") == null ||
        Environment.find_program_in_path("tailscaled") == null) {
        return;
    }

    string tmp_dir = make_tmp_dir("sonar-ts-cancel");
    var ts = new TailscaleProvider(tmp_dir, true);
    var canc = new Cancellable();
    var loop = new MainLoop();
    int url_events = 0;
    bool login_done = false;
    bool login_ok = true;
    string? err_msg = null;

    ts.auth_action_required.connect((url, msg) => {
        assert(url.has_prefix("https://login.tailscale.com/"));
        url_events++;
        Timeout.add(150, () => {
            canc.cancel();
            ts.cancel_pending_operation();
            return Source.REMOVE;
        });
    });

    uint safety_tid = 0;
    safety_tid = Timeout.add_seconds(10, () => {
        safety_tid = 0;
        canc.cancel();
        ts.cancel_pending_operation();
        loop.quit();
        return Source.REMOVE;
    });

    ts.login_async.begin(null, canc, (obj, res) => {
        login_ok = ts.login_async.end(res, out err_msg);
        login_done = true;
        loop.quit();
    });

    loop.run();
    if (safety_tid != 0) {
        Source.remove(safety_tid);
    }

    assert(login_done);
    assert(!login_ok);
    assert(url_events == 1);

    ts.shutdown_daemon();
    cleanup_dir(tmp_dir);
}

public void test_tunnel_manager_profiles_and_provider_switch() {
    string tmp_dir = make_tmp_dir("sonar-phase4-mgr");
    var mgr = new TunnelManager(tmp_dir, false);
    assert(mgr.get_all_providers().size == 4);

    mgr.set_active_provider("local");
    assert(mgr.get_active_provider_id() == "local");

    var loop = new MainLoop();
    mgr.start_async.begin(8099, "http", null, (obj, res) => {
        var st = mgr.start_async.end(res);
        assert(st.active);
        assert(st.provider_id == "local");
        loop.quit();
    });
    loop.run();

    assert(mgr.is_active());

    // Switching away from active local provider MUST stop local provider cleanly first
    bool saw_provider_change = false;
    mgr.provider_changed.connect((pid) => {
        if (pid == "cloudflared") saw_provider_change = true;
    });
    mgr.set_active_provider("cloudflared");
    assert(saw_provider_change);
    assert(!mgr.get_provider("local").is_active());
    assert(!mgr.is_active());

    // TunnelProfile persistence check
    var prof = new TunnelProfile.with_details("Stripe Static", "ngrok", "stripe-dev.ngrok.dev", "us");
    mgr.add_profile(prof);

    var reloaded = new TunnelManager(tmp_dir, false);
    assert(reloaded.get_profiles().size == 1);
    assert(reloaded.get_profiles().get(0).name == "Stripe Static");
    assert(reloaded.get_profiles().get(0).ngrok_domain == "stripe-dev.ngrok.dev");

    cleanup_dir(tmp_dir);
}

public void test_tailscale_transitional_states() {
    var stopped = new TailscaleNodeStatus();
    assert(!TailscaleProvider.is_transitional_status(stopped));

    var empty_state = new TailscaleNodeStatus();
    empty_state.daemon_running = true;
    assert(TailscaleProvider.is_transitional_status(empty_state));

    var no_state = new TailscaleNodeStatus();
    no_state.daemon_running = true;
    no_state.backend_state = "NoState";
    assert(TailscaleProvider.is_transitional_status(no_state));

    var starting = new TailscaleNodeStatus();
    starting.daemon_running = true;
    starting.backend_state = "Starting";
    assert(TailscaleProvider.is_transitional_status(starting));

    var running_no_dns = new TailscaleNodeStatus();
    running_no_dns.daemon_running = true;
    running_no_dns.backend_state = "Running";
    assert(TailscaleProvider.is_transitional_status(running_no_dns));

    var needs_login = new TailscaleNodeStatus();
    needs_login.daemon_running = true;
    needs_login.backend_state = "NeedsLogin";
    assert(!TailscaleProvider.is_transitional_status(needs_login));

    var ready = new TailscaleNodeStatus();
    ready.daemon_running = true;
    ready.backend_state = "Running";
    ready.dns_name = "sonar.tailee85f9.ts.net";
    assert(!TailscaleProvider.is_transitional_status(ready));
    assert(ready.is_logged_in);
}

public static int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/tunnels/local", test_local_provider_endpoints_and_lifecycle);
    Test.add_func("/tunnels/cloudflared", test_cloudflared_parser_and_args);
    Test.add_func("/tunnels/ngrok", test_ngrok_args_and_api_parser);
    Test.add_func("/tunnels/tailscale", test_tailscale_parser_and_diagnostics);
    Test.add_func("/tunnels/tailscale_sandboxed_daemon", test_tailscale_sandboxed_daemon_lifecycle);
    Test.add_func("/tunnels/tailscale_login_cancel", test_tailscale_login_cancel_no_crash);
    Test.add_func("/tunnels/tailscale_transitional_states", test_tailscale_transitional_states);
    Test.add_func("/tunnels/manager_switch_and_profiles", test_tunnel_manager_profiles_and_provider_switch);
    return Test.run();
}
