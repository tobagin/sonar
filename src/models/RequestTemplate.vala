/*
 * Request template model for saving and reusing webhook payloads.
 */

using Json;
using GLib;

namespace Sonar {

    /**
     * Model representing a request template.
     */
    public class RequestTemplate : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string description { get; set; }
        public string method { get; set; }
        public string path { get; set; }
        public HashTable<string, string> headers { get; set; }
        public string body { get; set; }
        public string? content_type { get; set; }
        public DateTime created_at { get; set; }

        public RequestTemplate() {
            this.id = Uuid.string_random();
            this.name = "";
            this.description = "";
            this.method = "POST";
            this.path = "/webhook";
            this.body = "";
            this.headers = new HashTable<string, string>(str_hash, str_equal);
            this.created_at = new DateTime.now_local();
        }

        public RequestTemplate.from_request(WebhookRequest request, string name, string description) {
            this();
            this.name = name;
            this.description = description;
            this.method = request.method;
            this.path = request.path;
            this.body = request.body;
            this.content_type = request.content_type;

            request.headers.foreach((key, value) => {
                this.headers.set(key, value);
            });
        }

        public Json.Node to_json() {
            var builder = new Json.Builder();
            builder.begin_object();

            builder.set_member_name("id");
            builder.add_string_value(this.id);

            builder.set_member_name("name");
            builder.add_string_value(this.name);

            builder.set_member_name("description");
            builder.add_string_value(this.description);

            builder.set_member_name("method");
            builder.add_string_value(this.method);

            builder.set_member_name("path");
            builder.add_string_value(this.path);

            builder.set_member_name("body");
            builder.add_string_value(this.body);

            if (this.content_type != null) {
                builder.set_member_name("content_type");
                builder.add_string_value(this.content_type);
            }

            builder.set_member_name("created_at");
            builder.add_string_value(this.created_at.to_unix().to_string());

            builder.set_member_name("headers");
            builder.begin_object();
            this.headers.foreach((key, value) => {
                builder.set_member_name(key);
                builder.add_string_value(value);
            });
            builder.end_object();

            builder.end_object();
            return builder.get_root();
        }

        public static RequestTemplate? from_json(Json.Node node) {
            if (node.get_node_type() != Json.NodeType.OBJECT) {
                return null;
            }

            var obj = node.get_object();
            var template = new RequestTemplate();

            if (obj.has_member("id") && !obj.get_null_member("id")) {
                template.id = obj.get_string_member("id");
            }
            if (obj.has_member("name") && !obj.get_null_member("name")) {
                template.name = obj.get_string_member("name");
            }
            if (obj.has_member("description") && !obj.get_null_member("description")) {
                template.description = obj.get_string_member("description");
            }
            if (obj.has_member("method") && !obj.get_null_member("method")) {
                template.method = obj.get_string_member("method");
            }
            if (obj.has_member("path") && !obj.get_null_member("path")) {
                template.path = obj.get_string_member("path");
            }
            if (obj.has_member("body") && !obj.get_null_member("body")) {
                template.body = obj.get_string_member("body");
            }
            if (obj.has_member("content_type") && !obj.get_null_member("content_type")) {
                template.content_type = obj.get_string_member("content_type");
            }
            if (obj.has_member("created_at") && !obj.get_null_member("created_at")) {
                var timestamp = int64.parse(obj.get_string_member("created_at"));
                template.created_at = new DateTime.from_unix_local(timestamp);
            }

            if (obj.has_member("headers") && obj.get_member("headers").get_node_type() == Json.NodeType.OBJECT) {
                var headers_obj = obj.get_object_member("headers");
                headers_obj.foreach_member((o, key, member_node) => {
                    if (member_node.get_value_type() == typeof(string)) {
                        template.headers.set(key, member_node.get_string());
                    }
                });
            }

            return template;
        }
    }
}
