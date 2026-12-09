/*
 * Tailscale Funnel provider backed by an app-managed userspace tailscaled daemon.
 */

using GLib;
using Json;
using Gee;

namespace Sonar {

    /**
     * Exposes local webhook ports via `tailscale funnel` completely inside the sandbox.
     */
    public class TailscaleProvider : GLib.Object, TunnelProvider {
        private TailscaleDaemon daemon;
        private TailscaleNodeStatus cached_node_status;
        private string hostname = "sonar";
        private Cancellable? active_op_cancellable = null;
        private int active_port = 0;
        private TunnelStatus _status;
        private Mutex status_lock;
        private int checking_status_count = 0;

        public signal void auth_state_changed(TailscaleNodeStatus node_status);

        public TailscaleProvider(string? data_dir_path = null, bool isolated_mode = false) {
            this.status_lock = Mutex();
            this._status = new TunnelStatus();
            this._status.provider_id = "tailscale";
            this.cached_node_status = new TailscaleNodeStatus();

            string resolved_dir = data_dir_path ?? "";
            if (resolved_dir.length == 0) {
                string? xdg = Environment.get_variable("XDG_DATA_HOME");
                resolved_dir = (xdg != null && xdg.length > 0)
                    ? GLib.Path.build_filename(xdg, "sonar")
                    : GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
            }
            this.daemon = new TailscaleDaemon(resolved_dir, isolated_mode);
        }

        public string get_provider_id() { return "tailscale"; }
        public string get_display_name() { return "Tailscale Funnel"; }
        public bool requires_auth_token() { return false; }

        public void set_hostname(string hostname) {
            string cleaned = hostname.strip();
            this.hostname = cleaned.length > 0 ? cleaned : "sonar";
        }

        public string get_hostname() { return this.hostname; }
        public TailscaleNodeStatus get_cached_node_status() { return this.cached_node_status; }
        public TailscaleDaemon get_daemon() { return this.daemon; }
        public bool is_checking_status() { return this.checking_status_count > 0; }
        public bool is_available() { return this.daemon.has_binaries(); }

        public static bool is_transitional_status(TailscaleNodeStatus st) {
            if (!st.daemon_running) return false;
            if (st.backend_state == "" || st.backend_state == "NoState" || st.backend_state == "Starting") {
                return true;
            }
            return st.backend_state == "Running" && st.dns_name.length == 0;
        }

        public TunnelAvailability get_availability() {
            if (!this.daemon.has_binaries()) return TunnelAvailability.UNAVAILABLE;
            return this.cached_node_status.is_logged_in
                ? TunnelAvailability.READY
                : TunnelAvailability.NOT_READY;
        }

        public string get_diagnostic_message() {
            if (!this.daemon.has_binaries()) {
                return "Tailscale binaries (tailscale / tailscaled) are not available in this environment.";
            }
            if (this.cached_node_status.is_logged_in) {
                string mode = this.daemon.is_embedded_mode() ? "sandboxed userspace daemon" : "host daemon";
                return @"Connected to Tailscale as $(this.cached_node_status.dns_name) ($mode).";
            }
            return this.daemon.is_embedded_mode()
                ? "Sandboxed Tailscale daemon is ready. Sign in via Preferences or click Start Tunnel to connect in your browser."
                : "Tailscale CLI detected. Sign in or click Start Tunnel to connect to your tailnet.";
        }

        public string? get_version() {
            if (Environment.find_program_in_path("tailscale") == null) return null;
            try {
                var proc = new Subprocess(
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                    "tailscale", "version"
                );
                var ds = new DataInputStream(proc.get_stdout_pipe());
                string? line = ds.read_line();
                proc.wait();
                if (proc.get_exit_status() == 0 && line != null && line.strip().length > 0) {
                    return line.strip();
                }
            } catch (Error e) {
                debug("Failed to read tailscale version: %s", e.message);
            }
            return null;
        }

