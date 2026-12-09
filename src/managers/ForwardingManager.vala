/*
 * Manager for ordered path-based webhook forwarding rules and result capture.
 */

using GLib;
using Json;
using Soup;

namespace Sonar {

    /**
     * Resolved forwarding target for an incoming webhook.
     */
    public class ForwardTarget : GLib.Object {
        public string url { get; set; }
        public string rule_name { get; set; }
        public bool preserve_method { get; set; }
        public bool forward_headers { get; set; }

        public ForwardTarget(string url, string rule_name, bool preserve_method, bool forward_headers) {
            this.url = url;
            this.rule_name = rule_name;
            this.preserve_method = preserve_method;
            this.forward_headers = forward_headers;
        }
    }

    /**
     * Evaluates ordered forwarding rules, dispatches HTTP requests, and records ForwardResult objects.
     */
    public class ForwardingManager : GLib.Object {
        private Gee.ArrayList<ForwardRule> rules;
        private File data_dir;
        private File rules_file;

        public signal void rules_changed();
        public signal void forwarding_completed(WebhookRequest request);

        public ForwardingManager(owned string? data_dir_path = null) {
            this.rules = new Gee.ArrayList<ForwardRule>();

            if (data_dir_path == null) {
                var xdg = Environment.get_variable("XDG_DATA_HOME");
                data_dir_path = (xdg != null && xdg.length > 0)
                    ? GLib.Path.build_filename(xdg, "sonar")
                    : GLib.Path.build_filename(Environment.get_user_data_dir(), "sonar");
            }
            this.data_dir = File.new_for_path(data_dir_path);
            try {
                if (!this.data_dir.query_exists()) {
                    this.data_dir.make_directory_with_parents();
                }
            } catch (Error e) {
                if (e.code != IOError.EXISTS) {
                    warning("Failed to create forwarding data directory: %s", e.message);
                }
            }
            this.rules_file = this.data_dir.get_child("forward_rules.json");
            this._load_rules();
        }

        public Gee.List<ForwardRule> get_rules() {
            return this.rules.read_only_view;
        }

        public bool has_enabled_rules() {
            foreach (var r in this.rules) {
                if (r.enabled && r.target_url.strip().length > 0) {
                    return true;
                }
            }
            return false;
        }

        public void add_rule(ForwardRule rule) {
            this.rules.add(rule);
            this._save_rules();
            this.rules_changed();
        }

        public bool update_rule(ForwardRule updated) {
            for (int i = 0; i < this.rules.size; i++) {
                if (this.rules.get(i).id == updated.id) {
                    this.rules.set(i, updated);
                    this._save_rules();
                    this.rules_changed();
                    return true;
                }
            }
            return false;
        }

        public bool remove_rule(string rule_id) {
            for (int i = 0; i < this.rules.size; i++) {
                if (this.rules.get(i).id == rule_id) {
                    this.rules.remove_at(i);
                    this._save_rules();
                    this.rules_changed();
                    return true;
                }
            }
            return false;
        }

        public Gee.ArrayList<ForwardTarget> resolve_targets(
            WebhookRequest request,
            Gee.List<string> fallback_urls,
            bool default_preserve_method,
            bool default_forward_headers
        ) {
            var targets = new Gee.ArrayList<ForwardTarget>();
            var seen_urls = new Gee.HashSet<string>();

            foreach (var rule in this.rules) {
                if (!rule.enabled) continue;
                string url = rule.target_url.strip();
                if (url.length == 0) continue;
                string pattern = rule.path_pattern.strip();
                if (pattern.length == 0) pattern = "*";

                if (PatternSpec.match_simple(pattern, request.path)) {
                    if (!seen_urls.contains(url)) {
                        seen_urls.add(url);
                        targets.add(new ForwardTarget(
                            url, rule.name, rule.preserve_method, rule.forward_headers
                        ));
                    }
                }
            }

            foreach (var raw_url in fallback_urls) {
                string url = raw_url.strip();
                if (url.length > 0 && !seen_urls.contains(url)) {
                    seen_urls.add(url);
                    targets.add(new ForwardTarget(
                        url, "Default Forward URL", default_preserve_method, default_forward_headers
                    ));
                }
            }

            return targets;
        }

