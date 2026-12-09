/*
 * Headless CLI entry point (`sonar-cli`) built strictly on libsonar-core (no GTK).
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    public class CliMain : GLib.Object {

        public static int main(string[] args) {
            if (args.length < 2) {
                _print_usage();
                return 0;
            }

            string cmd = args[1];
            if (cmd == "-h" || cmd == "--help" || cmd == "help") {
                _print_usage();
                return 0;
            }
            if (cmd == "-v" || cmd == "--version") {
                stdout.printf("sonar-cli %s\n", Config.VERSION);
                return 0;
            }

            string[] sub_args = args[1:args.length];
            switch (cmd) {
                case "capture": return _cmd_capture(sub_args);
                case "replay": return _cmd_replay(sub_args);
                case "export": return _cmd_export(sub_args);
                case "assert": return AssertCommand.run(sub_args);
                case "mcp": return _cmd_mcp(sub_args);
                default:
                    stderr.printf("Unknown command '%s'. Run 'sonar-cli --help'.\n", cmd);
                    return 2;
            }
        }

        private static void _print_usage() {
            stdout.printf(
                "Sonar Webhook Workbench CLI (%s)\n\n" +
                "Usage: sonar-cli <command> [options]\n\n" +
                "Commands:\n" +
                "  capture   Listen for webhooks headless and optionally export captured requests\n" +
                "  replay    Replay a stored webhook request against a downstream URL\n" +
                "  export    Export stored requests as JSON, HAR, CSV, or cURL\n" +
                "  assert    Evaluate CI assertions against captured or exported requests\n" +
                "  mcp       Run a JSON-RPC 2.0 MCP server over stdio\n\n" +
                "Run 'sonar-cli <command> --help' for command-specific options.\n",
                Config.VERSION
            );
        }

        private static int _cmd_capture(string[] args) {
            int port = 8000;
            string host = "127.0.0.1";
            int duration_ms = 0;
            string? export_path = null;
            string format_str = "json";
            string? data_dir = null;
            string? tunnel_provider = null;

            for (int i = 1; i < args.length; i++) {
                string a = args[i];
                if (a == "-h" || a == "--help") {
                    stdout.printf("Usage: sonar-cli capture [--port N] [--host H] [--duration 5s|5000ms] [--export FILE] [--format json|har|csv|curl] [--data-dir DIR] [--tunnel PROVIDER]\n");
                    return 0;
                } else if (a == "--port" && i + 1 < args.length) {
                    port = int.parse(args[++i]);
                } else if (a == "--host" && i + 1 < args.length) {
                    host = args[++i];
                } else if (a == "--duration" && i + 1 < args.length) {
                    duration_ms = _parse_duration_ms(args[++i]);
                } else if (a == "--export" && i + 1 < args.length) {
                    export_path = args[++i];
                } else if (a == "--format" && i + 1 < args.length) {
                    format_str = args[++i];
                } else if (a == "--data-dir" && i + 1 < args.length) {
                    data_dir = args[++i];
                } else if (a == "--tunnel" && i + 1 < args.length) {
                    tunnel_provider = args[++i];
                } else {
                    stderr.printf("Unknown or incomplete option: %s\n", a);
                    return 2;
                }
            }

            var storage = new RequestStorage(1000, data_dir);
            var server = new WebhookServer(storage);
            try {
                server.start(port, host);
            } catch (Error e) {
                stderr.printf("Failed to start server on %s:%d: %s\n", host, port, e.message);
                return 1;
            }

            stdout.printf("Listening on http://%s:%d\n", host, port);
            stdout.flush();

            TunnelManager? tunnel = null;
            if (tunnel_provider != null) {
                tunnel = new TunnelManager(data_dir, false);
                tunnel.auth_action_required.connect((url, msg) => {
                    stdout.printf("%s\n  %s\n", msg, url);
                    stdout.flush();
                });
                tunnel.set_active_provider(tunnel_provider);
                tunnel.start_async.begin(port, "http", null, (obj, res) => {
                    TunnelStatus? st = tunnel.start_async.end(res);
                    if (st != null && st.active && st.public_url != null) {
                        stdout.printf("Tunnel active (%s): %s\n", tunnel_provider, st.public_url);
                    } else if (st != null && st.error != null) {
                        stderr.printf("Tunnel warning: %s\n", st.error);
                    }
                    stdout.flush();
                });
            }

            server.request_received.connect((req) => {
                stdout.printf("[%s] %s %s (%s)\n",
                              req.timestamp.format("%H:%M:%S"), req.method, req.path, req.id);
                stdout.flush();
            });

            var loop = new MainLoop();
            uint sigint_id = Unix.signal_add((int) ProcessSignal.INT, () => { loop.quit(); return Source.REMOVE; });
            uint sigterm_id = Unix.signal_add((int) ProcessSignal.TERM, () => { loop.quit(); return Source.REMOVE; });
            uint timer_id = 0;
            if (duration_ms > 0) {
                timer_id = Timeout.add((uint) duration_ms, () => {
                    timer_id = 0;
                    loop.quit();
                    return Source.REMOVE;
                });
            }

            loop.run();

            if (timer_id != 0) Source.remove(timer_id);
            Source.remove(sigint_id);
            Source.remove(sigterm_id);
            if (tunnel != null) tunnel.kill_all();
            server.stop();

            if (export_path != null) {
                try {
                    var list = new Gee.ArrayList<WebhookRequest>();
                    foreach (var r in storage.get_requests()) list.add(r);
                    string data = ExportUtils.export_requests(list, _parse_format(format_str));
                    ExportUtils.save_to_file(data, export_path);
                    stdout.printf("Exported %d request(s) to %s\n", list.size, export_path);
                } catch (Error e) {
                    stderr.printf("Export failed: %s\n", e.message);
                    return 1;
                }
            }
            return 0;
        }

        private static int _cmd_replay(string[] args) {
            string? target_url = null;
            string? req_id = null;
            string? file_path = null;
            string? method_override = null;
            string? data_dir = null;

            for (int i = 1; i < args.length; i++) {
                string a = args[i];
                if (a == "-h" || a == "--help") {
                    stdout.printf("Usage: sonar-cli replay --url TARGET_URL [--id REQUEST_ID | --file FILE] [--method METHOD] [--data-dir DIR]\n");
                    return 0;
                } else if (a == "--url" && i + 1 < args.length) {
                    target_url = args[++i];
                } else if (a == "--id" && i + 1 < args.length) {
                    req_id = args[++i];
                } else if (a == "--file" && i + 1 < args.length) {
                    file_path = args[++i];
                } else if (a == "--method" && i + 1 < args.length) {
                    method_override = args[++i];
                } else if (a == "--data-dir" && i + 1 < args.length) {
                    data_dir = args[++i];
                } else {
                    stderr.printf("Unknown or incomplete option: %s\n", a);
                    return 2;
                }
            }

            if (target_url == null) {
                stderr.printf("Missing required option --url\n");
                return 2;
            }
            string? val_err;
            if (!ValidationUtils.validate_forward_url(target_url, true, out val_err)) {
                stderr.printf("Invalid URL: %s\n", val_err ?? "disallowed");
                return 2;
            }

            WebhookRequest? target_req = null;
            if (file_path != null) {
                try {
                    var imported = ImportUtils.import_from_json(File.new_for_path(file_path));
                    if (req_id != null) {
                        foreach (var r in imported) { if (r.id == req_id) { target_req = r; break; } }
                    } else if (imported.size > 0) {
                        target_req = imported.get(0);
                    }
                } catch (Error e) {
                    stderr.printf("Failed to read file: %s\n", e.message);
                    return 2;
                }
            } else {
                var storage = new RequestStorage(1000, data_dir);
                if (req_id != null) {
                    target_req = storage.get_request_by_id(req_id) ?? storage.get_history_request_by_id(req_id);
                } else if (storage.count_history() > 0) {
                    target_req = storage.get_history().get(0);
                }
            }

            if (target_req == null) {
                stderr.printf("No matching request found to replay.\n");
                return 1;
            }

            int exit_code = 0;
            var loop = new MainLoop();
            _send_replay_async.begin(target_req, target_url, method_override, (obj, res) => {
                exit_code = _send_replay_async.end(res);
                loop.quit();
            });
            loop.run();
            return exit_code;
        }

        private static async int _send_replay_async(WebhookRequest req, string url, string? method_override) {
            int64 start_us = get_monotonic_time();
            try {
                var session = new Soup.Session();
                string method = (method_override ?? req.method).up();
                var msg = new Soup.Message(method, url);
                req.headers.foreach((k, v) => {
                    string l = k.down();
                    if (l != "host" && l != "content-length") msg.request_headers.append(k, v);
                });
                if (req.body.length > 0 && method != "GET" && method != "HEAD") {
                    msg.set_request_body_from_bytes(req.content_type ?? "application/json", new Bytes(req.body.data));
                }
                Bytes resp = yield session.send_and_read_async(msg, Priority.DEFAULT, null);
                int64 ms = (get_monotonic_time() - start_us) / 1000;
                stdout.printf("HTTP %u (%lld ms)\n", msg.status_code, ms);
                if (resp != null && resp.get_size() > 0) stdout.printf("%s\n", (string) resp.get_data());
                return (msg.status_code >= 200 && msg.status_code < 400) ? 0 : 1;
            } catch (Error e) {
                stderr.printf("Replay failed: %s\n", e.message);
                return 1;
            }
        }

        private static int _cmd_export(string[] args) {
            string format_str = "json";
            string? output_path = null;
            bool starred_only = false;
            string? data_dir = null;

            for (int i = 1; i < args.length; i++) {
                string a = args[i];
                if (a == "-h" || a == "--help") {
                    stdout.printf("Usage: sonar-cli export [--format json|har|csv|curl] [--output FILE] [--starred] [--data-dir DIR]\n");
                    return 0;
                } else if (a == "--format" && i + 1 < args.length) {
                    format_str = args[++i];
                } else if (a == "--output" && i + 1 < args.length) {
                    output_path = args[++i];
                } else if (a == "--starred") {
                    starred_only = true;
                } else if (a == "--data-dir" && i + 1 < args.length) {
                    data_dir = args[++i];
                } else {
                    stderr.printf("Unknown or incomplete option: %s\n", a);
                    return 2;
                }
            }

            try {
                var storage = new RequestStorage(1000, data_dir);
                var fmt = _parse_format(format_str);
                string data = starred_only ? storage.export_starred_requests(fmt) : storage.export_history(fmt);
                if (output_path != null) ExportUtils.save_to_file(data, output_path);
                else stdout.printf("%s\n", data);
                return 0;
            } catch (Error e) {
                stderr.printf("Export failed: %s\n", e.message);
                return 1;
            }
        }

        private static int _cmd_mcp(string[] args) {
            string? data_dir = null;
            for (int i = 1; i < args.length; i++) {
                string a = args[i];
                if (a == "-h" || a == "--help") {
                    stdout.printf("Usage: sonar-cli mcp [--data-dir DIR]\n");
                    return 0;
                } else if (a == "--data-dir" && i + 1 < args.length) {
                    data_dir = args[++i];
                } else {
                    stderr.printf("Unknown option: %s\n", a);
                    return 2;
                }
            }
            return new McpServer(data_dir).run_stdio();
        }

        private static int _parse_duration_ms(string raw) {
            string s = raw.strip().down();
            if (s.has_suffix("ms")) return int.parse(s.substring(0, s.length - 2));
            if (s.has_suffix("s")) return int.parse(s.substring(0, s.length - 1)) * 1000;
            return int.parse(s) * 1000;
        }

        private static ExportFormat _parse_format(string raw) {
            switch (raw.down().strip()) {
                case "har": return ExportFormat.HAR;
                case "csv": return ExportFormat.CSV;
                case "curl": return ExportFormat.CURL;
                case "json":
                default: return ExportFormat.JSON;
            }
        }
    }
}