        public static string? parse_funnel_url(string output) {
            if (output.strip().has_prefix("{")) {
                var st = TailscaleDaemon.parse_status_json(output);
                if (st.dns_name.length > 0) return @"https://$(st.dns_name)";
            }
            try {
                var re = new Regex("https://[a-zA-Z0-9.-]+\\.ts\\.net(:[0-9]+)?(/[^ \\t\\r\\n]*)?");
                MatchInfo mi;
                if (re.match(output, 0, out mi)) {
                    string url = mi.fetch(0);
                    if (url.has_suffix("/") && url.length > 9) url = url.substring(0, url.length - 1);
                    return url;
                }
            } catch (RegexError e) {
                warning("Tailscale regex error: %s", e.message);
            }
            return null;
        }

        public static string? extract_login_url(string text) {
            try {
                var re = new Regex("https://login\\.tailscale\\.com/[a-zA-Z0-9._/?=&%-]+");
                MatchInfo mi;
                if (re.match(text, 0, out mi)) {
                    string url = mi.fetch(0);
                    while (url.length > 0) {
                        char tail = url[url.length - 1];
                        if (tail == '.' || tail == ',' || tail == ')' || tail == ';' || tail == '\'' || tail == '"') {
                            url = url.substring(0, url.length - 1);
                        } else {
                            break;
                        }
                    }
                    return url.length > 0 ? url : null;
                }
            } catch (RegexError e) {
                warning("Tailscale login URL regex error: %s", e.message);
            }
            return null;
        }

        private static string _auth_message_for_url(string url) {
            if (url.contains("/f/funnel")) {
                return "Enable Tailscale Funnel in your browser...";
            }
            if (url.contains("/f/https")) {
                return "Enable HTTPS certificates in your browser...";
            }
            return "Complete Tailscale sign-in in your browser...";
        }

        private void _emit_status(TunnelStatus st) {
            this.status_lock.lock();
            this._status = st;
            this.status_lock.unlock();
            this.status_changed(st);
        }

        private void _set_cached_node_status(TailscaleNodeStatus st) {
            this.cached_node_status = st;
            this.auth_state_changed(st);
        }

        private Cancellable _begin_op_cancellable(Cancellable? external, out ulong link_id) {
            var op_canc = new Cancellable();
            link_id = 0;
            if (external != null) {
                if (external.is_cancelled()) {
                    op_canc.cancel();
                } else {
                    link_id = external.connect(() => {
                        Idle.add(() => {
                            op_canc.cancel();
                            return Source.REMOVE;
                        });
                    });
                }
            }
            this.status_lock.lock();
            this.active_op_cancellable = op_canc;
            this.status_lock.unlock();
            return op_canc;
        }

        private void _end_op_cancellable(Cancellable op_canc, Cancellable? external, ulong link_id) {
            if (external != null && link_id != 0) external.disconnect(link_id);
            this.status_lock.lock();
            if (this.active_op_cancellable == op_canc) this.active_op_cancellable = null;
            this.status_lock.unlock();
        }

        private async int _run_cmd_with_auth_prompts(string[] subcmd, Cancellable? cancellable, out string combined_output) {
            var emitted = new Gee.HashSet<string>();
            return yield this.daemon.run_cli_streaming_async(subcmd, cancellable, (line) => {
                string? url = extract_login_url(line);
                if (url != null && !emitted.contains(url)) {
                    emitted.add(url);
                    this.auth_action_required(url, _auth_message_for_url(url));
                }
            }, out combined_output);
        }

