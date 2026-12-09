/*
 * libsoup HTTP server for receiving webhook requests.
 */

using Soup;
using GLib;

namespace Sonar {

    /**
     * HTTP server for receiving webhook requests using libsoup.
     */
    public class WebhookServer : Object {
        private Soup.Server server;
        private RequestStorage storage;
        private RateLimiter rate_limiter;
        private int port;
        private string host;
        private bool is_running;

        private bool forwarding_enabled = false;
        private Gee.ArrayList<string> forward_urls;
        private bool preserve_method = true;
        private bool forward_headers = true;

        public MockManager mock_manager { get; private set; }
        public SignatureProfileManager signature_manager { get; private set; }
        public ForwardingManager forwarding_manager { get; private set; }
        public CollectionManager collection_manager { get; private set; }
        private Gee.ArrayList<Soup.WebsocketConnection> active_ws_connections;

        public signal void request_received(WebhookRequest request);
        public signal void request_forwarded(WebhookRequest request);
        public signal void ws_frame_received(WebhookRequest request, WebSocketFrame frame);

        public WebhookServer(RequestStorage request_storage) {
            this.storage = request_storage;
            this.rate_limiter = new RateLimiter(100, 200, 1000);
            this.port = 8000;
            this.host = "127.0.0.1";
            this.is_running = false;

            this.forward_urls = new Gee.ArrayList<string>();
            this.active_ws_connections = new Gee.ArrayList<Soup.WebsocketConnection>();
            this.mock_manager = new MockManager(request_storage.get_data_dir_path());
            this.signature_manager = new SignatureProfileManager(request_storage.get_data_dir_path());
            this.forwarding_manager = new ForwardingManager(request_storage.get_data_dir_path());
            this.collection_manager = new CollectionManager(request_storage.get_data_dir_path());
            this.forwarding_manager.forwarding_completed.connect((req) => this.request_forwarded(req));

            this.server = new Soup.Server("server-header", @"Sonar-Vala/$(Config.VERSION)");
            this._setup_routes();
        }

        private void _setup_routes() {
            this.server.add_handler("/health", (server, msg, path, query) => {
                var response_data = """{"status": "healthy"}""";
                msg.set_status(200, null);
                msg.set_response("application/json", Soup.MemoryUse.COPY, response_data.data);
            });

            this.server.add_websocket_handler("/ws", null, null, (srv, msg, path, conn) => {
                this._handle_websocket(msg, path, conn);
            });

            this.server.add_handler(null, (server, msg, path, query) => {
                if (path == "/" && msg.get_method() == "GET") {
                    this._serve_landing_page(msg);
                    return;
                }
                this._handle_webhook_request(msg, path, query);
            });
        }

        private void _serve_landing_page(Soup.ServerMessage msg) {
            var response_data = LandingPage.render_html(Config.VERSION);
            msg.set_status(200, null);
            msg.set_response("text/html", Soup.MemoryUse.COPY, response_data.data);
        }

