/*
 * Webhook signature verification profile model (metadata only; secrets live in Keyring).
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Configuration profile for automatic webhook signature verification.
     */
    public class SignatureProfile : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string provider { get; set; default = "github"; } // github, stripe, hmac-sha256, hmac-sha1, hmac-sha512
        public string header_name { get; set; default = "X-Hub-Signature-256"; }
        public string prefix { get; set; default = "sha256="; }
        public string path_pattern { get; set; default = "*"; }
        public bool enabled { get; set; default = true; }

        public SignatureProfile() {
            this.id = Uuid.string_random();
            this.name = "Webhook Profile";
        }

        public SignatureProfile.with_details(string name, string provider,
                                             string header_name, string prefix,
                                             string path_pattern = "*",
                                             bool enabled = true) {
            this();
            this.name = name;
            this.provider = provider;
            this.header_name = header_name;
            this.prefix = prefix;
            this.path_pattern = path_pattern.length > 0 ? path_pattern : "*";
            this.enabled = enabled;
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();
            builder.set_member_name("id");
            builder.add_string_value(this.id);
            builder.set_member_name("name");
            builder.add_string_value(this.name);
            builder.set_member_name("provider");
            builder.add_string_value(this.provider);
            builder.set_member_name("header_name");
            builder.add_string_value(this.header_name);
            builder.set_member_name("prefix");
            builder.add_string_value(this.prefix);
            builder.set_member_name("path_pattern");
            builder.add_string_value(this.path_pattern);
            builder.set_member_name("enabled");
            builder.add_boolean_value(this.enabled);
            builder.end_object();
            return builder.get_root();
        }

        public static SignatureProfile? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object();
            var profile = new SignatureProfile();

            if (obj.has_member("id") && !obj.get_null_member("id")) {
                profile.id = obj.get_string_member("id");
            }
            if (obj.has_member("name") && !obj.get_null_member("name")) {
                profile.name = obj.get_string_member("name");
            }
            if (obj.has_member("provider") && !obj.get_null_member("provider")) {
                profile.provider = obj.get_string_member("provider");
            }
            if (obj.has_member("header_name") && !obj.get_null_member("header_name")) {
                profile.header_name = obj.get_string_member("header_name");
            }
            if (obj.has_member("prefix") && !obj.get_null_member("prefix")) {
                profile.prefix = obj.get_string_member("prefix");
            }
            if (obj.has_member("path_pattern") && !obj.get_null_member("path_pattern")) {
                profile.path_pattern = obj.get_string_member("path_pattern");
            }
            if (obj.has_member("enabled") && !obj.get_null_member("enabled")) {
                profile.enabled = obj.get_boolean_member("enabled");
            }

            return profile;
        }
    }
}
