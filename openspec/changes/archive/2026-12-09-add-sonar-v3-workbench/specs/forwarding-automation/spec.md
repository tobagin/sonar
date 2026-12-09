# Forwarding Inspector, Automation CLI & MCP, and Schema Codegen Specification

## ADDED Requirements

### Requirement: Forwarding Response Inspection and Path-Based Routing
`WebhookServer` MUST persist forwarding configuration, support ordered path-based routing rules (e.g., `/stripe/*` to one local port and `/github/*` to another), and record each forwarding attempt's target URL, HTTP response status, latency, and error message on the captured `WebhookRequest`.

#### Scenario: Path-matched forwarding records downstream status and latency
- **WHEN** a webhook arrives at `/stripe/events` and matches a persisted forwarding rule targeting `http://127.0.0.1:4242/webhook`
- **THEN** `WebhookServer` SHALL forward the request to that target, record the downstream status code, response snippet, and latency in milliseconds on `WebhookRequest.forward_results`, and display those forwarding results in the request inspector

### Requirement: Headless Automation CLI (`sonar-cli`)
Sonar MUST ship a headless `sonar-cli` binary built on `libsonar-core` supporting `capture`, `replay`, `export`, `assert`, and `mcp` commands for scripting, CI pipelines, and terminal workflows.

#### Scenario: CI capture and assertion exits with deterministic status
- **WHEN** a CI script runs `sonar-cli capture --port 8080 --duration 5s --export out.json` followed by `sonar-cli assert --file out.json --min-count 1 --method POST --path /hook`
- **THEN** `sonar-cli capture` SHALL run headless and write valid JSON/HAR output without requiring a display server
- **AND** `sonar-cli assert` SHALL exit `0` when all assertions match and non-zero with a diagnostic message when any assertion fails

### Requirement: Local MCP Server for AI Coding Workflows
`sonar-cli mcp` MUST expose a JSON-RPC 2.0 Model Context Protocol (MCP) server over stdio allowing coding agents to list/filter captured webhooks, read full request details, replay a request against a local URL, read/update mock rules, and query inferred schemas.

#### Scenario: Coding agent queries latest webhook and triggers replay via MCP
- **WHEN** an MCP client connects to `sonar-cli mcp` over stdio, performs `initialize`, and invokes `tools/call` for `list_requests`, `get_request`, or `replay_request`
- **THEN** `sonar-cli mcp` SHALL return structured JSON-RPC 2.0 responses backed by `RequestStorage` and `libsoup-3.0` without launching GTK

### Requirement: JSON Schema Inference, Drift Detection, and Typed Code Generation
A core `SchemaAnalyzer` and `CodeGenerator` MUST infer JSON Schemas per endpoint path from captured payloads, flag schema drift (new, missing, or type-changed fields) across requests, and generate copyable typed models in `TypeScript`, `Python (Pydantic/TypedDict)`, `Go`, `Rust (Serde)`, and `Vala`.

#### Scenario: Schema drift detected and typed models generated
- **WHEN** two JSON payloads arrive on `/webhooks/order` where the second payload changes a field type or removes a previously observed field
- **THEN** `SchemaAnalyzer` SHALL surface a schema drift indicator in the inspector
- **AND** `CodeGenerator` SHALL produce syntactically valid typed definitions for `TypeScript`, `Python`, `Go`, `Rust`, and `Vala` from the selected request payload
