/*
 * Ngrok tunnel provider supporting static domains, regions, saved profiles, and Keyring tokens.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Manages ngrok tunnels via CLI subprocess and local :4040 REST API.
     */
    public class NgrokProvider : GLib.Object, TunnelProvider {
        private Subprocess? ngrok_process;
        private TunnelStatus _status;
        private Mutex status_lock;
        private SecurityManager security_manager;
        private bool auth_token_set;
        private bool ngrok_installed;
        private Cancellable? api_cancellable;

        private const int MAX_RETRY_ATTEMPTS = 3;
        private const int INITIAL_RETRY_DELAY_MS = 1000;
        private int current_retry_attempt = 0;

        public NgrokProvider(bool auto_load_token = true) {
            this._status = new TunnelStatus();
            this._status.provider_id = "ngrok";
            this.status_lock = Mutex();
            this.ngrok_process = null;
            this.auth_token_set = false;
            this.api_cancellable = new Cancellable();
            this.security_manager = SecurityManager.get_default();
            this.ngrok_installed = this._check_ngrok_installation();

            if (!this.ngrok_installed) {
                this._status = new TunnelStatus.with_error(
                    "Ngrok is not available. Please install ngrok to enable tunnel features.",
                    "ngrok"
                );
                return;
            }

            if (auto_load_token) {
                this._migrate_and_load_token_async.begin();
            }
        }

        public string get_provider_id() {
            return "ngrok";
        }

        public string get_display_name() {
            return "ngrok";
        }

        public bool requires_auth_token() {
            return true;
        }

        public bool is_available() {
            this.ngrok_installed = this._check_ngrok_installation();
            return this.ngrok_installed;
        }

        public TunnelAvailability get_availability() {
            if (!this.is_available()) return TunnelAvailability.UNAVAILABLE;
            return this.auth_token_set ? TunnelAvailability.READY : TunnelAvailability.NOT_READY;
        }

        public string get_diagnostic_message() {
            if (!this.is_available()) {
                return "ngrok binary not found in PATH.";
            }
            if (!this.auth_token_set) {
                return "ngrok installed, but no auth token configured yet.";
            }
            return "ngrok is installed and authenticated.";
        }

        public string? get_version() {
            return get_ngrok_version();
        }

        public static string[] build_command_args(int port, string protocol = "http", TunnelProfile? profile = null) {
            var args = new Gee.ArrayList<string>();
            args.add("ngrok");
            args.add(protocol);
            args.add(@"127.0.0.1:$port");
            args.add("--log=stdout");

            if (profile != null) {
                string domain = profile.ngrok_domain.strip();
                if (domain.length > 0) {
                    args.add(@"--url=$domain");
                }
                string region = profile.ngrok_region.strip();
                if (region.length > 0) {
                    args.add(@"--region=$region");
                }
            }

            return args.to_array();
        }

        public static string? parse_tunnels_api_json(string json_response) {
            if (json_response.length == 0) {
                return null;
            }
            try {
                var parser = new Json.Parser();
                parser.load_from_data(json_response);
                var root_node = parser.get_root();
                if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT) {
                    return null;
                }
                var root = root_node.get_object();
                if (!root.has_member("tunnels")) {
                    return null;
                }
                var tunnels = root.get_array_member("tunnels");
                if (tunnels.get_length() > 0) {
                    var tunnel = tunnels.get_object_element(0);
                    if (tunnel.has_member("public_url") && !tunnel.get_null_member("public_url")) {
                        return tunnel.get_string_member("public_url");
                    }
                }
            } catch (Error e) {
                warning("Failed to parse ngrok API response: %s", e.message);
            }
            return null;
        }

        private bool _check_ngrok_installation() {
            try {
                var process = new Subprocess(
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                    "ngrok", "version"
                );
                process.wait();
                return process.get_exit_status() == 0;
            } catch (Error e) {
                return false;
            }
        }

        private void _emit_status(TunnelStatus st) {
            this.status_lock.lock();
            this._status = st;
            this.status_lock.unlock();
            this.status_changed(st);
        }

        private TunnelStatus _inactive_status() {
            var st = new TunnelStatus();
            st.provider_id = "ngrok";
            return st;
        }

        private async void _migrate_and_load_token_async() {
            bool migrated = yield this.security_manager.migrate_ngrok_token();
            if (migrated) {
                debug("Token migration completed");
            }

            var auth_token = yield this._load_auth_token_async();
            if (auth_token != null) {
                this._set_auth_token_internal(auth_token);
                this._emit_status(this._inactive_status());
            } else {
                this._emit_status(new TunnelStatus.with_error(
                    "No NGROK_AUTHTOKEN found. Set NGROK_AUTHTOKEN to use tunnel features.",
                    "ngrok"
                ));
            }
        }

        private async string? _load_auth_token_async() {
            string? auth_token = Environment.get_variable("NGROK_AUTHTOKEN");
            if (auth_token != null && auth_token.length > 0) {
                return auth_token;
            }

            try {
                auth_token = yield this.security_manager.retrieve_credential("ngrok-auth-token");
                if (auth_token != null && auth_token.length > 0) {
                    Environment.set_variable("NGROK_AUTHTOKEN", auth_token, true);
                    return auth_token;
                }
            } catch (GLib.Error e) {
                warning("Failed to load auth token from secure storage: %s", e.message);
            }
            return null;
        }

        public bool set_auth_token(string token) {
            if (token.length < 10) {
                this._emit_status(new TunnelStatus.with_error("Invalid auth token: too short", "ngrok"));
                return false;
            }

            if (this._set_auth_token_internal(token)) {
                this._store_auth_token_async.begin(token, (obj, res) => {
                    try {
                        this._store_auth_token_async.end(res);
                    } catch (GLib.Error e) {
                        warning("Failed to store token securely: %s", e.message);
                    }
                });

                Environment.set_variable("NGROK_AUTHTOKEN", token, true);
                info("Ngrok auth token set successfully");
                this._emit_status(this._inactive_status());
                return true;
            }

            this._emit_status(new TunnelStatus.with_error("Failed to set ngrok auth token", "ngrok"));
            return false;
        }

        private async void _store_auth_token_async(string token) throws GLib.Error {
            yield this.security_manager.store_credential(
                "ngrok-auth-token", token, "Ngrok Authentication Token"
            );
        }

        private bool _set_auth_token_internal(string token) {
            try {
                var process = new Subprocess(
                    SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_PIPE,
                    "ngrok", "config", "add-authtoken", token
                );
                process.wait();
                if (process.get_exit_status() == 0) {
                    this.auth_token_set = true;
                    return true;
                }
            } catch (Error e) {
                warning("Failed to set ngrok auth token: %s", e.message);
            }
            return false;
        }

        public void refresh_auth_token() {
            this.status_lock.lock();
            this.auth_token_set = false;
            this.status_lock.unlock();

            this._refresh_auth_token_async.begin((obj, res) => {
                this._refresh_auth_token_async.end(res);
            });
        }

        private async void _refresh_auth_token_async() {
            var auth_token = yield this._load_auth_token_async();

            if (auth_token != null) {
                if (this._set_auth_token_internal(auth_token)) {
                    info("Ngrok auth token refreshed successfully");
                    this._emit_status(this._inactive_status());
                } else {
                    this._emit_status(new TunnelStatus.with_error("Failed to refresh ngrok auth token", "ngrok"));
                }
            } else {
                this._emit_status(new TunnelStatus.with_error(
                    "No NGROK_AUTHTOKEN found. Set NGROK_AUTHTOKEN to use tunnel features.",
                    "ngrok"
                ));
            }
        }

        public async TunnelStatus start_async(int port, TunnelProfile? profile = null, Cancellable? cancellable = null) {
            this.current_retry_attempt = 0;
            TunnelStatus? last_status = null;

            while (this.current_retry_attempt < MAX_RETRY_ATTEMPTS) {
                last_status = yield this._start_async_internal(port, "http", profile, cancellable);
                if (last_status.active) {
                    this.current_retry_attempt = 0;
                    return last_status;
                }

                if (cancellable != null && cancellable.is_cancelled()) {
                    return last_status;
                }

                if (last_status.error != null &&
                    (last_status.error.contains("auth token") ||
                     last_status.error.contains("Invalid port"))) {
                    return last_status;
                }

                this.current_retry_attempt++;
                if (this.current_retry_attempt < MAX_RETRY_ATTEMPTS) {
                    int delay_ms = INITIAL_RETRY_DELAY_MS * (1 << (this.current_retry_attempt - 1));
                    warning("Tunnel start failed (attempt %d/%d), retrying in %dms: %s",
                            this.current_retry_attempt, MAX_RETRY_ATTEMPTS, delay_ms,
                            last_status.error ?? "unknown error");
                    retry_progress(this.current_retry_attempt, MAX_RETRY_ATTEMPTS, delay_ms);
                    yield this._wait_async(delay_ms);
                }
            }

            this.status_lock.lock();
            this._status = new TunnelStatus.with_error(
                @"Failed to start tunnel after $(MAX_RETRY_ATTEMPTS) attempts: $(last_status != null ? last_status.error : "unknown error")",
                "ngrok"
            );
            this.status_lock.unlock();
            this.status_changed(this._status);
            this.current_retry_attempt = 0;
            return this._status;
        }

        private async TunnelStatus _start_async_internal(int port, string protocol, TunnelProfile? profile, Cancellable? cancellable) {
            this.status_lock.lock();
            if (this._status.active) {
                this.status_lock.unlock();
                return this._status;
            }
            if (port < 1 || port > 65535) {
                this._status = new TunnelStatus.with_error(@"Invalid port: $(port)", "ngrok");
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }
            if (!this.auth_token_set) {
                this._status = new TunnelStatus.with_error("Cannot start tunnel without auth token", "ngrok");
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }

            try {
                string[] args = build_command_args(port, protocol, profile);
                info("Starting ngrok tunnel on port %d...", port);
                this.ngrok_process = new Subprocess.newv(
                    args,
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
                );
                this.status_lock.unlock();

                var public_url = yield this._wait_for_ngrok_ready_async(cancellable);
                if (public_url == null) {
                    public_url = yield this._get_tunnel_url_async();
                }

                this.status_lock.lock();
                if (public_url != null) {
                    this._status = new TunnelStatus.with_url(public_url, "ngrok");
                    info("Ngrok tunnel started: %s", public_url);
                } else {
                    this._status = new TunnelStatus.with_error("Failed to get tunnel URL from ngrok API", "ngrok");
                    this._stop_process();
                }
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            } catch (Error e) {
                this.status_lock.lock();
                this._status = new TunnelStatus.with_error(@"Failed to start tunnel: $(e.message)", "ngrok");
                this._stop_process();
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }
        }

        public void stop() {
            this.status_lock.lock();
            if (!this._status.active && this.ngrok_process == null) {
                this.status_lock.unlock();
                return;
            }
            info("Stopping ngrok tunnel...");
            this._stop_process();
            this._status = new TunnelStatus();
            this._status.provider_id = "ngrok";
            this.status_lock.unlock();
            this.status_changed(this._status);
        }

        private void _stop_process() {
            if (this.ngrok_process != null) {
                this.ngrok_process.force_exit();
                this.ngrok_process = null;
            }
        }

        private async string? _get_tunnel_url_async() {
            try {
                var session = new Soup.Session();
                var message = new Soup.Message("GET", "http://127.0.0.1:4040/api/tunnels");
                var response = yield session.send_async(message, Priority.DEFAULT, this.api_cancellable);
                if (message.status_code != 200) {
                    return null;
                }
                var data_stream = new DataInputStream(response);
                var response_data = new StringBuilder();
                string? line;
                while ((line = yield data_stream.read_line_async(Priority.DEFAULT, this.api_cancellable)) != null) {
                    response_data.append(line);
                }
                return parse_tunnels_api_json(response_data.str);
            } catch (Error e) {
                return null;
            }
        }

        private async void _wait_async(int milliseconds) {
            Timeout.add(milliseconds, () => {
                this._wait_async.callback();
                return Source.REMOVE;
            });
            yield;
        }

        private async string? _wait_for_ngrok_ready_async(Cancellable? cancellable) {
            for (int i = 0; i < 20; i++) {
                if (cancellable != null && cancellable.is_cancelled()) {
                    return null;
                }
                yield this._wait_async(500);
                if (this.ngrok_process != null && this.ngrok_process.get_identifier() == null) {
                    return null;
                }
                var url = yield this._get_tunnel_url_async();
                if (url != null) {
                    return url;
                }
            }
            return null;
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

        public void kill_all() {
            try {
                var process = new Subprocess(SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE, "pkill", "-f", "ngrok");
                process.wait();
                this.status_lock.lock();
                this._status = new TunnelStatus();
                this._status.provider_id = "ngrok";
                this.ngrok_process = null;
                this.status_lock.unlock();
                this.status_changed(this._status);
            } catch (Error e) {
                warning("Error killing ngrok processes: %s", e.message);
            }
        }

        public static string? get_ngrok_version() {
            try {
                var process = new Subprocess(
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                    "ngrok", "version"
                );
                var data_stream = new DataInputStream(process.get_stdout_pipe());
                var version_output = data_stream.read_line();
                process.wait();
                if (process.get_exit_status() == 0 && version_output != null) {
                    return version_output.strip();
                }
            } catch (Error e) {
                debug("Error getting ngrok version: %s", e.message);
            }
            return null;
        }

        ~NgrokProvider() {
            this.api_cancellable.cancel();
            if (this._status.active) {
                this.stop();
            }
        }
    }
}
