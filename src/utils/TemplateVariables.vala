/*
 * Expands dynamic template variables for request replay and mock responses.
 */

using GLib;

namespace Sonar {

    /**
     * Expands {{timestamp}}, {{iso_timestamp}}, {{uuid}}, {{random}}, and {{random_hex}}.
     */
    public class TemplateVariables : GLib.Object {

        public static string expand(string input) {
            if (!input.contains("{{")) {
                return input;
            }

            string result = input;
            var now_utc = new DateTime.now_utc();

            if (result.contains("{{timestamp}}")) {
                result = result.replace("{{timestamp}}", now_utc.to_unix().to_string());
            }
            if (result.contains("{{iso_timestamp}}")) {
                result = result.replace("{{iso_timestamp}}", now_utc.format_iso8601());
            }
            while (result.contains("{{uuid}}")) {
                result = replace_first(result, "{{uuid}}", Uuid.string_random());
            }
            while (result.contains("{{random}}")) {
                int val = Random.int_range(100000, 999999);
                result = replace_first(result, "{{random}}", val.to_string());
            }
            while (result.contains("{{random_hex}}")) {
                uint64 hi = ((uint64) Random.next_int()) << 32 | (uint64) Random.next_int();
                result = replace_first(result, "{{random_hex}}", "%016llx".printf(hi));
            }
            return result;
        }

        private static string replace_first(string source, string token, string replacement) {
            int idx = source.index_of(token);
            if (idx < 0) return source;
            return source.substring(0, idx) + replacement + source.substring(idx + token.length);
        }
    }
}
