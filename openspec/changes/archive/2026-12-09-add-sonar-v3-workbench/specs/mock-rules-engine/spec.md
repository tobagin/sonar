# Rule-Based Mock & Chaos Engine Specification

## ADDED Requirements

### Requirement: Ordered Conditional Mock Rules Engine
`MockManager` and `MockResponseDialog` MUST support an ordered list of conditional mock rules (alongside a global default fallback) that match incoming requests by path glob or regular expression, HTTP method, header presence/value, or JSON body field expression.

#### Scenario: First matching mock rule determines response
- **WHEN** an incoming webhook matches rule 1 (`POST /webhooks/stripe` with JSON field `type == "invoice.payment_failed"`) before a catch-all rule 2
- **THEN** `WebhookServer` SHALL return rule 1's configured status code, custom response headers, content type, and body
- **AND** requests not matching any specific rule SHALL use the global mock fallback if enabled or the default `200 OK` capture response

### Requirement: Chaos Engineering, Artificial Delay, and Retry Sequences
Mock rules MUST support configurable response latency (fixed or min-max jitter range in milliseconds) and stateful retry/failure sequences (for example, returning `500` or `503` for the first N matching requests before returning `200`) to test webhook provider retry and timeout behavior.

#### Scenario: Testing provider retry logic with chaos sequence
- **WHEN** a rule is configured to fail 2 times with status `503` and then succeed with `200`, and 3 matching requests arrive
- **THEN** `WebhookServer` SHALL return `503` for the first 2 requests and `200` for the 3rd request while recording all 3 captured attempts

#### Scenario: Artificial latency delay applied asynchronously
- **WHEN** a matching mock rule specifies a delay of `500 ms`
- **THEN** `WebhookServer` SHALL pause the response asynchronously for ~500 ms without blocking the GTK main UI loop or other concurrent requests

### Requirement: Dynamic Mock Templates, Forwarding Coexistence, and Migration
Mock responses MUST support dynamic template placeholders (`{{uuid}}`, `{{timestamp}}`, `{{req.method}}`, `{{req.path}}`, `{{req.header.<name>}}`, `{{req.body.<json_path>}}`), allow forwarding to remain enabled optionally when mock mode handles a request, and automatically migrate legacy single-response `mock_config.json` files on load.

#### Scenario: Legacy mock_config.json migrated seamlessly
- **WHEN** an existing `mock_config.json` from Sonar v2.x is loaded and no `mock_rules.json` exists yet
- **THEN** `MockManager` SHALL preserve the legacy `enabled`, `status_code`, `content_type`, and `body` settings inside the migrated rules configuration without user intervention
