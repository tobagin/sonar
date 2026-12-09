/*
 * Sensitive data redactor masking auth headers, webhook secrets, API keys, JWTs, and emails.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Produces redacted copies of requests, headers, JSON bodies, and plain text for safe viewing/export.
     */
    public class PrivacyRedactor : GLib.Object {
        private const string[] SENSITIVE_HEADERS = {
            "authorization", "proxy-authorization", "cookie", "set-cookie",
            "x-api-key", "api-key", "x-auth-token", "x-access-token",
            "x-hub-signature", "x-hub-signature-256", "stripe-signature",
            "x-shopify-hmac-sha256", "x-slack-signature", "linear-signature",
            "x-twilio-signature"
        };

        private const string[] SENSITIVE_JSON_KEYS = {
            "password", "passwd", "secret", "token", "api_key", "apikey",
            "access_key", "private_key", "credit_card", "card_number", "ssn", "cvv"
        };

        public static bool is_sensitive_header(string name) {
            string lower = name.down().strip();
            foreach (var h in SENSITIVE_HEADERS) {
                if (lower == h) return true;
            }
            return lower.contains("secret") || lower.contains("token");
        }

        public static string redact_header_value(string name, string value) {
            if (is_sensitive_header(name)) {
                return "[REDACTED]";
            }
            return redact_text(value);
        }

        public static HashTable<string, string> redact_headers(HashTable<string, string> headers) {
            var copy = new HashTable<string, string>(str_hash, str_equal);
            headers.foreach((k, v) => {
                copy.set(k, redact_header_value(k, v));
            });
            return copy;
        }

        public static string redact_text(string text) {
            if (text.length == 0) return "";
            string out_text = text;
            try {
                var re_bearer = new Regex("Bearer\\s+[A-Za-z0-9._~+/=-]+", RegexCompileFlags.CASELESS);
                out_text = re_bearer.replace(out_text, -1, 0, "Bearer [REDACTED]");

                var re_jwt = new Regex("eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]+");
                out_text = re_jwt.replace(out_text, -1, 0, "[REDACTED_JWT]");

                var re_keys = new Regex("\\b(sk_live_|sk_test_|rk_live_|ghp_|gho_|glpat_|xoxb-|xoxp-)[A-Za-z0-9_-]+");
                out_text = re_keys.replace(out_text, -1, 0, "[REDACTED_KEY]");

                var re_email = new Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}");
                out_text = re_email.replace(out_text, -1, 0, "[REDACTED_EMAIL]");
            } catch (RegexError e) {
                warning("PrivacyRedactor regex error: %s", e.message);
            }
            return out_text;
        }

        public static string redact_body(string body) {
            if (body.strip().length == 0) return body;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var root = parser.get_root();
                if (root != null) {
                    var redacted = _redact_json_node(root, false);
                    var gen = new Json.Generator();
                    gen.set_root(redacted);
                    gen.pretty = true;
                    gen.indent = 2;
                    return gen.to_data(null);
                }
            } catch (Error e) {
                // Non-JSON payload: fall back to regex redaction
            }
            return redact_text(body);
        }

        public static WebhookRequest redact_request(WebhookRequest source) {
            var clean_headers = redact_headers(source.headers);
            var clean_query = new HashTable<string, string>(str_hash, str_equal);
            source.query_params.foreach((k, v) => {
                clean_query.set(k, is_sensitive_header(k) ? "[REDACTED]" : redact_text(v));
            });

            string clean_body = redact_body(source.body);
            var clone = new WebhookRequest.full(
                source.method, source.path, clean_headers, clean_body,
                clean_query, source.content_type, clean_body.length
            );
            clone.id = source.id;
            clone.timestamp = source.timestamp;
            clone.is_starred = source.is_starred;
            clone.signature_status = source.signature_status;
            clone.signature_profile_name = source.signature_profile_name;
            clone.provider = source.provider;
            clone.event_type = source.event_type;
            clone.protocol = source.protocol;
            clone.collection_id = source.collection_id;
            clone.tags = source.tags;
            clone.forward_results = source.forward_results;
            clone.ws_frames = source.ws_frames;
            clone.sse_events = source.sse_events;
            return clone;
        }

        public static Gee.ArrayList<WebhookRequest> redact_requests(Gee.List<WebhookRequest> requests) {
            var list = new Gee.ArrayList<WebhookRequest>();
            foreach (var req in requests) {
                list.add(redact_request(req));
            }
            return list;
        }

        private static bool _is_sensitive_json_key(string key) {
            string lower = key.down();
            foreach (var k in SENSITIVE_JSON_KEYS) {
                if (lower.contains(k)) return true;
            }
            return false;
        }

        private static Json.Node _redact_json_node(Json.Node node, bool force_mask) {
            switch (node.get_node_type()) {
                case Json.NodeType.OBJECT:
                    var obj = new Json.Object();
                    var src = node.get_object();
                    foreach (unowned string key in src.get_members()) {
                        bool child_mask = force_mask || _is_sensitive_json_key(key);
                        obj.set_member(key, _redact_json_node(src.get_member(key), child_mask));
                    }
                    var on = new Json.Node(Json.NodeType.OBJECT);
                    on.set_object(obj);
                    return on;
                case Json.NodeType.ARRAY:
                    var arr = new Json.Array();
                    node.get_array().foreach_element((ar, idx, elem) => {
                        arr.add_element(_redact_json_node(elem, force_mask));
                    });
                    var an = new Json.Node(Json.NodeType.ARRAY);
                    an.set_array(arr);
                    return an;
                case Json.NodeType.VALUE:
                    var vn = new Json.Node(Json.NodeType.VALUE);
                    if (force_mask) {
                        vn.set_string("[REDACTED]");
                    } else if (node.get_value_type() == typeof(string)) {
                        vn.set_string(redact_text(node.get_string()));
                    } else {
                        return node.copy();
                    }
                    return vn;
                default:
                    return node.copy();
            }
        }
    }
}
