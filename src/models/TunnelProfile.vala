/*
 * Tunnel provider configuration profile model.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Saved tunnel configuration profile supporting ngrok domains/regions and provider selection.
     */
    public class TunnelProfile : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string provider { get; set; default = "cloudflared"; }
        public string ngrok_domain { get; set; default = ""; }
        public string ngrok_region { get; set; default = ""; }

        public TunnelProfile() {
            this.id = Uuid.string_random();
            this.name = "Default Profile";
        }

        public TunnelProfile.with_details(string name,
                                          string provider,
                                          string ngrok_domain = "",
                                          string ngrok_region = "") {
            this();
            this.name = name;
            this.provider = provider;
            this.ngrok_domain = ngrok_domain;
            this.ngrok_region = ngrok_region;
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
            builder.set_member_name("ngrok_domain");
            builder.add_string_value(this.ngrok_domain);
            builder.set_member_name("ngrok_region");
            builder.add_string_value(this.ngrok_region);
            builder.end_object();
            return builder.get_root();
        }

        public static TunnelProfile? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object();
            var profile = new TunnelProfile();

            if (obj.has_member("id") && !obj.get_null_member("id")) {
                profile.id = obj.get_string_member("id");
            }
            if (obj.has_member("name") && !obj.get_null_member("name")) {
                profile.name = obj.get_string_member("name");
            }
            if (obj.has_member("provider") && !obj.get_null_member("provider")) {
                profile.provider = obj.get_string_member("provider");
            }
            if (obj.has_member("ngrok_domain") && !obj.get_null_member("ngrok_domain")) {
                profile.ngrok_domain = obj.get_string_member("ngrok_domain");
            }
            if (obj.has_member("ngrok_region") && !obj.get_null_member("ngrok_region")) {
                profile.ngrok_region = obj.get_string_member("ngrok_region");
            }

            return profile;
        }
    }
}
