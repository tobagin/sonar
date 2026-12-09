/*
 * Headless CI assertion command (`sonar-cli assert`) for verifying captured webhooks.
 */

using GLib;
using Json;

namespace Sonar {

    /**
     * Parsed options for `sonar-cli assert`.
     */
    public class AssertOptions : GLib.Object {
        public string? file_path { get; set; default = null; }
        public string? data_dir { get; set; default = null; }
        public int min_count { get; set; default = 1; }
        public int max_count { get; set; default = -1; }
        public string? method { get; set; default = null; }
        public string? path { get; set; default = null; }
        public string? provider { get; set; default = null; }
        public string? json_field { get; set; default = null; }
        public string? schema_file { get; set; default = null; }
        public string? baseline_schema_json { get; set; default = null; }
        public bool show_help { get; set; default = false; }
    }

    /**
     * Result of evaluating webhook assertions against a request set.
     */
    public class AssertOutcome : GLib.Object {
        public bool passed { get; set; default = false; }
        public int matched_count { get; set; default = 0; }
        public Gee.ArrayList<string> messages { get; set; }

        public AssertOutcome() {
            this.messages = new Gee.ArrayList<string>();
        }
    }

    /**
     * Evaluates deterministic webhook assertions for scripts and CI pipelines.
     */
    public class AssertCommand : GLib.Object {

        public static AssertOptions parse_args(string[] args) throws GLib.Error {
            var opts = new AssertOptions();
            for (int i = 1; i < args.length; i++) {
                string arg = args[i];
                if (arg == "-h" || arg == "--help") {
                    opts.show_help = true;
                    return opts;
                } else if (arg == "--file" && i + 1 < args.length) {
                    opts.file_path = args[++i];
                } else if (arg.has_prefix("--file=")) {
                    opts.file_path = arg.substring("--file=".length);
                } else if (arg == "--data-dir" && i + 1 < args.length) {
                    opts.data_dir = args[++i];
                } else if (arg.has_prefix("--data-dir=")) {
                    opts.data_dir = arg.substring("--data-dir=".length);
                } else if (arg == "--min-count" && i + 1 < args.length) {
                    opts.min_count = int.parse(args[++i]);
                } else if (arg.has_prefix("--min-count=")) {
                    opts.min_count = int.parse(arg.substring("--min-count=".length));
                } else if (arg == "--max-count" && i + 1 < args.length) {
                    opts.max_count = int.parse(args[++i]);
                } else if (arg.has_prefix("--max-count=")) {
                    opts.max_count = int.parse(arg.substring("--max-count=".length));
                } else if (arg == "--method" && i + 1 < args.length) {
                    opts.method = args[++i];
                } else if (arg.has_prefix("--method=")) {
                    opts.method = arg.substring("--method=".length);
                } else if (arg == "--path" && i + 1 < args.length) {
                    opts.path = args[++i];
                } else if (arg.has_prefix("--path=")) {
                    opts.path = arg.substring("--path=".length);
                } else if (arg == "--provider" && i + 1 < args.length) {
                    opts.provider = args[++i];
                } else if (arg.has_prefix("--provider=")) {
                    opts.provider = arg.substring("--provider=".length);
                } else if (arg == "--json-field" && i + 1 < args.length) {
                    opts.json_field = args[++i];
                } else if (arg.has_prefix("--json-field=")) {
                    opts.json_field = arg.substring("--json-field=".length);
                } else if (arg == "--schema" && i + 1 < args.length) {
                    opts.schema_file = args[++i];
                } else if (arg.has_prefix("--schema=")) {
                    opts.schema_file = arg.substring("--schema=".length);
                } else {
                    throw new IOError.INVALID_ARGUMENT(@"Unknown or incomplete option: $arg");
                }
            }
            return opts;
        }

