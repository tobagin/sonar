/*
 * Lifecycle controller for Sonar's embedded userspace tailscaled daemon inside the Flatpak sandbox.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Snapshot of Tailscale daemon and node authentication state.
     */
    public class TailscaleNodeStatus : GLib.Object {
        public bool daemon_running = false;
        public string backend_state = "";
        public string dns_name = "";
        public string auth_url = "";
        public string account_name = "";
        public bool has_funnel_capability = false;

        public bool is_logged_in {
            get {
                return this.daemon_running &&
                       this.backend_state == "Running" &&
                       this.dns_name.length > 0;
            }
        }
    }

    public delegate void TailscaleLineHandler(string line);

    /**
     * Manages embedded userspace `tailscaled` (or host daemon when run natively).
     */
    public class TailscaleDaemon : GLib.Object {
        private string state_dir;
        private string socket_path;
        private string log_path;
        private bool use_embedded_mode;
        private Subprocess? daemon_process = null;
        private Subprocess? active_cmd_process = null;
        private Mutex cmd_lock;
        private string? last_error = null;
        private bool starting_daemon = false;

        public TailscaleDaemon(string data_dir_path, bool isolated_mode = false) {
            this.cmd_lock = Mutex();
            this.state_dir = GLib.Path.build_filename(data_dir_path, "tailscale");
            this.log_path = GLib.Path.build_filename(this.state_dir, "tailscaled.log");

            string? host_sock = _detect_host_socket();
            bool has_daemon_bin = Environment.find_program_in_path("tailscaled") != null;
            bool in_flatpak = FileUtils.test("/.flatpak-info", FileTest.EXISTS);

            this.use_embedded_mode = isolated_mode || in_flatpak || (host_sock == null && has_daemon_bin);

            if (!this.use_embedded_mode && host_sock != null) {
                this.socket_path = host_sock;
            } else if (isolated_mode) {
                if (this.state_dir.length <= 85) {
                    this.socket_path = GLib.Path.build_filename(this.state_dir, "ts.sock");
                } else {
                    this.socket_path = GLib.Path.build_filename(
                        Environment.get_tmp_dir(),
                        @"sonar-ts-$(GLib.Random.int_range(10000, 99999)).sock"
                    );
                }
            } else {
                string? flatpak_id = Environment.get_variable("FLATPAK_ID");
                string runtime_dir = Environment.get_user_runtime_dir();
                if (flatpak_id != null && flatpak_id.length > 0 && runtime_dir.length > 0) {
                    this.socket_path = GLib.Path.build_filename(runtime_dir, "app", flatpak_id, "tailscaled.sock");
                } else if (runtime_dir.length > 0) {
                    this.socket_path = GLib.Path.build_filename(runtime_dir, "sonar", "tailscaled.sock");
                } else {
                    this.socket_path = GLib.Path.build_filename(
                        Environment.get_tmp_dir(),
                        @"sonar-ts-$(Environment.get_user_name()).sock"
                    );
                }
            }
        }

        private static string? _detect_host_socket() {
            if (FileUtils.test("/run/tailscale/tailscaled.sock", FileTest.EXISTS)) {
                return "/run/tailscale/tailscaled.sock";
            }
            if (FileUtils.test("/var/run/tailscale/tailscaled.sock", FileTest.EXISTS)) {
                return "/var/run/tailscale/tailscaled.sock";
            }
            return null;
        }

        public static string[] build_daemon_args(string state_dir, string socket_path) {
            return {
                "tailscaled",
                "--tun=userspace-networking",
                @"--statedir=$state_dir",
                @"--socket=$socket_path",
                "--no-logs-no-support"
            };
        }

        public static string[] build_cli_args(string? socket_path, string[] subcmd) {
            int offset = (socket_path != null && socket_path.length > 0) ? 2 : 1;
            string[] args = new string[offset + subcmd.length];
            args[0] = "tailscale";
            if (offset == 2) {
                args[1] = @"--socket=$socket_path";
            }
            for (int i = 0; i < subcmd.length; i++) {
                args[offset + i] = subcmd[i];
            }
            return args;
        }

        public static TailscaleNodeStatus parse_status_json(string json_str) {
            var st = new TailscaleNodeStatus();
            string trimmed = json_str.strip();
            if (!trimmed.has_prefix("{")) {
                return st;
            }
            try {
                var parser = new Json.Parser();
                parser.load_from_data(trimmed);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
                    return st;
                }
                var obj = root.get_object();
                st.daemon_running = true;
                st.backend_state = _json_str(obj, "BackendState") ?? "";
                st.auth_url = _json_str(obj, "AuthURL") ?? "";

                if (obj.has_member("Self") && obj.get_member("Self").get_node_type() == Json.NodeType.OBJECT) {
                    var self_obj = obj.get_object_member("Self");
                    string dns = _json_str(self_obj, "DNSName") ?? "";
                    if (dns.has_suffix(".")) {
                        dns = dns.substring(0, dns.length - 1);
                    }
                    st.dns_name = dns;
                    st.account_name = _extract_account_name(obj, self_obj);
                    st.has_funnel_capability = _detect_funnel_capability(self_obj);
                }
            } catch (Error e) {
                debug("Tailscale status JSON parse note: %s", e.message);
            }
            return st;
        }

        private static string? _json_str(Json.Object obj, string member) {
            if (!obj.has_member(member) || obj.get_null_member(member)) {
                return null;
            }
            var node = obj.get_member(member);
            if (node.get_node_type() == Json.NodeType.VALUE && node.get_value_type() == typeof(string)) {
                return node.get_string();
            }
            return null;
        }

        private static string _extract_account_name(Json.Object root, Json.Object self_obj) {
            if (!self_obj.has_member("UserID") || self_obj.get_null_member("UserID")) {
                return "";
            }
            if (!root.has_member("User") || root.get_member("User").get_node_type() != Json.NodeType.OBJECT) {
                return "";
            }
            var uid_node = self_obj.get_member("UserID");
            if (uid_node.get_node_type() != Json.NodeType.VALUE) {
                return "";
            }
            string uid_key = uid_node.get_int().to_string();
            var users = root.get_object_member("User");
            if (!users.has_member(uid_key) || users.get_member(uid_key).get_node_type() != Json.NodeType.OBJECT) {
                return "";
            }
            var user_obj = users.get_object_member(uid_key);
            return _json_str(user_obj, "LoginName") ?? _json_str(user_obj, "DisplayName") ?? "";
        }

        private static bool _detect_funnel_capability(Json.Object self_obj) {
            if (self_obj.has_member("CapMap") && self_obj.get_member("CapMap").get_node_type() == Json.NodeType.OBJECT) {
                var cap_map = self_obj.get_object_member("CapMap");
                if (cap_map.has_member("funnel") || cap_map.has_member("https://tailscale.com/cap/funnel-ports")) {
                    return true;
                }
            }
            if (self_obj.has_member("Capabilities") &&
                self_obj.get_member("Capabilities").get_node_type() == Json.NodeType.ARRAY) {
                var caps = self_obj.get_array_member("Capabilities");
                for (uint i = 0; i < caps.get_length(); i++) {
                    var elem = caps.get_element(i);
                    if (elem.get_node_type() == Json.NodeType.VALUE && elem.get_value_type() == typeof(string)) {
                        string c = elem.get_string();
                        if (c == "funnel" || c.has_prefix("https://tailscale.com/cap/funnel")) {
                            return true;
                        }
                    }
                }
            }
            return false;
        }

        public bool has_binaries() {
            if (Environment.find_program_in_path("tailscale") == null) {
                return false;
            }
            if (this.use_embedded_mode && Environment.find_program_in_path("tailscaled") == null) {
                return false;
            }
            return true;
        }

        public bool has_saved_state() {
            return FileUtils.test(GLib.Path.build_filename(this.state_dir, "tailscaled.state"), FileTest.EXISTS);
        }

        public bool is_socket_present() {
            return FileUtils.test(this.socket_path, FileTest.EXISTS);
        }

        public string get_socket_path() {
            return this.socket_path;
        }

        public string get_state_dir() {
            return this.state_dir;
        }

        public bool is_embedded_mode() {
            return this.use_embedded_mode;
        }

        public string? get_last_error() {
            return this.last_error;
        }

        public async TailscaleNodeStatus? query_status_async(Cancellable? cancellable = null) {
            if (Environment.find_program_in_path("tailscale") == null ||
                (cancellable != null && cancellable.is_cancelled())) {
                return new TailscaleNodeStatus();
            }
            try {
                var proc = new Subprocess.newv(
                    build_cli_args(this.socket_path, { "status", "--json" }),
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE
                );
                string stdout_buf;
                string stderr_buf;
                yield proc.communicate_utf8_async(null, cancellable, out stdout_buf, out stderr_buf);
                if (stdout_buf != null && stdout_buf.strip().has_prefix("{")) {
                    return parse_status_json(stdout_buf);
                }
            } catch (Error e) {
                debug("Tailscale status query note: %s", e.message);
            }
            return new TailscaleNodeStatus();
        }

        public async bool ensure_running_async(Cancellable? cancellable = null) {
            this.last_error = null;
            if (!this.has_binaries()) {
                this.last_error = "Tailscale binaries (tailscale / tailscaled) are missing.";
                return false;
            }

            if (!this.use_embedded_mode) {
                var host_status = (yield this.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                if (!host_status.daemon_running) {
                    this.last_error = "Host tailscaled daemon is not responding.";
                }
                return host_status.daemon_running;
            }

            if (this.starting_daemon) {
                for (int i = 0; i < 50 && this.starting_daemon; i++) {
                    if (cancellable != null && cancellable.is_cancelled()) {
                        return false;
                    }
                    Timeout.add(100, () => {
                        this.ensure_running_async.callback();
                        return Source.REMOVE;
                    });
                    yield;
                }
                var probe = (yield this.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                return probe.daemon_running;
            }

            this.starting_daemon = true;
            try {
                if (FileUtils.test(this.socket_path, FileTest.EXISTS)) {
                    var probe = (yield this.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                    if (probe.daemon_running) {
                        return true;
                    }
                    FileUtils.unlink(this.socket_path);
                }

                if (DirUtils.create_with_parents(this.state_dir, 0700) != 0) {
                    this.last_error = @"Failed to create Tailscale state directory: $(this.state_dir)";
                    return false;
                }
                string sock_dir = GLib.Path.get_dirname(this.socket_path);
                if (DirUtils.create_with_parents(sock_dir, 0700) != 0) {
                    this.last_error = @"Failed to create Tailscale socket directory: $sock_dir";
                    return false;
                }

                bool exited_early = false;
                try {
                    var launcher = new SubprocessLauncher(SubprocessFlags.NONE);
                    launcher.set_stdout_file_path("/dev/null");
                    launcher.set_stderr_file_path(this.log_path);

                    var spawned = launcher.spawnv(build_daemon_args(this.state_dir, this.socket_path));
                    this.daemon_process = spawned;
                    spawned.wait_async.begin(null, (obj, res) => {
                        try {
                            spawned.wait_async.end(res);
                        } catch (Error e) {
                        }
                        exited_early = true;
                        if (this.daemon_process == spawned) {
                            this.daemon_process = null;
                        }
                    });
                } catch (Error e) {
                    this.last_error = @"Failed to launch userspace tailscaled: $(e.message)";
                    return false;
                }

                for (int i = 0; i < 50; i++) {
                    if (cancellable != null && cancellable.is_cancelled()) {
                        this.last_error = "Cancelled starting Tailscale daemon.";
                        return false;
                    }
                    if (FileUtils.test(this.socket_path, FileTest.EXISTS)) {
                        var st = (yield this.query_status_async(cancellable)) ?? new TailscaleNodeStatus();
                        if (st.daemon_running) {
                            return true;
                        }
                    }
                    if (exited_early) {
                        break;
                    }
                    Timeout.add(100, () => {
                        this.ensure_running_async.callback();
                        return Source.REMOVE;
                    });
                    yield;
                }

                string tail = this._read_log_tail();
                this.last_error = tail.length > 0
                    ? @"Userspace tailscaled did not become ready: $tail"
                    : "Userspace tailscaled did not become ready in time.";
                return false;
            } finally {
                this.starting_daemon = false;
            }
        }

        private string _read_log_tail() {
            try {
                if (!FileUtils.test(this.log_path, FileTest.EXISTS)) {
                    return "";
                }
                string contents;
                FileUtils.get_contents(this.log_path, out contents);
                string trimmed = contents.strip();
                if (trimmed.length > 360) {
                    trimmed = trimmed.substring(trimmed.length - 360);
                }
                return trimmed;
            } catch (Error e) {
                return "";
            }
        }

        public async int run_cli_streaming_async(
            string[] subcmd,
            Cancellable? cancellable,
            owned TailscaleLineHandler? on_line,
            out string combined_output
        ) {
            combined_output = "";
            if (cancellable != null && cancellable.is_cancelled()) {
                return -1;
            }

            Subprocess proc;
            try {
                proc = new Subprocess.newv(
                    build_cli_args(this.socket_path, subcmd),
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE
                );
            } catch (Error e) {
                combined_output = e.message;
                return -1;
            }

            this.cmd_lock.lock();
            this.active_cmd_process = proc;
            this.cmd_lock.unlock();

            ulong cancel_id = 0;
            if (cancellable != null) {
                cancel_id = cancellable.connect(() => {
                    Idle.add(() => {
                        proc.force_exit();
                        return Source.REMOVE;
                    });
                });
            }

            var sb = new StringBuilder();
            int exit_code = -1;
            try {
                var ds = new DataInputStream(proc.get_stdout_pipe());
                while (true) {
                    string? line = yield ds.read_line_async(Priority.DEFAULT, cancellable);
                    if (line == null) break;
                    sb.append(line);
                    sb.append_c('\n');
                    if (on_line != null) on_line(line);
                }
                yield proc.wait_async(cancellable);
                exit_code = proc.get_if_exited() ? proc.get_exit_status() : -1;
            } catch (Error e) {
                proc.force_exit();
                if (!(e is IOError.CANCELLED)) sb.append(e.message);
                exit_code = -1;
            } finally {
                if (cancellable != null && cancel_id != 0) cancellable.disconnect(cancel_id);
                this.cmd_lock.lock();
                if (this.active_cmd_process == proc) this.active_cmd_process = null;
                this.cmd_lock.unlock();
            }

            combined_output = sb.str.strip();
            return exit_code;
        }

        public void cancel_active_command() {
            this.cmd_lock.lock();
            var proc = this.active_cmd_process;
            this.cmd_lock.unlock();
            if (proc != null) proc.force_exit();
        }

        public void reset_funnel_sync() {
            if (!this.is_socket_present()) return;
            try {
                var proc = new Subprocess.newv(
                    build_cli_args(this.socket_path, { "funnel", "reset" }),
                    SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE
                );
                proc.wait();
            } catch (Error e) {
                debug("Tailscale funnel reset error: %s", e.message);
            }
        }

        public void shutdown() {
            this.cancel_active_command();
            if (this.daemon_process != null) {
                var proc = this.daemon_process;
                this.daemon_process = null;
                try {
                    proc.send_signal((int) ProcessSignal.TERM);
                    proc.wait();
                } catch (Error e) {
                    proc.force_exit();
                }
            }
            if (this.use_embedded_mode && FileUtils.test(this.socket_path, FileTest.EXISTS)) {
                FileUtils.unlink(this.socket_path);
            }
        }

        ~TailscaleDaemon() {
            this.shutdown();
        }
    }
}