        private void _handle_webhook_request(Soup.ServerMessage msg, string path, HashTable<string, string>? query) {
            if (path == "/health") return;

            if (!this.rate_limiter.check_rate_limit(path)) {
                var error_response = """{"status": "error", "message": "Rate limit exceeded", "retry_after": 1}""";
                msg.set_status(429, null);
                msg.set_response("application/json", Soup.MemoryUse.COPY, error_response.data);
                return;
            }

            var method = msg.get_method();
            var headers = new HashTable<string, string>(str_hash, str_equal);
            var query_params = new HashTable<string, string>(str_hash, str_equal);

            msg.get_request_headers().foreach((name, value) => headers.set(name, value));
            if (query != null) {
                query.foreach((key, val) => query_params.set(key, val));
            }

            var body_bytes = msg.get_request_body();
            string body = "";
            if (body_bytes != null && body_bytes.length > 0) {
                body = (string) body_bytes.data;
            }

            var request_headers = msg.get_request_headers();
            string? content_type = request_headers.get_content_type(null);
            int64 content_length = request_headers.get_content_length();

            bool is_valid;
            string[] warnings;
            var webhook_request = RequestSanitizer.sanitize(
                method, path, headers, body, query_params, content_type, content_length,
                out is_valid, out warnings
            );

            if (warnings.length > 0) {
                warning("Webhook validation warnings: %s", string.joinv(", ", warnings));
            }

            if (!is_valid || webhook_request == null) {
                var error_response = """{"status": "error", "message": "Invalid request data", "errors": ["%s"]}""".printf(
                    string.joinv("\", \"", warnings)
                );
                msg.set_status(400, null);
                msg.set_response("application/json", Soup.MemoryUse.COPY, error_response.data);
                return;
            }

            ProviderDetector.annotate_request(webhook_request);
            this.signature_manager.verify_request(webhook_request);

            if ((webhook_request.content_type ?? "").down().contains("text/event-stream")) {
                webhook_request.protocol = "SSE";
                webhook_request.sse_events = SseParser.parse(webhook_request.body);
            }

            this.storage.add_request(webhook_request);
            this.request_received(webhook_request);

            bool has_targets = this.forward_urls.size > 0 || this.forwarding_manager.has_enabled_rules();
            var mock_eval = this.mock_manager.evaluate(webhook_request);
            if (mock_eval != null) {
                if (mock_eval.allow_forwarding && this.forwarding_enabled && has_targets) {
                    this.forwarding_manager.forward_request_async.begin(
                        webhook_request, this.forward_urls, this.preserve_method, this.forward_headers, this.storage
                    );
                }

                if (mock_eval.delay_ms > 0) {
                    msg.pause();
                    Timeout.add((uint) mock_eval.delay_ms, () => {
                        this._send_mock_response(msg, mock_eval);
                        msg.unpause();
                        return Source.REMOVE;
                    });
                } else {
                    this._send_mock_response(msg, mock_eval);
                }
                info("Mock response (%s, HTTP %d, delay %dms) for %s %s",
                     mock_eval.matched_rule_name, mock_eval.status_code, mock_eval.delay_ms, method, path);
                return;
            }

            if (this.forwarding_enabled && has_targets) {
                this.forwarding_manager.forward_request_async.begin(
                    webhook_request, this.forward_urls, this.preserve_method, this.forward_headers, this.storage
                );
            }

            info("Received %s request to %s", method, webhook_request.path);

            string success_response;
            if (warnings.length > 0) {
                success_response = """{"status": "received", "message": "Webhook received successfully", "request_id": "%s", "timestamp": "%s", "warnings": ["%s"]}""".printf(
                    webhook_request.id, webhook_request.timestamp.format_iso8601(), string.joinv("\", \"", warnings)
                );
            } else {
                success_response = """{"status": "received", "message": "Webhook received successfully", "request_id": "%s", "timestamp": "%s"}""".printf(
                    webhook_request.id, webhook_request.timestamp.format_iso8601()
                );
            }

            msg.set_status(200, null);
            msg.set_response("application/json", Soup.MemoryUse.COPY, success_response.data);
        }

        private void _send_mock_response(Soup.ServerMessage msg, MockEvaluation eval) {
            var resp_headers = msg.get_response_headers();
            eval.headers.foreach((k, v) => {
                if (k.down() != "content-type" && k.down() != "content-length") {
                    resp_headers.replace(k, v);
                }
            });
            msg.set_status(eval.status_code, null);
            msg.set_response(eval.content_type, Soup.MemoryUse.COPY, eval.body.data);
        }

        public void start(int port = 8000, string host = "127.0.0.1") throws Error {
            if (this.is_running) {
                warning("Server is already running");
                return;
            }
            this.port = port;
            this.host = host;
            var address = new InetSocketAddress.from_string(host, (uint16) port);
            this.server.listen(address, 0);
            this.is_running = true;
            info("Webhook server starting on %s:%d", this.host, this.port);
        }

        private void _handle_websocket(Soup.ServerMessage msg, string path, Soup.WebsocketConnection conn) {
            var headers = new HashTable<string, string>(str_hash, str_equal);
            msg.get_request_headers().foreach((name, value) => headers.set(name, value));

            var req = new WebhookRequest.full(
                "WS", path, headers, "",
                new HashTable<string, string>(str_hash, str_equal),
                "websocket", 0
            );
            req.protocol = "WEBSOCKET";
            this.active_ws_connections.add(conn);
            this.storage.add_request(req);
            this.request_received(req);

            conn.message.connect((data_type, bytes) => {
                string opcode = (data_type == (int) Soup.WebsocketDataType.TEXT) ? "TEXT" : "BINARY";
                string payload = _bytes_to_string(bytes);
                if (req.ws_frames.size < 200) {
                    var frame = new WebSocketFrame.with_data("IN", opcode, payload);
                    req.ws_frames.add(frame);
                    this.storage.save_history();
                    this.ws_frame_received(req, frame);
                }
            });

            conn.closed.connect(() => {
                this.active_ws_connections.remove(conn);
            });
        }