        public async void forward_request_async(
            WebhookRequest request,
            Gee.List<string> fallback_urls,
            bool default_preserve_method,
            bool default_forward_headers,
            RequestStorage? storage = null
        ) {
            var targets = this.resolve_targets(
                request, fallback_urls, default_preserve_method, default_forward_headers
            );
            if (targets.size == 0) {
                return;
            }

            var session = new Soup.Session();
            session.timeout = 10;

            foreach (var target in targets) {
                var result = new ForwardResult();
                result.rule_name = target.rule_name;
                result.target_url = target.url;

                string? val_err;
                if (!ValidationUtils.validate_forward_url(target.url, true, out val_err)) {
                    result.error = val_err ?? "Invalid forwarding target URL";
                    request.forward_results.add(result);
                    continue;
                }

                int64 start_us = get_monotonic_time();
                try {
                    string method = target.preserve_method ? request.method : "POST";
                    var message = new Soup.Message(method, target.url);

                    if (target.forward_headers) {
                        request.headers.foreach((k, v) => {
                            string lower = k.down();
                            if (lower != "host" && lower != "content-length") {
                                message.request_headers.append(k, v);
                            }
                        });
                    }
                    if (request.body.length > 0 && method != "GET" && method != "HEAD") {
                        message.set_request_body_from_bytes(
                            request.content_type ?? "application/octet-stream",
                            new Bytes(request.body.data)
                        );
                    }

                    Bytes resp_bytes = yield session.send_and_read_async(message, Priority.DEFAULT, null);
                    result.latency_ms = (get_monotonic_time() - start_us) / 1000;
                    result.status_code = message.status_code;
                    if (resp_bytes != null && resp_bytes.get_size() > 0) {
                        string body_str = (string) resp_bytes.get_data();
                        if (body_str.validate()) {
                            result.response_preview = body_str.length > 512
                                ? body_str.substring(0, 512) + "..."
                                : body_str;
                        } else {
                            result.response_preview = @"<binary $(resp_bytes.get_size()) bytes>";
                        }
                    }
                    info("Forwarded %s -> %s (HTTP %u, %lld ms)",
                         request.path, target.url, result.status_code, result.latency_ms);
                } catch (Error e) {
                    result.latency_ms = (get_monotonic_time() - start_us) / 1000;
                    result.error = e.message;
                    warning("Failed forwarding %s -> %s: %s", request.path, target.url, e.message);
                }

                request.forward_results.add(result);
            }

            if (storage != null) {
                storage.save_history();
            }
            this.forwarding_completed(request);
        }

        private void _load_rules() {
            if (!this.rules_file.query_exists()) {
                return;
            }
            try {
                uint8[] contents;
                this.rules_file.load_contents(null, out contents, null);
                var parser = new Json.Parser();
                parser.load_from_data((string) contents);
                var root = parser.get_root();
                if (root == null || root.get_node_type() != Json.NodeType.ARRAY) {
                    return;
                }
                root.get_array().foreach_element((arr, idx, elem) => {
                    var rule = ForwardRule.from_json(elem);
                    if (rule != null) {
                        this.rules.add(rule);
                    }
                });
            } catch (Error e) {
                warning("Failed to load forward rules: %s", e.message);
            }
        }

        private void _save_rules() {
            try {
                var builder = new Json.Builder();
                builder.begin_array();
                foreach (var rule in this.rules) {
                    builder.add_value(rule.to_json());
                }
                builder.end_array();

                var gen = new Json.Generator();
                gen.set_root(builder.get_root());
                gen.pretty = true;
                gen.indent = 2;

                var tmp = this.data_dir.get_child("forward_rules.json.tmp");
                tmp.replace_contents(gen.to_data(null).data, null, false,
                                     FileCreateFlags.REPLACE_DESTINATION, null);
                tmp.move(this.rules_file, FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                warning("Failed to save forward rules: %s", e.message);
            }
        }
    }
}
