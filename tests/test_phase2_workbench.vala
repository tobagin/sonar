using GLib;
using Sonar;

void test_provider_detector() {
    var empty_q = new HashTable<string, string>(str_hash, str_equal);

    // GitHub
    var gh_h = new HashTable<string, string>(str_hash, str_equal);
    gh_h.set("X-GitHub-Event", "push");
    var gh_req = new WebhookRequest.full("POST", "/gh", gh_h, "{}", empty_q);
    ProviderDetector.annotate_request(gh_req);
    assert(gh_req.provider == "GitHub");
    assert(gh_req.event_type == "push");

    // Stripe
    var st_h = new HashTable<string, string>(str_hash, str_equal);
    st_h.set("Stripe-Signature", "t=123,v1=abc");
    var st_req = new WebhookRequest.full("POST", "/stripe", st_h, "{\"type\":\"invoice.paid\"}", empty_q);
    ProviderDetector.annotate_request(st_req);
    assert(st_req.provider == "Stripe");
    assert(st_req.event_type == "invoice.paid");

    // Shopify
    var sh_h = new HashTable<string, string>(str_hash, str_equal);
    sh_h.set("X-Shopify-Topic", "orders/create");
    var sh_req = new WebhookRequest.full("POST", "/shopify", sh_h, "{}", empty_q);
    ProviderDetector.annotate_request(sh_req);
    assert(sh_req.provider == "Shopify");
    assert(sh_req.event_type == "orders/create");

    // Slack
    var sl_h = new HashTable<string, string>(str_hash, str_equal);
    sl_h.set("X-Slack-Signature", "v0=xyz");
    var sl_req = new WebhookRequest.full("POST", "/slack", sl_h, "{\"event\":{\"type\":\"app_mention\"}}", empty_q);
    ProviderDetector.annotate_request(sl_req);
    assert(sl_req.provider == "Slack");
    assert(sl_req.event_type == "app_mention");

    // Linear
    var ln_h = new HashTable<string, string>(str_hash, str_equal);
    ln_h.set("Linear-Signature", "abc");
    var ln_req = new WebhookRequest.full("POST", "/linear", ln_h, "{\"type\":\"Issue\",\"action\":\"create\"}", empty_q);
    ProviderDetector.annotate_request(ln_req);
    assert(ln_req.provider == "Linear");
    assert(ln_req.event_type == "Issue.create");

    // Discord
    var dc_h = new HashTable<string, string>(str_hash, str_equal);
    dc_h.set("X-Signature-Ed25519", "deadbeef");
    var dc_req = new WebhookRequest.full("POST", "/discord", dc_h, "{\"type\":1}", empty_q);
    ProviderDetector.annotate_request(dc_req);
    assert(dc_req.provider == "Discord");
    assert(dc_req.event_type == "type_1");

    // Twilio
    var tw_h = new HashTable<string, string>(str_hash, str_equal);
    tw_h.set("X-Twilio-Signature", "sig123");
    var tw_req = new WebhookRequest.full("POST", "/twilio", tw_h, "MessageStatus=delivered&From=%2B1555", empty_q);
    ProviderDetector.annotate_request(tw_req);
    assert(tw_req.provider == "Twilio");
    assert(tw_req.event_type == "delivered");

    // Unknown
    var unk_req = new WebhookRequest.full("GET", "/health", empty_q, "", empty_q);
    ProviderDetector.annotate_request(unk_req);
    assert(unk_req.provider == null);
    assert(unk_req.event_type == null);
}

void test_payload_decoder() {
    var empty_q = new HashTable<string, string>(str_hash, str_equal);

    // 1. URL-encoded form
    var form_h = new HashTable<string, string>(str_hash, str_equal);
    var form_req = new WebhookRequest.full(
        "POST", "/form", form_h, "event=order+created&email=dev%40example.com", empty_q,
        "application/x-www-form-urlencoded", 43
    );
    var form_secs = PayloadDecoder.decode_request(form_req);
    assert(form_secs.size >= 1);
    assert(form_secs.get(0).kind == "form");
    assert(form_secs.get(0).content.contains("dev@example.com"));

    // 2. JWT inside Authorization header
    string hdr_b64 = Base64.encode("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".data).replace("+", "-").replace("/", "_").replace("=", "");
    string clm_b64 = Base64.encode("{\"sub\":\"user_42\",\"role\":\"admin\"}".data).replace("+", "-").replace("/", "_").replace("=", "");
    string jwt = @"$hdr_b64.$clm_b64.signature";

    var jwt_h = new HashTable<string, string>(str_hash, str_equal);
    jwt_h.set("Authorization", @"Bearer $jwt");
    var jwt_req = new WebhookRequest.full("POST", "/jwt", jwt_h, "{}", empty_q, "application/json", 2);
    var jwt_secs = PayloadDecoder.decode_request(jwt_req);
    assert(jwt_secs.size == 1);
    assert(jwt_secs.get(0).kind == "jwt");
    assert(jwt_secs.get(0).content.contains("user_42"));
    assert(jwt_secs.get(0).content.contains("HS256"));

    // 3. Base64 field in JSON
    string payload_b64 = Base64.encode("{\"secret\":\"hello-sonar-v3\"}".data);
    var b64_req = new WebhookRequest.full("POST", "/b64", new HashTable<string, string>(str_hash, str_equal),
        @"{\"data\":\"$payload_b64\"}", empty_q, "application/json", 40);
    var b64_secs = PayloadDecoder.decode_request(b64_req);
    assert(b64_secs.size == 1);
    assert(b64_secs.get(0).kind == "base64");
    assert(b64_secs.get(0).content.contains("hello-sonar-v3"));
}

void test_template_variables() {
    string raw = "ts={{timestamp}} iso={{iso_timestamp}} u1={{uuid}} u2={{uuid}} r={{random}} h={{random_hex}}";
    string expanded = TemplateVariables.expand(raw);
    assert(!expanded.contains("{{"));
    assert(expanded.contains("ts="));
    assert(expanded.contains("iso="));

    // Verify two {{uuid}} placeholders produce distinct UUIDs
    string pair = TemplateVariables.expand("{{uuid}}|{{uuid}}");
    string[] parts = pair.split("|");
    assert(parts.length == 2);
    assert(parts[0].length == 36);
    assert(parts[0] != parts[1]);
}

public int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/phase2/provider_detector", test_provider_detector);
    Test.add_func("/phase2/payload_decoder", test_payload_decoder);
    Test.add_func("/phase2/template_variables", test_template_variables);
    return Test.run();
}