        private static string _bytes_to_string(Bytes? bytes) {
            if (bytes == null || bytes.get_size() == 0) return "";
            unowned uint8[] raw = bytes.get_data();
            var buf = new uint8[raw.length + 1];
            Memory.copy(buf, raw, raw.length);
            buf[raw.length] = 0;
            string s = (string) buf;
            return s.validate() ? s : Base64.encode(raw);
        }

        public void stop() {
            if (!this.is_running) return;
            info("Stopping webhook server...");
            foreach (var conn in this.active_ws_connections.to_array()) {
                if (conn.get_state() == Soup.WebsocketState.OPEN) {
                    conn.close(1000, "Server stopped");
                }
            }
            this.active_ws_connections.clear();
            this.server.disconnect();
            this.is_running = false;
            info("Webhook server stopped");
        }

        public int get_port() { return this.port; }
        public string get_url() { return @"http://$(this.host):$(this.port)"; }
        public bool get_is_running() { return this.is_running; }

        public static bool is_address_in_use_error(Error e) {
            if (e is IOError.ADDRESS_IN_USE) {
                return true;
            }
            string msg = e.message.down();
            return msg.contains("address already in use") || msg.contains("already in use");
        }

        public static int find_available_port(int start_port = 8001, string host = "127.0.0.1") {
            var inet = new InetAddress.from_string(host);
            if (inet == null) {
                return -1;
            }

            int candidate = start_port < 1024 ? 1024 : start_port;
            for (int offset = 0; offset < 100 && candidate + offset <= 65535; offset++) {
                int port = candidate + offset;
                try {
                    var socket = new Socket(SocketFamily.IPV4, SocketType.STREAM, SocketProtocol.TCP);
                    var addr = new InetSocketAddress(inet, (uint16) port);
                    socket.bind(addr, false);
                    socket.listen();
                    socket.close();
                    return port;
                } catch (Error e) {
                    // Port unavailable; probe next candidate.
                }
            }

            try {
                var socket = new Socket(SocketFamily.IPV4, SocketType.STREAM, SocketProtocol.TCP);
                var addr = new InetSocketAddress(inet, 0);
                socket.bind(addr, false);
                socket.listen();
                var local = socket.get_local_address() as InetSocketAddress;
                int assigned = local != null ? (int) local.get_port() : -1;
                socket.close();
                if (assigned >= 1024) {
                    return assigned;
                }
            } catch (Error e) {
                debug("Failed to probe ephemeral port: %s", e.message);
            }

            return -1;
        }

        public void set_forwarding_enabled(bool enabled) { this.forwarding_enabled = enabled; }
        public bool is_forwarding_enabled() { return this.forwarding_enabled; }

        public void set_forward_urls(Gee.ArrayList<string> urls) {
            var validated_urls = new Gee.ArrayList<string>();
            foreach (var url in urls) {
                string? error;
                if (ValidationUtils.validate_forward_url(url, true, out error)) {
                    validated_urls.add(url);
                } else {
                    warning("Skipping invalid forward URL '%s': %s", url, error ?? "Unknown error");
                }
            }
            this.forward_urls = validated_urls;
        }

        public Gee.ArrayList<string> get_forward_urls() { return this.forward_urls; }
        public void set_preserve_method(bool preserve) { this.preserve_method = preserve; }
        public bool get_preserve_method() { return this.preserve_method; }
        public void set_forward_headers(bool forward) { this.forward_headers = forward; }
        public bool get_forward_headers() { return this.forward_headers; }

        public void set_rate_limiting_enabled(bool enabled) { this.rate_limiter.set_enabled(enabled); }
        public bool is_rate_limiting_enabled() { return this.rate_limiter.is_enabled(); }
        public void configure_rate_limit(int requests_per_second, int burst_size) { this.rate_limiter.configure(requests_per_second, burst_size); }
        public RateLimiter get_rate_limiter() { return this.rate_limiter; }
    }
}