        public static AssertOutcome evaluate_requests(Gee.List<WebhookRequest> requests, AssertOptions opts) {
            var outcome = new AssertOutcome();
            var matched = new Gee.ArrayList<WebhookRequest>();

            foreach (var req in requests) {
                if (opts.method != null && req.method.up() != opts.method.up()) {
                    continue;
                }
                if (opts.path != null && !PatternSpec.match_simple(opts.path, req.path)) {
                    continue;
                }
                if (opts.provider != null) {
                    string prov = (req.provider ?? "").down();
                    if (prov != opts.provider.down()) {
                        continue;
                    }
                }
                if (opts.json_field != null && !_matches_json_field(req.body, opts.json_field)) {
                    continue;
                }
                matched.add(req);
            }

            outcome.matched_count = matched.size;
            bool ok = true;

            if (matched.size < opts.min_count) {
                ok = false;
                outcome.messages.add(@"Expected at least $(opts.min_count) matching request(s), found $(matched.size)");
            }
            if (opts.max_count >= 0 && matched.size > opts.max_count) {
                ok = false;
                outcome.messages.add(@"Expected at most $(opts.max_count) matching request(s), found $(matched.size)");
            }

            if (ok && opts.baseline_schema_json != null) {
                foreach (var req in matched) {
                    var drifts = SchemaAnalyzer.detect_drift(opts.baseline_schema_json, req.body);
                    foreach (var d in drifts) {
                        if (d.kind == "removed" || d.kind == "type_changed") {
                            ok = false;
                            outcome.messages.add(@"Schema drift on $(req.path): $(d.description)");
                        }
                    }
                }
            }

            if (ok) {
                outcome.messages.add(@"Assertion passed: $(matched.size) matching request(s).");
            }
            outcome.passed = ok;
            return outcome;
        }

        private static bool _matches_json_field(string body, string expr) {
            if (body.strip().length == 0) return false;
            string field_path = expr;
            string? expected_val = null;
            int eq_idx = expr.index_of_char('=');
            if (eq_idx > 0) {
                field_path = expr.substring(0, eq_idx).strip();
                expected_val = expr.substring(eq_idx + 1).strip();
            }

            try {
                var parser = new Json.Parser();
                parser.load_from_data(body);
                var current = parser.get_root();
                if (current == null) return false;

                foreach (var part in field_path.split(".")) {
                    if (current.get_node_type() != Json.NodeType.OBJECT) return false;
                    var obj = current.get_object();
                    if (!obj.has_member(part)) return false;
                    current = obj.get_member(part);
                }

                if (expected_val == null) return true;
                if (current.get_node_type() != Json.NodeType.VALUE) return false;
                var vt = current.get_value_type();
                string actual;
                if (vt == typeof(string)) actual = current.get_string();
                else if (vt == typeof(bool)) actual = current.get_boolean() ? "true" : "false";
                else if (vt == typeof(int64)) actual = current.get_int().to_string();
                else if (vt == typeof(double)) actual = current.get_double().to_string();
                else return false;

                return actual == expected_val;
            } catch (Error e) {
                return false;
            }
        }

        public static int run(string[] args) {
            AssertOptions opts;
            try {
                opts = parse_args(args);
            } catch (Error e) {
                stderr.printf("Error: %s\n", e.message);
                return 2;
            }

            if (opts.show_help) {
                stdout.printf(
                    "Usage: sonar-cli assert [--file PATH | --data-dir DIR] [--min-count N] [--max-count N]\n" +
                    "                        [--method METHOD] [--path PATTERN] [--provider NAME]\n" +
                    "                        [--json-field path=value] [--schema SCHEMA.json]\n"
                );
                return 0;
            }

            if (opts.schema_file != null) {
                try {
                    string schema_data;
                    FileUtils.get_contents(opts.schema_file, out schema_data);
                    opts.baseline_schema_json = schema_data;
                } catch (Error e) {
                    stderr.printf("Failed to read schema file '%s': %s\n", opts.schema_file, e.message);
                    return 2;
                }
            }

            var requests = new Gee.ArrayList<WebhookRequest>();
            if (opts.file_path != null) {
                try {
                    var file = File.new_for_path(opts.file_path);
                    uint8[] raw;
                    file.load_contents(null, out raw, null);
                    string content = (string) raw;
                    if (content.contains("\"entries\"") && content.contains("\"log\"")) {
                        requests = ImportUtils.import_from_har(file);
                    } else {
                        requests = ImportUtils.import_from_json(file);
                    }
                } catch (Error e) {
                    stderr.printf("Failed to read requests file '%s': %s\n", opts.file_path, e.message);
                    return 2;
                }
            } else {
                var storage = new RequestStorage(1000, opts.data_dir);
                foreach (var r in storage.get_history()) {
                    requests.add(r);
                }
            }

            var outcome = evaluate_requests(requests, opts);
            foreach (var msg in outcome.messages) {
                if (outcome.passed) stdout.printf("%s\n", msg);
                else stderr.printf("FAIL: %s\n", msg);
            }
            return outcome.passed ? 0 : 1;
        }
    }
}
