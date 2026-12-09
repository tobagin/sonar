/*
 * Security testing suite for Sonar
 */

using Sonar;

void test_ssrf_prevention() {
    string? error_msg = null;

    assert(!ValidationUtils.validate_forward_url("http://127.0.0.1:8080", false, out error_msg));
    assert(!ValidationUtils.validate_forward_url("http://localhost", false, out error_msg));
    assert(!ValidationUtils.validate_forward_url("http://192.168.1.1", false, out error_msg));
    assert(!ValidationUtils.validate_forward_url("http://10.0.0.1", false, out error_msg));
    assert(!ValidationUtils.validate_forward_url("http://172.16.0.1", false, out error_msg));

    assert(ValidationUtils.validate_forward_url("http://127.0.0.1:8080", true, out error_msg));
    assert(ValidationUtils.validate_forward_url("http://localhost:3000/hook", true, out error_msg));

    assert(!ValidationUtils.validate_forward_url("file:///etc/passwd", true, out error_msg));
    assert(!ValidationUtils.validate_forward_url("javascript:alert(1)", true, out error_msg));

    assert(ValidationUtils.validate_forward_url("https://api.example.com", false, out error_msg));
    assert(ValidationUtils.validate_forward_url("https://8.8.8.8", false, out error_msg));
}

void test_path_traversal_prevention() {
    string out_path;
    string? error;

    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*contains '..'*");
    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Path validation failed*");
    assert(!ValidationUtils.validate_path("../../../etc/passwd", out out_path, out error));
    Test.assert_expected_messages();

    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*contains '..'*");
    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Path validation failed*");
    assert(!ValidationUtils.validate_path("..\\windows\\system32", out out_path, out error));
    Test.assert_expected_messages();

    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*encoded traversal*");
    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Path validation failed*");
    assert(!ValidationUtils.validate_path("/api/%2e%2e/secret", out out_path, out error));
    Test.assert_expected_messages();

    assert(!ValidationUtils.validate_path("/webhook%00", out out_path, out error));

    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*line breaks*");
    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Path validation failed*");
    assert(!ValidationUtils.validate_path("/webhook\r\nInjected: 1", out out_path, out error));
    Test.assert_expected_messages();

    assert(ValidationUtils.validate_path("/api/webhooks", out out_path, out error));
    assert(ValidationUtils.validate_path("/test", out out_path, out error));
    assert(ValidationUtils.validate_path("/", out out_path, out error));
}

void test_method_validation() {
    string out_method;
    string? error;

    assert(ValidationUtils.validate_method("GET", out out_method, out error));
    assert(ValidationUtils.validate_method("POST", out out_method, out error));
    assert(ValidationUtils.validate_method("PUT", out out_method, out error));
    assert(ValidationUtils.validate_method("DELETE", out out_method, out error));

    assert(ValidationUtils.validate_method("get", out out_method, out error));
    assert(out_method == "GET");

    assert(!ValidationUtils.validate_method("INVALID", out out_method, out error));
    assert(!ValidationUtils.validate_method("", out out_method, out error));
}

void test_body_size_limits() {
    string out_body;
    string? warning_msg;
    int64 max_size = 10485760;

    string small_body = "small payload";
    assert(ValidationUtils.validate_body_size(small_body, max_size, out out_body, out warning_msg));
    assert(warning_msg == null);
    assert(out_body == small_body);

    var large_body = string.nfill(11 * 1024 * 1024, 'x');
    assert(!ValidationUtils.validate_body_size(large_body, max_size, out out_body, out warning_msg));
    assert(out_body.length == max_size);
    assert(warning_msg != null);
}

void test_input_sanitization() {
    var sec = SecurityManager.get_default();

    string dirty = "hello\x01\x07world";
    string cleaned = sec.sanitize_string(dirty, 100);
    assert(cleaned == "helloworld");

    assert(!ValidationUtils.is_safe_string("bad\x01text"));
    assert(ValidationUtils.is_safe_string("safe\ttext\n"));

    string long_string = string.nfill(200, 'a');
    string truncated = sec.sanitize_string(long_string, 50);
    assert(truncated.length == 50);
}

void test_rate_limiting() {
    var limiter = new RateLimiter(1, 2, 10);
    limiter.set_enabled(true);

    assert(limiter.check_rate_limit("/hook"));
    assert(limiter.check_rate_limit("/hook"));

    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Rate limit exceeded*");
    assert(!limiter.check_rate_limit("/hook"));
    Test.assert_expected_messages();

    limiter.reset("/hook");
    assert(limiter.check_rate_limit("/hook"));
}

int main(string[] args) {
    Test.init(ref args);

    Test.add_func("/security/ssrf_prevention", test_ssrf_prevention);
    Test.add_func("/security/path_traversal", test_path_traversal_prevention);
    Test.add_func("/security/method_validation", test_method_validation);
    Test.add_func("/security/body_size_limits", test_body_size_limits);
    Test.add_func("/security/input_sanitization", test_input_sanitization);
    Test.add_func("/security/rate_limiting", test_rate_limiting);

    return Test.run();
}
