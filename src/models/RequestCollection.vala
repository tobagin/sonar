/*
 * Named request collection model for organizing captured webhooks.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Named collection grouping webhook requests with an accent color tag.
     */
    public class RequestCollection : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string color { get; set; default = "blue"; }
        public string description { get; set; default = ""; }

        public RequestCollection() {
            this.id = Uuid.string_random();
            this.name = "Collection";
        }

        public RequestCollection.with_details(string name, string color = "blue", string description = "") {
            this();
            this.name = name;
            this.color = color.length > 0 ? color : "blue";
            this.description = description;
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();
            builder.set_member_name("id");
            builder.add_string_value(this.id);
            builder.set_member_name("name");
            builder.add_string_value(this.name);
            builder.set_member_name("color");
            builder.add_string_value(this.color);
            builder.set_member_name("description");
            builder.add_string_value(this.description);
            builder.end_object();
            return builder.get_root();
        }

        public static RequestCollection? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = node.get_object();
            var col = new RequestCollection();

            if (obj.has_member("id") && !obj.get_null_member("id")) col.id = obj.get_string_member("id");
            if (obj.has_member("name") && !obj.get_null_member("name")) col.name = obj.get_string_member("name");
            if (obj.has_member("color") && !obj.get_null_member("color")) col.color = obj.get_string_member("color");
            if (obj.has_member("description") && !obj.get_null_member("description")) col.description = obj.get_string_member("description");

            return col;
        }
    }
}
