/*
 * Request sanitization helper extracted from WebhookServer.
 */

using GLib;

namespace Sonar {

    /**
     * Validates and sanitizes incoming HTTP request fields into a WebhookRequest.
     */
    public class RequestSanitizer : GLib.Object {

        public static WebhookRequest? sanitize(
            string method,
            string path,
            HashTable<string, string> headers,
            string body,
            HashTable<string, string> query_params,
            string? content_type,
            int64 content_length,
            out bool is_valid,
            out string[] warnings
        ) {
            is_valid = true;
            var warnings_list = new Gee.ArrayList<string>();

            ValidationUtils.initialize();

            string clean_method;
            string? method_error;
            if (!ValidationUtils.validate_method(method, out clean_method, out method_error)) {
                if (method_error != null) warnings_list.add(method_error);
                if (clean_method.length == 0) is_valid = false;
            }

            string clean_path;
            string? path_error;
            if (!ValidationUtils.validate_path(path, out clean_path, out path_error)) {
                if (path_error != null) {
                    warnings_list.add(path_error);
                    if (path_error.contains("path traversal") || path_error.contains("dangerous characters")) {
                        is_valid = false;
                    }
                }
            }

            HashTable<string, string> clean_headers;
            string[] header_warnings;
            ValidationUtils.validate_headers(headers, out clean_headers, out header_warnings);
            foreach (var w in header_warnings) {
                warnings_list.add(w);
            }

            string clean_body;
            string? body_warning;
            int64 max_body_size = 10485760; // 10MB default
            ValidationUtils.validate_body_size(body, max_body_size, out clean_body, out body_warning);
            if (body_warning != null) warnings_list.add(body_warning);

            HashTable<string, string> clean_query_params;
            string[] query_warnings;
            ValidationUtils.validate_query_params(query_params, out clean_query_params, out query_warnings);
            foreach (var w in query_warnings) {
                warnings_list.add(w);
            }

            string? clean_content_type;
            if (!ValidationUtils.validate_content_type(content_type, out clean_content_type) && content_type != null) {
                warnings_list.add("Invalid or too long content type");
            }

            if (content_length >= 0) {
                var security_mgr = SecurityManager.get_default();
                if (!security_mgr.validate_body_size(content_length, max_body_size)) {
                    warnings_list.add(@"Content-Length header indicates size exceeds limit: $(content_length) bytes");
                }
            }

            warnings = warnings_list.to_array();
            if (!is_valid) {
                return null;
            }

            return new WebhookRequest.full(
                clean_method,
                clean_path,
                clean_headers,
                clean_body,
                clean_query_params,
                clean_content_type,
                content_length
            );
        }
    }
}
