/*
 * Local / LAN endpoint provider requiring zero external binaries or network accounts.
 */

using GLib;

namespace Sonar {

    /**
     * Exposes loopback and detected LAN IPv4 addresses immediately without external tunnels.
     */
    public class LocalProvider : GLib.Object, TunnelProvider {
        private TunnelStatus _status;
        private Mutex status_lock;

        public LocalProvider() {
            this._status = new TunnelStatus();
            this._status.provider_id = "local";
            this.status_lock = Mutex();
        }

        public string get_provider_id() {
            return "local";
        }

        public string get_display_name() {
            return "Local / LAN Only";
        }

        public bool requires_auth_token() {
            return false;
        }

        public bool is_available() {
            return true;
        }

        public TunnelAvailability get_availability() {
            return TunnelAvailability.READY;
        }

        public string get_diagnostic_message() {
            return "Ready — offline loopback and local network endpoints (no external tunnel).";
        }

        public string? get_version() {
            return Config.VERSION;
        }

        public static Gee.ArrayList<string> parse_ip_addr_output(string output, int port) {
            var urls = new Gee.ArrayList<string>();
            try {
                var re = new Regex("inet\\s+([0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+)/");
                MatchInfo mi;
                re.match(output, 0, out mi);
                while (mi.matches()) {
                    string? ip = mi.fetch(1);
                    if (ip != null && !ip.has_prefix("127.") && ip != "0.0.0.0") {
                        string url = @"http://$ip:$port";
                        if (!urls.contains(url)) {
                            urls.add(url);
                        }
                    }
                    mi.next();
                }
            } catch (RegexError e) {
                warning("Failed parsing IP addresses: %s", e.message);
            }
            return urls;
        }

        public static Gee.ArrayList<string> detect_endpoints(int port) {
            var urls = new Gee.ArrayList<string>();
            urls.add(@"http://127.0.0.1:$port");

            try {
                var sock = new Socket(SocketFamily.IPV4, SocketType.DATAGRAM, SocketProtocol.UDP);
                var remote = new InetSocketAddress(new InetAddress.from_string("192.0.2.1"), 80);
                sock.connect(remote);
                var local_addr = sock.get_local_address() as InetSocketAddress;
                if (local_addr != null) {
                    string ip = local_addr.get_address().to_string();
                    if (ip != "127.0.0.1" && ip != "0.0.0.0") {
                        string url = @"http://$ip:$port";
                        if (!urls.contains(url)) {
                            urls.add(url);
                        }
                    }
                }
            } catch (Error e) {
                debug("UDP LAN route probe skipped: %s", e.message);
            }

            if (Environment.find_program_in_path("ip") != null) {
                try {
                    var proc = new Subprocess(
                        SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                        "ip", "-4", "-o", "addr", "show", "scope", "global"
                    );
                    string out_str;
                    string err_str;
                    proc.communicate_utf8(null, null, out out_str, out err_str);
                    if (proc.get_exit_status() == 0 && out_str != null) {
                        foreach (var lan in parse_ip_addr_output(out_str, port)) {
                            if (!urls.contains(lan)) {
                                urls.add(lan);
                            }
                        }
                    }
                } catch (Error e) {
                    debug("ip addr inspection skipped: %s", e.message);
                }
            }

            return urls;
        }

        public async TunnelStatus start_async(int port, TunnelProfile? profile = null, Cancellable? cancellable = null) {
            this.status_lock.lock();
            if (port < 1 || port > 65535) {
                this._status = new TunnelStatus.with_error(@"Invalid port: $port", "local");
                this.status_lock.unlock();
                this.status_changed(this._status);
                return this._status;
            }

            var endpoints = detect_endpoints(port);
            this._status = new TunnelStatus.with_url(endpoints.get(0), "local");
            this._status.extra_urls = endpoints;
            this.status_lock.unlock();
            this.status_changed(this._status);
            return this._status;
        }

        public void stop() {
            this.status_lock.lock();
            if (!this._status.active) {
                this.status_lock.unlock();
                return;
            }
            this._status = new TunnelStatus();
            this._status.provider_id = "local";
            this.status_lock.unlock();
            this.status_changed(this._status);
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
    }
}
