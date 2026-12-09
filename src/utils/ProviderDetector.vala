/*
 * Webhook provider and event type detection from headers and payload shapes.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Detects well-known webhook providers and event types on incoming requests.
     */
    public class ProviderDetector : GLib.Object {

        public static void annotate_request(WebhookRequest request) {
            string? provider = null;
            string? event_type = null;
            detect(request, out provider, out event_type);
            request.provider = provider;
            request.event_type = event_type;
        }

        public static void detect(WebhookRequest request, out string? provider, out string? event_type) {
            provider = null;
            event_type = null;

            string? gh_event = lookup_header(request.headers, "x-github-event");
            string? gh_sig = lookup_header(request.headers, "x-hub-signature-256");
            string? ua = lookup_header(request.headers, "user-agent");

            if (gh_event != null) {
                provider = "GitHub";
                event_type = gh_event.strip();
                return;
            }
            if (gh_sig != null && ua != null && ua.down().contains("github-hookshot")) {
                provider = "GitHub";
                return;
            }

            if (lookup_header(request.headers, "stripe-signature") != null) {
                provider = "Stripe";
                event_type = extract_json_string(request.body, "type");
                return;
            }

            string? shopify_topic = lookup_header(request.headers, "x-shopify-topic");
            if (shopify_topic != null) {
                provider = "Shopify";
                event_type = shopify_topic.strip();
                return;
            }

            if (lookup_header(request.headers, "x-slack-signature") != null) {
                provider = "Slack";
                event_type = extract_json_nested_string(request.body, "event", "type")
                    ?? extract_json_string(request.body, "type");
                return;
            }

            string? linear_sig = lookup_header(request.headers, "linear-signature");
            string? linear_event = lookup_header(request.headers, "linear-event");
            if (linear_sig != null || linear_event != null) {
                provider = "Linear";
                if (linear_event != null && linear_event.strip().length > 0) {
                    event_type = linear_event.strip();
                } else {
                    string? ltype = extract_json_string(request.body, "type");
                    string? laction = extract_json_string(request.body, "action");
                    if (ltype != null && laction != null) {
                        event_type = @"$ltype.$laction";
                    } else {
                        event_type = ltype;
                    }
                }
                return;
            }

            if (lookup_header(request.headers, "x-signature-ed25519") != null ||
                (ua != null && ua.down().contains("discord-interactions"))) {
                provider = "Discord";
                event_type = extract_discord_event(request.body);
                return;
            }

            if (lookup_header(request.headers, "x-twilio-signature") != null) {
                provider = "Twilio";
                event_type = extract_form_param(request.body, "MessageStatus")
                    ?? extract_form_param(request.body, "CallStatus")
                    ?? extract_form_param(request.body, "EventType");
                return;
            }
        }

        private static string? lookup_header(HashTable<string, string> headers, string target) {
            string lower = target.down();
            string? found = null;
            headers.foreach((k, v) => {
                if (found == null && k.down() == lower) {
                    found = v;
                }
            });
            return found;
        }

        private static string? extract_json_string(string body, string key) {
            if (body.length == 0) return null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return null;
                var obj = root.get_object();
                if (obj.has_member(key) && !obj.get_null_member(key)) {
                    var member = obj.get_member(key);
                    if (member.get_value_type() == typeof(string)) {
                        return member.get_string();
                    }
                }
            } catch (Error e) {
                return null;
            }
            return null;
        }

        private static string? extract_json_nested_string(string body, string parent_key, string child_key) {
            if (body.length == 0) return null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return null;
                var obj = root.get_object();
                if (obj.has_member(parent_key) && obj.get_member(parent_key).get_node_type() == Json.NodeType.OBJECT) {
                    var sub = obj.get_object_member(parent_key);
                    if (sub.has_member(child_key) && !sub.get_null_member(child_key)) {
                        return sub.get_string_member(child_key);
                    }
                }
            } catch (Error e) {
                return null;
            }
            return null;
        }

        private static string? extract_discord_event(string body) {
            if (body.length == 0) return null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return null;
                var obj = root.get_object();
                if (obj.has_member("type") && !obj.get_null_member("type")) {
                    var m = obj.get_member("type");
                    if (m.get_value_type() == typeof(string)) {
                        return m.get_string();
                    }
                    if (m.get_value_type() == typeof(int64)) {
                        return @"type_$(m.get_int())";
                    }
                }
            } catch (Error e) {
                return null;
            }
            return null;
        }

        private static string? extract_form_param(string body, string key) {
            if (body.length == 0) return null;
            foreach (var pair in body.split("&")) {
                int eq = pair.index_of_char('=');
                if (eq > 0) {
                    string k = Uri.unescape_string(pair.substring(0, eq).replace("+", " ")) ?? "";
                    if (k == key) {
                        return Uri.unescape_string(pair.substring(eq + 1).replace("+", " "));
                    }
                }
            }
            return null;
        }
    }
}
