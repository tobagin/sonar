/*
 * Localhost-only Streamable HTTP transport for the Sonar MCP server.
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    /**
     * Represents a single recorded MCP tool invocation for UI display.
     */
    public class McpActivityEntry : GLib.Object {
        public string timestamp_str { get; private set; }
        public string tool_name { get; private set; }
        public bool success { get; private set; }
        public string summary { get; private set; }

        public McpActivityEntry(string tool_name, bool success, string summary) {
            this.timestamp_str = new DateTime.now_local().format("%H:%M:%S");
            this.tool_name = tool_name;
            this.success = success;
            this.summary = summary;
        }
    }

    /**
     * Loopback-bound (127.0.0.1) Streamable HTTP wrapper around McpServer.
     */
    public class McpHttpServer : GLib.Object {
        private const int MAX_ACTIVITY_ENTRIES = 25;

        private McpServer mcp_server;
        private Soup.Server soup_server;
        private string session_id;

        public bool is_running { get; private set; default = false; }
        public int port { get; private set; default = 8765; }
        public string? last_error { get; private set; default = null; }
        public Gee.ArrayList<McpActivityEntry> recent_activity { get; private set; }

        public bool read_only {
            get { return this.mcp_server.read_only; }
            set { this.mcp_server.read_only = value; }
        }

        public bool redact_default {
            get { return this.mcp_server.redact_default; }
            set { this.mcp_server.redact_default = value; }
        }

        public signal void status_changed();
        public signal void activity_logged(McpActivityEntry entry);
        public signal void activity_cleared();

        public McpHttpServer(RequestStorage storage,
                             MockManager mock_manager,
                             TunnelManager? tunnel_manager = null,
                             WebhookServer? webhook_server = null) {
            this._init_with_server(new McpServer.live(storage, mock_manager, tunnel_manager, webhook_server));
        }

        private void _init_with_server(McpServer server) {
            this.mcp_server = server;
            this.session_id = Uuid.string_random();
            this.recent_activity = new Gee.ArrayList<McpActivityEntry>();
            this.soup_server = new Soup.Server("server-header", @"Sonar-MCP/$(Config.VERSION)");

            this.mcp_server.tool_called.connect((tool_name, success, summary) => {
                var entry = new McpActivityEntry(tool_name, success, summary);
                this.recent_activity.insert(0, entry);
                while (this.recent_activity.size > MAX_ACTIVITY_ENTRIES) {
                    this.recent_activity.remove_at(this.recent_activity.size - 1);
                }
                this.activity_logged(entry);
            });

            this._setup_routes();
        }

        private void _setup_routes() {
            this.soup_server.add_handler("/health", (srv, msg, path, query) => {
                string body = "{\"status\":\"ok\",\"server\":\"sonar-mcp\",\"version\":\"%s\",\"port\":%d,\"read_only\":%s,\"redact_default\":%s}".printf(
                    Config.VERSION,
                    this.port,
                    this.read_only ? "true" : "false",
                    this.redact_default ? "true" : "false"
                );
                msg.set_status(200, null);
                msg.set_response("application/json", Soup.MemoryUse.COPY, body.data);
            });

            this.soup_server.add_handler("/mcp", (srv, msg, path, query) => {
                this._handle_mcp_request(msg);
            });

            this.soup_server.add_handler("/", (srv, msg, path, query) => {
                if (path == "/" || path == "/mcp") {
                    this._handle_mcp_request(msg);
                } else {
                    msg.set_status(404, null);
                    msg.set_response("application/json", Soup.MemoryUse.COPY, "{\"error\":\"Not found\"}".data);
                }
            });
        }

        private void _handle_mcp_request(Soup.ServerMessage msg) {
            string? origin = msg.get_request_headers().get_one("Origin");
            if (origin != null && origin.strip().length > 0 && !_is_allowed_loopback_origin(origin.strip())) {
                msg.set_status(403, null);
                msg.set_response(
                    "application/json",
                    Soup.MemoryUse.COPY,
                    "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32000,\"message\":\"Forbidden origin\"}}".data
                );
                return;
            }

            if (origin != null && origin.strip().length > 0) {
                var resp_headers = msg.get_response_headers();
                resp_headers.replace("Access-Control-Allow-Origin", origin.strip());
                resp_headers.replace("Vary", "Origin");
            }

            string method = msg.get_method();
            if (method == "OPTIONS") {
                var resp_headers = msg.get_response_headers();
                resp_headers.replace("Access-Control-Allow-Methods", "POST, OPTIONS");
                resp_headers.replace("Access-Control-Allow-Headers", "Content-Type, Mcp-Session-Id");
                msg.set_status(204, null);
                return;
            }

            if (method == "GET") {
                msg.get_response_headers().replace("Allow", "POST, OPTIONS");
                msg.set_status(405, null);
                msg.set_response(
                    "application/json",
                    Soup.MemoryUse.COPY,
                    "{\"error\":\"Method not allowed; use POST\"}".data
                );
                return;
            }

            if (method != "POST") {
                msg.set_status(405, null);
                msg.set_response("application/json", Soup.MemoryUse.COPY, "{\"error\":\"Method not allowed\"}".data);
                return;
            }

            string body = _read_body_utf8(msg.get_request_body());
            if (body.strip().length == 0) {
                msg.set_status(400, null);
                msg.set_response(
                    "application/json",
                    Soup.MemoryUse.COPY,
                    "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32600,\"message\":\"Empty request body\"}}".data
                );
                return;
            }

            bool msg_finished = false;
            msg.finished.connect(() => {
                msg_finished = true;
            });
            msg.pause();
            this.mcp_server.handle_json_rpc_async.begin(body, (obj, res) => {
                string? response = this.mcp_server.handle_json_rpc_async.end(res);
                if (msg_finished) {
                    return;
                }
                msg.get_response_headers().replace("Mcp-Session-Id", this.session_id);
                if (response == null) {
                    msg.set_status(202, null);
                } else {
                    msg.set_status(200, null);
                    msg.set_response("application/json", Soup.MemoryUse.COPY, response.data);
                }
                msg.unpause();
            });
        }

        private static string _read_body_utf8(Soup.MessageBody? body_obj) {
            if (body_obj == null || body_obj.length == 0) {
                return "";
            }
            Bytes flat = body_obj.flatten();
            unowned uint8[] raw = flat.get_data();
            if (raw.length == 0) {
                return "";
            }
            var buf = new uint8[raw.length + 1];
            Memory.copy(buf, raw, raw.length);
            buf[raw.length] = 0;
            string s = (string) buf;
            return s.validate() ? s : "";
        }

        private static bool _is_allowed_loopback_origin(string origin) {
            string lower = origin.down();
            string[] bases = {
                "http://localhost",
                "https://localhost",
                "http://127.0.0.1",
                "https://127.0.0.1",
                "http://[::1]",
                "https://[::1]"
            };
            foreach (string base_origin in bases) {
                if (lower == base_origin) {
                    return true;
                }
                if (lower.has_prefix(base_origin + ":")) {
                    string port_part = lower.substring(base_origin.length + 1);
                    if (port_part.length > 0 && _is_digits_only(port_part)) {
                        return true;
                    }
                }
            }
            return false;
        }

        private static bool _is_digits_only(string text) {
            for (int i = 0; i < text.length; i++) {
                if (!text[i].isdigit()) {
                    return false;
                }
            }
            return true;
        }

        public void start(int listen_port = 8765, int forbidden_port = -1) throws Error {
            if (forbidden_port > 0 && listen_port == forbidden_port) {
                this.last_error = _("MCP port must differ from webhook server port");
                this.is_running = false;
                this.status_changed();
                throw new IOError.INVALID_ARGUMENT(this.last_error);
            }

            if (this.is_running) {
                if (this.port == listen_port) {
                    return;
                }
                this.stop();
            }

            try {
                var address = new InetSocketAddress.from_string("127.0.0.1", (uint16) listen_port);
                this.soup_server.listen(address, 0);
                this.port = listen_port;
                this.is_running = true;
                this.last_error = null;
                info("Local MCP server listening on http://127.0.0.1:%d/mcp", this.port);
                this.status_changed();
            } catch (Error e) {
                this.is_running = false;
                this.last_error = e.message;
                this.status_changed();
                throw e;
            }
        }

        public void stop() {
            if (!this.is_running) {
                return;
            }
            this.soup_server.disconnect();
            this.is_running = false;
            this.last_error = null;
            info("Local MCP server stopped");
            this.status_changed();
        }

        public void clear_activity() {
            this.recent_activity.clear();
            this.activity_cleared();
        }

        public string get_endpoint_url() {
            return @"http://127.0.0.1:$(this.port)/mcp";
        }

        public string get_http_client_config_json() {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("mcpServers");
            b.begin_object();
            b.set_member_name("sonar");
            b.begin_object();
            b.set_member_name("url");
            b.add_string_value(this.get_endpoint_url());
            b.end_object();
            b.end_object();
            b.end_object();
            var gen = new Json.Generator();
            gen.set_root(b.get_root());
            gen.pretty = true;
            gen.indent = 2;
            return gen.to_data(null);
        }
    }
}
