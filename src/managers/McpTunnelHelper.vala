/*
 * Tunnel inspection, provider switching, safe configuration, and start/stop helpers for MCP.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Handles MCP tunnel status, provider inspection/configuration, and lifecycle tools.
     */
    public class McpTunnelHelper : GLib.Object {

        internal static string availability_to_string(TunnelAvailability avail) {
            switch (avail) {
                case TunnelAvailability.READY: return "ready";
                case TunnelAvailability.NOT_READY: return "not_ready";
                case TunnelAvailability.UNAVAILABLE:
                default:
                    return "unavailable";
            }
        }

        internal static Json.Node get_tunnel_status(TunnelManager? tm) {
            var b = new Json.Builder();
            b.begin_object();
            if (tm == null) {
                b.set_member_name("active"); b.add_boolean_value(false);
                b.set_member_name("mode"); b.add_string_value("offline");
            } else {
                var prov = tm.get_active_provider();
                var st = tm.get_status();
                b.set_member_name("provider_id"); b.add_string_value(prov.get_provider_id());
                b.set_member_name("provider_name"); b.add_string_value(prov.get_display_name());
                b.set_member_name("active"); b.add_boolean_value(st.active);
                b.set_member_name("public_url");
                if (st.public_url != null) b.add_string_value(st.public_url);
                else b.add_null_value();
                if (st.error != null) {
                    b.set_member_name("error");
                    b.add_string_value(st.error);
                }
            }
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        internal static Json.Node list_tunnel_providers(TunnelManager? tm) {
            if (tm == null) {
                return McpToolsHelper.tool_text_result("Tunnel manager unavailable in offline mode", true);
            }
            string active_id = tm.get_active_provider_id();
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("active_provider_id"); b.add_string_value(active_id);
            b.set_member_name("tunnel_active"); b.add_boolean_value(tm.is_active());
            b.set_member_name("providers");
            b.begin_array();
            foreach (var p in tm.get_all_providers()) {
                string pid = p.get_provider_id();
                string? ver = p.get_version();
                b.begin_object();
                b.set_member_name("provider_id"); b.add_string_value(pid);
                b.set_member_name("display_name"); b.add_string_value(p.get_display_name());
                b.set_member_name("is_selected"); b.add_boolean_value(pid == active_id);
                b.set_member_name("is_active"); b.add_boolean_value(p.is_active());
                b.set_member_name("availability"); b.add_string_value(availability_to_string(p.get_availability()));
                b.set_member_name("diagnostic"); b.add_string_value(p.get_diagnostic_message());
                b.set_member_name("version");
                if (ver != null) b.add_string_value(ver); else b.add_null_value();
                b.set_member_name("config");
                b.begin_object();
                if (pid == "ngrok") {
                    b.set_member_name("domain"); b.add_string_value(tm.get_ngrok_domain());
                    b.set_member_name("region"); b.add_string_value(tm.get_ngrok_region());
                    b.set_member_name("token_configured"); b.add_boolean_value(p.get_availability() == TunnelAvailability.READY);
                } else if (pid == "tailscale") {
                    var ts = p as TailscaleProvider;
                    var node = ts != null ? ts.get_cached_node_status() : new TailscaleNodeStatus();
                    b.set_member_name("hostname"); b.add_string_value(tm.get_tailscale_hostname());
                    b.set_member_name("logged_in"); b.add_boolean_value(node.is_logged_in);
                    b.set_member_name("dns_name"); b.add_string_value(node.dns_name);
                    b.set_member_name("account_name"); b.add_string_value(node.account_name);
                    b.set_member_name("has_funnel_capability"); b.add_boolean_value(node.has_funnel_capability);
                }
                b.end_object();
                b.end_object();
            }
            b.end_array();
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        internal static Json.Node switch_tunnel_provider(TunnelManager? tm, Json.Object args) {
            if (tm == null) {
                return McpToolsHelper.tool_text_result("Tunnel manager unavailable in offline mode", true);
            }
            string? raw_pid = McpToolsHelper.get_opt_string(args, "provider");
            if (raw_pid == null || raw_pid.strip().length == 0) {
                return McpToolsHelper.tool_text_result("Missing required argument 'provider'", true);
            }
            string pid = raw_pid.strip();
            var prov = tm.get_provider(pid);
            if (prov == null) {
                return McpToolsHelper.tool_text_result(@"Unknown tunnel provider '$pid'", true);
            }
            if (tm.is_active()) {
                return McpToolsHelper.tool_text_result("Stop the active tunnel before switching providers", true);
            }
            tm.set_active_provider(pid);

            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("provider_id"); b.add_string_value(prov.get_provider_id());
            b.set_member_name("provider_name"); b.add_string_value(prov.get_display_name());
            b.set_member_name("availability"); b.add_string_value(availability_to_string(prov.get_availability()));
            b.set_member_name("diagnostic"); b.add_string_value(prov.get_diagnostic_message());
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        internal static async Json.Node configure_tunnel_provider_async(TunnelManager? tm, Json.Object args) {
            if (tm == null) {
                return McpToolsHelper.tool_text_result("Tunnel manager unavailable in offline mode", true);
            }
            string? raw_pid = McpToolsHelper.get_opt_string(args, "provider");
            if (raw_pid == null || raw_pid.strip().length == 0) {
                return McpToolsHelper.tool_text_result("Missing required argument 'provider'", true);
            }
            string pid = raw_pid.strip();
            var prov = tm.get_provider(pid);
            if (prov == null) {
                return McpToolsHelper.tool_text_result(@"Unknown tunnel provider '$pid'", true);
            }
            if (prov.is_active()) {
                return McpToolsHelper.tool_text_result("Stop the active tunnel before reconfiguring this provider", true);
            }

            if (pid == "ngrok") {
                return _configure_ngrok(tm, prov, args);
            }
            if (pid == "tailscale") {
                return yield _configure_tailscale_async(tm, prov as TailscaleProvider, args);
            }
            return McpToolsHelper.tool_text_result(@"Provider '$pid' has no configurable options", true);
        }

        private static Json.Node _configure_ngrok(TunnelManager tm, TunnelProvider prov, Json.Object args) {
            string? token = McpToolsHelper.get_opt_string(args, "auth_token");
            if (token != null && token.strip().length > 0) {
                if (!tm.set_auth_token(token.strip())) {
                    string err = prov.get_status().error ?? "Failed to set ngrok auth token";
                    return McpToolsHelper.tool_text_result(err, true);
                }
            }
            string domain = tm.get_ngrok_domain();
            string region = tm.get_ngrok_region();
            bool has_dom = args.has_member("domain") && !args.get_null_member("domain");
            bool has_reg = args.has_member("region") && !args.get_null_member("region");
            if (has_dom || has_reg) {
                if (has_dom) domain = McpToolsHelper.get_opt_string(args, "domain") ?? domain;
                if (has_reg) region = McpToolsHelper.get_opt_string(args, "region") ?? region;
                tm.set_ngrok_options(domain, region);
            }

            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("provider"); b.add_string_value("ngrok");
            b.set_member_name("availability"); b.add_string_value(availability_to_string(prov.get_availability()));
            b.set_member_name("diagnostic"); b.add_string_value(prov.get_diagnostic_message());
            b.set_member_name("domain"); b.add_string_value(tm.get_ngrok_domain());
            b.set_member_name("region"); b.add_string_value(tm.get_ngrok_region());
            b.set_member_name("token_configured"); b.add_boolean_value(prov.get_availability() == TunnelAvailability.READY);
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        private static async Json.Node _configure_tailscale_async(TunnelManager tm, TailscaleProvider? ts_prov, Json.Object args) {
            if (ts_prov == null) {
                return McpToolsHelper.tool_text_result("Tailscale provider unavailable", true);
            }
            string? hostname = McpToolsHelper.get_opt_string(args, "hostname");
            if (hostname != null) {
                tm.set_tailscale_hostname(hostname);
            }
            bool do_logout = McpToolsHelper.get_opt_bool(args, "logout", false);
            string? auth_key = McpToolsHelper.get_opt_string(args, "auth_key");
            if (do_logout) {
                yield ts_prov.logout_async(null);
            } else if (auth_key != null && auth_key.strip().length > 0) {
                string? err_msg = null;
                bool ok = yield ts_prov.login_async(auth_key.strip(), null, out err_msg);
                if (!ok) {
                    return McpToolsHelper.tool_text_result(err_msg ?? "Tailscale authentication failed", true);
                }
            }

            var node = ts_prov.get_cached_node_status();
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("provider"); b.add_string_value("tailscale");
            b.set_member_name("availability"); b.add_string_value(availability_to_string(ts_prov.get_availability()));
            b.set_member_name("diagnostic"); b.add_string_value(ts_prov.get_diagnostic_message());
            b.set_member_name("hostname"); b.add_string_value(tm.get_tailscale_hostname());
            b.set_member_name("logged_in"); b.add_boolean_value(node.is_logged_in);
            b.set_member_name("dns_name"); b.add_string_value(node.dns_name);
            b.set_member_name("account_name"); b.add_string_value(node.account_name);
            b.set_member_name("has_funnel_capability"); b.add_boolean_value(node.has_funnel_capability);
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        internal static async Json.Node start_tunnel_async(TunnelManager? tm, WebhookServer? srv, Json.Object args) {
            if (tm == null) {
                return McpToolsHelper.tool_text_result("Tunnel manager unavailable in offline mode", true);
            }
            string? req_pid = McpToolsHelper.get_opt_string(args, "provider");
            if (req_pid != null && req_pid.strip().length > 0) {
                string pid = req_pid.strip();
                if (tm.get_provider(pid) == null) {
                    return McpToolsHelper.tool_text_result(@"Unknown tunnel provider '$pid'", true);
                }
                if (pid != tm.get_active_provider_id()) {
                    if (tm.is_active()) {
                        return McpToolsHelper.tool_text_result("Stop the active tunnel before switching providers", true);
                    }
                    tm.set_active_provider(pid);
                }
            }

            int port = srv != null ? srv.get_port() : 8000;
            if (srv != null && !srv.get_is_running()) {
                try {
                    srv.start(port, "127.0.0.1");
                } catch (Error e) {
                    return McpToolsHelper.tool_text_result(@"Failed to start local server: $(e.message)", true);
                }
            }

            if (tm.is_active()) {
                return _tunnel_start_result(tm.get_active_provider(), tm.get_status(), true, port);
            }

            TunnelStatus st = yield tm.start_async(port, "http", null);
            if (!st.active && st.error != null) {
                return McpToolsHelper.tool_text_result(st.error, true);
            }
            return _tunnel_start_result(tm.get_active_provider(), st, false, port);
        }

        private static Json.Node _tunnel_start_result(TunnelProvider prov, TunnelStatus st, bool already_active, int port) {
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("active"); b.add_boolean_value(st.active);
            b.set_member_name("already_active"); b.add_boolean_value(already_active);
            b.set_member_name("provider_id"); b.add_string_value(prov.get_provider_id());
            b.set_member_name("provider_name"); b.add_string_value(prov.get_display_name());
            b.set_member_name("public_url");
            if (st.public_url != null) b.add_string_value(st.public_url); else b.add_null_value();
            b.set_member_name("local_port"); b.add_int_value(port);
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }

        internal static Json.Node stop_tunnel(TunnelManager? tm) {
            if (tm == null) {
                return McpToolsHelper.tool_text_result("Tunnel manager unavailable in offline mode", true);
            }
            bool was_active = tm.is_active();
            tm.stop();
            var b = new Json.Builder();
            b.begin_object();
            b.set_member_name("active"); b.add_boolean_value(false);
            b.set_member_name("was_active"); b.add_boolean_value(was_active);
            b.set_member_name("provider_id"); b.add_string_value(tm.get_active_provider_id());
            b.end_object();
            return McpToolsHelper.tool_text_result(McpToolsHelper.stringify_node(b.get_root(), true), false);
        }
    }
}