        public async TailscaleNodeStatus? refresh_status_async(bool boot_if_saved_state = true, Cancellable? cancellable = null) {
            if (!this.daemon.has_binaries()) {
                var empty = new TailscaleNodeStatus();
                this._set_cached_node_status(empty);
                return empty;
            }
            if (!this.daemon.is_socket_present() && !(boot_if_saved_state && this.daemon.has_saved_state())) {
                var idle_st = new TailscaleNodeStatus();
                this._set_cached_node_status(idle_st);
                return idle_st;
            }

            this.checking_status_count++;
            try {
                var st = new TailscaleNodeStatus();
                if (this.daemon.is_socket_present()) {
                    st = (yield this.daemon.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                }

                if (!st.daemon_running && boot_if_saved_state && this.daemon.has_saved_state()) {
                    if (!(yield this.daemon.ensure_running_async(cancellable))) {
                        var down = new TailscaleNodeStatus();
                        this._set_cached_node_status(down);
                        return down;
                    }
                    st = (yield this.daemon.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                }

                for (int i = 0; i < 32 && is_transitional_status(st); i++) {
                    if (cancellable != null && cancellable.is_cancelled()) break;
                    Timeout.add(250, () => {
                        this.refresh_status_async.callback();
                        return Source.REMOVE;
                    });
                    yield;
                    st = (yield this.daemon.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                }

                this._set_cached_node_status(st);
                return st;
            } finally {
                if (this.checking_status_count > 0) {
                    this.checking_status_count--;
                }
                if (this.checking_status_count == 0) {
                    this.auth_state_changed(this.cached_node_status);
                }
            }
        }

        public async bool login_async(string? auth_key = null, Cancellable? cancellable = null, out string? error_message = null) {
            error_message = null;
            ulong link_id = 0;
            var op_canc = this._begin_op_cancellable(cancellable, out link_id);

            try {
                if (!(yield this.daemon.ensure_running_async(op_canc))) {
                    error_message = this.daemon.get_last_error() ?? "Failed to start sandboxed Tailscale daemon.";
                    return false;
                }

                string trimmed_key = (auth_key ?? "").strip();
                string[] args = trimmed_key.length > 0
                    ? new string[] {
                        "up", @"--hostname=$(this.hostname)", "--accept-dns=false",
                        "--reset", "--timeout=25s", @"--auth-key=$trimmed_key"
                    }
                    : new string[] {
                        "up", @"--hostname=$(this.hostname)", "--accept-dns=false", "--reset", "--json"
                    };

                string output;
                int code = yield this._run_cmd_with_auth_prompts(args, op_canc, out output);
                var st = (yield this.refresh_status_async(false, null)) ?? new TailscaleNodeStatus();

                if (st.is_logged_in) return true;
                if (op_canc.is_cancelled()) {
                    error_message = "Tailscale sign-in cancelled.";
                } else if (output.length > 0 && !output.has_prefix("{")) {
                    error_message = output;
                } else if (code != 0) {
                    error_message = "Tailscale sign-in did not complete.";
                } else {
                    error_message = "Tailscale connected, waiting for node DNS name assignment.";
                }
                return false;
            } finally {
                this._end_op_cancellable(op_canc, cancellable, link_id);
            }
        }

        public async bool logout_async(Cancellable? cancellable = null) {
            this.stop();
            if (this.daemon.is_socket_present()) {
                string out_buf;
                yield this._run_cmd_with_auth_prompts({ "logout" }, cancellable, out out_buf);
                yield this.refresh_status_async(false, null);
                return true;
            }
            this._set_cached_node_status(new TailscaleNodeStatus());
            return true;
        }

        public void cancel_pending_operation() {
            this.status_lock.lock();
            var op_canc = this.active_op_cancellable;
            this.status_lock.unlock();
            if (op_canc != null) op_canc.cancel();
            this.daemon.cancel_active_command();
        }

        public async TunnelStatus start_async(int port, TunnelProfile? profile = null, Cancellable? cancellable = null) {
            this.status_lock.lock();
            if (this._status.active) {
                var current = this._status;
                this.status_lock.unlock();
                return current;
            }
            this.status_lock.unlock();

            if (port < 1 || port > 65535) {
                var err_st = new TunnelStatus.with_error(@"Invalid port: $port", "tailscale");
                this._emit_status(err_st);
                return err_st;
            }
            if (!this.is_available()) {
                var err_st = new TunnelStatus.with_error(this.get_diagnostic_message(), "tailscale");
                this._emit_status(err_st);
                return err_st;
            }

            ulong link_id = 0;
            var op_canc = this._begin_op_cancellable(cancellable, out link_id);

            try {
                if (!(yield this.daemon.ensure_running_async(op_canc))) {
                    var err_st = new TunnelStatus.with_error(
                        this.daemon.get_last_error() ?? this.get_diagnostic_message(),
                        "tailscale"
                    );
                    this._emit_status(err_st);
                    return err_st;
                }

                var node = (yield this.refresh_status_async(false, op_canc)) ?? new TailscaleNodeStatus();
                if (!op_canc.is_cancelled() && node.backend_state == "Stopped") {
                    string unused_out;
                    yield this._run_cmd_with_auth_prompts(
                        { "up", @"--hostname=$(this.hostname)", "--accept-dns=false", "--reset", "--timeout=15s" },
                        op_canc, out unused_out
                    );
                    node = (yield this.refresh_status_async(false, op_canc)) ?? new TailscaleNodeStatus();
                }

                if (op_canc.is_cancelled()) {
                    var cancel_st = new TunnelStatus.with_error("Tailscale Funnel cancelled.", "tailscale");
                    this._emit_status(cancel_st);
                    return cancel_st;
                }

                if (!node.is_logged_in) {
                    string? login_err;
                    bool logged_in = yield this.login_async(Environment.get_variable("TS_AUTHKEY"), op_canc, out login_err);
                    if (!logged_in) {
                        var err_st = new TunnelStatus.with_error(
                            login_err ?? "Tailscale sign-in is required before starting Funnel.",
                            "tailscale"
                        );
                        this._emit_status(err_st);
                        return err_st;
                    }
                    node = this.cached_node_status;
                }

                this.active_port = port;
                string reset_out;
                yield this._run_cmd_with_auth_prompts({ "funnel", "reset" }, op_canc, out reset_out);

                string funnel_out;
                int exit_code = yield this._run_cmd_with_auth_prompts(
                    { "funnel", "--bg", "--yes", @"http://127.0.0.1:$port" },
                    op_canc, out funnel_out
                );

                string? url = parse_funnel_url(funnel_out);
                if (url == null && !op_canc.is_cancelled()) {
                    var qst = (yield this.daemon.query_status_async(null)) ?? new TailscaleNodeStatus();
                    if (qst.dns_name.length > 0) url = @"https://$(qst.dns_name)";
                }
                if (url == null && node.dns_name.length > 0) url = @"https://$(node.dns_name)";

                if (exit_code == 0 && url != null) {
                    var ok_st = new TunnelStatus.with_url(url, "tailscale");
                    info("Tailscale Funnel active: %s", url);
                    this._emit_status(ok_st);
                    return ok_st;
                }

                this.active_port = 0;
                string detail = funnel_out.strip();
                string err = detail.length > 0
                    ? detail
                    : (op_canc.is_cancelled() ? "Tailscale Funnel cancelled." : "Tailscale Funnel did not return a public .ts.net URL.");
                var fail_st = new TunnelStatus.with_error(err, "tailscale");
                this._emit_status(fail_st);
                return fail_st;
            } finally {
                this._end_op_cancellable(op_canc, cancellable, link_id);
            }
        }

        public void stop() {
            this.cancel_pending_operation();

            this.status_lock.lock();
            bool was_active = this._status.active;
            int port_to_reset = this.active_port;
            this.active_port = 0;
            this._status = new TunnelStatus();
            this._status.provider_id = "tailscale";
            var copy = this._status;
            this.status_lock.unlock();

            if (port_to_reset > 0) this.daemon.reset_funnel_sync();
            if (was_active) this.status_changed(copy);
        }

        public void shutdown_daemon() {
            this.stop();
            this.daemon.shutdown();
        }

        public TunnelStatus get_status() {
            this.status_lock.lock();
            var copy = this._status;
            this.status_lock.unlock();
            return copy;
        }

        public string? get_public_url() {
            this.status_lock.lock();
            string? url = this._status.active ? this._status.public_url : null;
            this.status_lock.unlock();
            return url;
        }

        public bool is_active() {
            this.status_lock.lock();
            bool active = this._status.active;
            this.status_lock.unlock();
            return active;
        }

        ~TailscaleProvider() {
            this.shutdown_daemon();
        }
    }
}
