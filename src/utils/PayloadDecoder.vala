/*
 * Payload decoder for URL-encoded forms, JWT tokens, and Base64 fields.
 */

using GLib;
using Json;
using Gee;

namespace Sonar {

    /**
     * Represents one decoded inspection block.
     */
    public class DecodedSection : GLib.Object {
        public string title { get; set; }
        public string kind { get; set; }
        public string content { get; set; }

        public DecodedSection(string title, string kind, string content) {
            this.title = title;
            this.kind = kind;
            this.content = content;
        }
    }

    /**
     * Decodes URL-encoded forms, JWT headers/claims, and Base64 blobs from a WebhookRequest.
     */
    public class PayloadDecoder : GLib.Object {

        public static ArrayList<DecodedSection> decode_request(WebhookRequest request) {
            var sections = new ArrayList<DecodedSection>();

            // 1. Form URL-encoded body
            string? ct = request.content_type;
            if ((ct != null && ct.down().contains("application/x-www-form-urlencoded")) ||
                (ct == null && request.body.contains("=") && !request.body.strip().has_prefix("{"))) {
                string? form_decoded = decode_form_urlencoded(request.body);
                if (form_decoded != null) {
                    sections.add(new DecodedSection("Form Parameters", "form", form_decoded));
                }
            }

            // 2. JWT scan across headers and body
            var seen_jwts = new HashSet<string>();
            request.headers.foreach((key, val) => {
                scan_jwts(val, @"Header: $key", sections, seen_jwts);
            });
            scan_jwts(request.body, "Body JWT", sections, seen_jwts);

            // 3. Base64 body or JSON string fields
            if (request.body.strip().length >= 16 && !request.body.strip().has_prefix("{") &&
                !request.body.strip().has_prefix("[") && !request.body.strip().has_prefix("<")) {
                string? decoded_body = try_decode_base64_utf8(request.body.strip());
                if (decoded_body != null) {
                    sections.add(new DecodedSection("Base64 Decoded Body", "base64", pretty_if_json(decoded_body)));
                }
            } else if (request.body.strip().has_prefix("{")) {
                decode_base64_in_json(request.body, sections);
            }

            return sections;
        }

        public static string? decode_form_urlencoded(string body) {
            if (body.strip().length == 0 || !body.contains("=")) {
                return null;
            }
            var sb = new StringBuilder();
            int count = 0;
            foreach (var part in body.split("&")) {
                if (part.length == 0) continue;
                int eq = part.index_of_char('=');
                if (eq >= 0) {
                    string k = Uri.unescape_string(part.substring(0, eq).replace("+", " ")) ?? part.substring(0, eq);
                    string v = Uri.unescape_string(part.substring(eq + 1).replace("+", " ")) ?? part.substring(eq + 1);
                    sb.append(@"$(k) = $(v)\n");
                    count++;
                }
            }
            return count > 0 ? sb.str.strip() : null;
        }

        private static void scan_jwts(string input, string source_label,
                                      ArrayList<DecodedSection> sections, HashSet<string> seen) {
            if (input.length < 20) return;
            try {
                var regex = new Regex("eyJ[A-Za-z0-9_-]{4,}\\.eyJ[A-Za-z0-9_-]{4,}\\.[A-Za-z0-9_-]*");
                MatchInfo match;
                if (regex.match(input, 0, out match)) {
                    while (match.matches()) {
                        string token = match.fetch(0);
                        if (seen.add(token)) {
                            string? decoded = decode_jwt(token);
                            if (decoded != null) {
                                sections.add(new DecodedSection(@"JWT ($source_label)", "jwt", decoded));
                            }
                        }
                        match.next();
                    }
                }
            } catch (Error e) {
                // Ignore regex failure
            }
        }

        public static string? decode_jwt(string token) {
            string[] parts = token.split(".");
            if (parts.length < 2) return null;

            string? header_json = decode_base64url_utf8(parts[0]);
            string? payload_json = decode_base64url_utf8(parts[1]);
            if (header_json == null && payload_json == null) return null;

            var sb = new StringBuilder();
            if (header_json != null) {
                sb.append("Header:\n");
                sb.append(pretty_if_json(header_json));
                sb.append("\n\n");
            }
            if (payload_json != null) {
                sb.append("Claims:\n");
                sb.append(pretty_if_json(payload_json));
            }
            return sb.str.strip();
        }

        public static string? decode_base64url_utf8(string segment) {
            string std = segment.replace("-", "+").replace("_", "/");
            int mod = std.length % 4;
            if (mod == 2) std += "==";
            else if (mod == 3) std += "=";
            else if (mod == 1) return null;
            return try_decode_base64_utf8(std);
        }

        public static string? try_decode_base64_utf8(string input) {
            if (input.length < 4 || input.length % 4 != 0) return null;
            for (int i = 0; i < input.length; i++) {
                char c = input[i];
                if (!(c.isalnum() || c == '+' || c == '/' || c == '=')) {
                    return null;
                }
            }
            uint8[] bytes = Base64.decode(input);
            if (bytes.length == 0) return null;

            var sb = new StringBuilder();
            for (int i = 0; i < bytes.length; i++) {
                if (bytes[i] == 0) return null;
                sb.append_c((char) bytes[i]);
            }
            string text = sb.str;
            if (!text.validate()) return null;

            int idx = 0;
            unichar uc;
            while (text.get_next_char(ref idx, out uc)) {
                if (uc.iscntrl() && uc != '\n' && uc != '\r' && uc != '\t') {
                    return null;
                }
            }
            return text;
        }

        private static void decode_base64_in_json(string json_body, ArrayList<DecodedSection> sections) {
            try {
                var parser = new Json.Parser();
                parser.load_from_data(json_body);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return;
                root.get_object().foreach_member((obj, key, node) => {
                    if (node.get_value_type() == typeof(string)) {
                        string val = node.get_string().strip();
                        bool looks_like_jwt = val.has_prefix("eyJ") && val.contains(".");
                        if (val.length >= 16 && !looks_like_jwt) {
                            string? decoded = try_decode_base64_utf8(val);
                            if (decoded != null) {
                                sections.add(new DecodedSection(@"Base64 Field: $key", "base64", pretty_if_json(decoded)));
                            }
                        }
                    }
                });
            } catch (Error e) {
                // Ignore invalid JSON
            }
        }

        private static string pretty_if_json(string text) {
            try {
                var parser = new Json.Parser();
                parser.load_from_data(text);
                var root = parser.get_root();
                if (root == null) return text;
                var gen = new Json.Generator();
                gen.set_root(root);
                gen.pretty = true;
                gen.indent = 2;
                return gen.to_data(null);
            } catch (Error e) {
                return text;
            }
        }
    }
}
