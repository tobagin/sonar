/*
 * Cloudflare Quick Tunnel provider wrapping cloudflared without requiring an account or token.
 */

using GLib;

namespace Sonar {

    /**
     * Spawns `cloudflared tunnel --url` and extracts the trycloudflare.com HTTPS endpoint.
     */
    public class CloudflaredProvider : GLib.Object, TunnelProvider {
        private Subprocess? process = null;
        private Cancellable? drain_cancellable = null;
        private TunnelStatus _status;
        private Mutex status_lock;

        public CloudflaredProvider() {
            this._status = new TunnelStatus();
            this._status.provider_id = "cloudflared";
            this.status_lock = Mutex();
        }

        public string get_provider_id() {
            return "cloudflared";
        }

        public string get_display_name() {
            return "Cloudflare";
        }

        public bool requires_auth_token() {
            return false;
        }

        public bool is_available() {
            return Environment.find_program_in_path("cloudflared") != null;
        }

        public TunnelAvailability get_availability() {
            return this.is_available() ? TunnelAvailability.READY : TunnelAvailability.UNAVAILABLE;
        }

        public string get_diagnostic_message() {
            if (!this.is_available()) {
                return "cloudflared binary not found in PATH.";
            }
            return "Ready — zero-account quick HTTPS tunnels via cloudflared.";
        }

        public static string parse_version(string raw_output) {
            try {
                var re = new Regex("([0-9]+\\.[0-9]+(?:\\.[0-9]+)*(?:-[a-zA-Z0-9.-]+)?)");
                MatchInfo mi;
                if (re.match(raw_output, 0, out mi)) {
                    return mi.fetch(1);
                }
            } catch (RegexError e) {
                warning("Cloudflared version regex error: %s", e.message);
            }
            return raw_output.strip();
        }

        public string? get_version() {
            if (!this.is_available()) {
                return null;
            }
            try {
                var proc = new Subprocess(
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                    "cloudflared", "--version"
                );
                var ds = new DataInputStream(proc.get_stdout_pipe());
                string? line = ds.read_line();
                proc.wait();
                if (proc.get_exit_status() == 0 && line != null) {
                    return parse_version(line);
                }
            } catch (Error e) {
                debug("Failed to read cloudflared version: %s", e.message);
            }
            return null;
        }

        public static string[] build_command_args(int port) {
            return {
                "cloudflared",
                "tunnel",
                "--url",
                @"http://127.0.0.1:$port",
                "--no-autoupdate"
            };
        }

        public static string? parse_quick_tunnel_url(string text) {
            try {
                var re = new Regex("https://[a-zA-Z0-9-]+\\.trycloudflare\\.com");
                MatchInfo mi;
                if (re.match(text, 0, out mi)) {
                    return mi.fetch(0);
                }
            } catch (RegexError e) {
                warning("Cloudflare regex error: %s", e.message);
            }
            return null;
        }

        public async TunnelStatus start_async(int port, TunnelProfile? profile = null, Cancellable? cancellable = null) {
            this.status_lock.lock();
            if (this._status.active) {
                this.status_lock.unlock();
                return this._status;
            }
            if (port < 1 || port > 65535) {
                this._status = new TunnelStatus.with_error(@"Invalid port: $port", "cloudflared");
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }
            if (!this.is_available()) {
                this._status = new TunnelStatus.with_error(
                    "cloudflared is not installed in PATH.",
                    "cloudflared"
                );
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }

            this.drain_cancellable = new Cancellable();
            string[] args = build_command_args(port);

            try {
                info("Starting Cloudflare Quick Tunnel on port %d...", port);
                this.process = new Subprocess.newv(
                    args,
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE
                );
                this.status_lock.unlock();
            } catch (Error e) {
                this._status = new TunnelStatus.with_error(@"Failed to start cloudflared: $(e.message)", "cloudflared");
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }

            var stream = new DataInputStream(this.process.get_stdout_pipe());
            var startup_cancel = new Cancellable();
            ulong ext_handler = 0;
            if (cancellable != null) {
                ext_handler = cancellable.cancelled.connect(() => startup_cancel.cancel());
            }
            uint timeout_id = Timeout.add_seconds(15, () => {
                startup_cancel.cancel();
                return Source.REMOVE;
            });

            string? found_url = null;
            try {
                string? line;
                while ((line = yield stream.read_line_async(Priority.DEFAULT, startup_cancel)) != null) {
                    found_url = parse_quick_tunnel_url(line);
                    if (found_url != null) {
                        break;
                    }
                }
            } catch (Error e) {
                debug("Cloudflared startup read stopped: %s", e.message);
            }

            if (timeout_id != 0) {
                Source.remove(timeout_id);
            }
            if (cancellable != null && ext_handler != 0) {
                cancellable.disconnect(ext_handler);
            }

            this.status_lock.lock();
            if (found_url != null) {
                this._status = new TunnelStatus.with_url(found_url, "cloudflared");
                info("Cloudflare Quick Tunnel active: %s", found_url);
                this._drain_stream_async.begin(stream, this.drain_cancellable);
            } else {
                this._status = new TunnelStatus.with_error(
                    "Timed out waiting for trycloudflare.com URL from cloudflared",
                    "cloudflared"
                );
                this._stop_process();
            }
            this.status_lock.unlock();
            this.status_changed(this._status);
            return this._status;
        }

        private async void _drain_stream_async(DataInputStream stream, Cancellable cancel) {
            try {
                while (!cancel.is_cancelled()) {
                    var line = yield stream.read_line_async(Priority.LOW, cancel);
                    if (line == null) {
                        break;
                    }
                }
            } catch (Error e) {
                debug("Cloudflared stream drain ended: %s", e.message);
            }
        }

        public void stop() {
            this.status_lock.lock();
            if (!this._status.active && this.process == null) {
                this.status_lock.unlock();
                return;
            }
            info("Stopping Cloudflare Quick Tunnel...");
            this._stop_process();
            this._status = new TunnelStatus();
            this._status.provider_id = "cloudflared";
            this.status_lock.unlock();
            this.status_changed(this._status);
        }

        private void _stop_process() {
            if (this.drain_cancellable != null) {
                this.drain_cancellable.cancel();
                this.drain_cancellable = null;
            }
            if (this.process != null) {
                this.process.force_exit();
                this.process = null;
            }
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

        ~CloudflaredProvider() {
            this.stop();
        }
    }
}
