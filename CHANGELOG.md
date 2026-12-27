# Changelog

All notable changes to `pulse` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Performance & Core Fixes
- **Zero-alloc hot-path optimizations:**
  - Flat `Router.edge_pool: Vec<StaticEdge>` making `RadixNode` `@derive(Copy)` POD.
  - Pre-compiled static middleware headers (`CompiledMiddleware` for `Secure`, `CORS`, `RequestID`, `RateLimit`) skipping per-request string joins and CRLF re-validation (`response_with_prevalidated_headers`).
  - Zero-alloc stack SSO `RequestID` generator (`[u8; 20]` seeded once at registration, 0 clock syscalls/req) and `Context.set("request_id", ...)` fast-path avoiding `Context.meta` heap allocation.
  - Power-of-2 bitmask indexing (`tag & mask`) in `RateLimitTable`.
  - Pre-baked `http.PreparedReply` fast path for `/openapi.json` and `/docs` in `PulseHandler`, zero-Context OpenAPI short-circuit in `prepare_dispatch`, `has_suffix_params` router fast-path guard, `fast_proxy_cfg` avoiding per-request `TrustedProxyConfig` clones when `trust_proxy == false`, and zero-copy `date` forwarding.
- **Security, correctness & quality fixes:**
  - Fixed `run_with_timeout` to execute preemptive `with_timeout` over shareable `Dispatch` via a dedicated inner helper (resolving Blood `v0.0.23` BIR lowering `UseUninit`).
  - Achieved **100.0% symbol and definition-line coverage** (`832/832` symbols, `0` unreachable private definitions) enforced in CI and pre-commit hooks, and refreshed README benchmarks (`~171k–178k req/s` single/multi-core, `790 ns` MW stack).
  - Spoofing-resistant `TrustedProxyConfig` right-to-left `X-Forwarded-For` extraction (`with_hops`, `with_trusted_ips`, private-network skipping) + `Context.set_remote_ip`.
  - Group-scoped CORS `OPTIONS` preflight resolution via `Router.lookup_any_route_id`.
  - Structured `FieldError` list preserved in `HttpError.fields` / `ErrorBody.fields` (`@std.Json(omit_empty)`) + RFC 9457 `ProblemDetails` & `problem_details_error_handler`.
  - Native IPv6 & IPv4 bind address parsing (`parse_socket_addr`, `listen_addr`).

### Added
- **Routing & Context Ergonomics:**
  - Suffix path parameters (`/files/:name.json`, `/users/:id-profile`) in `Router`, auto-`HEAD` fallback (`app.set_auto_head`), custom `404`/`405` handlers, `CleanPath` pre-middleware, and virtual-host/subdomain `HostRouter`.
  - `FromParam` trait + `c.param_as<T>` / `c.query_as<T>` / `c.query_or` / `c.query_all` / `c.headers_all`, `c.host`, `c.scheme`, `c.is_tls`, `c.is_ajax`, RFC 9110 `c.accepts`, `json_raw`, `json_pretty`, sanitized `attachment`/`inline_file`, `pub shareable service Renderer` + `c.render`, and total RFC 7578 `multipart/form-data` parsing (`c.multipart_form`, `c.form_file`).
- **Security, Compression & Middleware Parity:**
  - `Compress` (`zstd`/`gzip`/`deflate` with q-value negotiation and zero-inflation guard) & `Decompress` (zip-bomb `max_decompressed_bytes` -> `413`).
  - `JWT` (`HS256`/`HS384`/`HS512`, `EdDSA`/`Ed25519`, `jwt_sign`/`jwt_verify`, `alg: none` & confusion protection).
  - `CSRF` (`Sec-Fetch-Site` + `trusted_origins` + constant-time double-submit cookie/header).
  - Signed (HMAC-SHA256) and encrypted (AES-GCM AEAD) cookies (`cookies.blood`).
  - `ETag` (BLAKE2s-256 + `304`), `HTTPSRedirect`, `WWWRedirect`/`NonWWWRedirect`, `MethodOverride`, `BodyDump`, and lock-free `ConcurrencyLimit` (`503 + Retry-After`).
- **Static Files, Reverse Proxy & Prometheus Metrics:**
  - Filesystem static file/directory serving (`StaticConfig`, `c.file`, `serve_static_dir`, SPA fallback) and zero-syscall startup-precompressed `StaticAssetBundle` (`app.mount_static_assets`).
  - Weighted round-robin `ReverseProxy` (`http.Call` forwarding + `http.Outcome.Pipe` zero-copy splicing).
  - Lock-free Prometheus `Metrics` middleware and `/metrics` exposition endpoint (`app.use_metrics`, `app.mount_metrics`).
- **Production Servers, TLS 1.3, Unix Sockets, Sharding & Live Streaming:**
  - `PulseExchange` / `PulseExchangeView` + effect-polymorphic `LiveStream` service (`Outcome.Pull`, `Outcome.Sse`, `Outcome.Upgrade`, `Outcome.Pipe`) + `App.start_exchange*`.
  - Native TLS 1.3 serving (`tls_server_from_pem`, `tls_server_from_files`, `App.start_tls*`), Unix domain sockets (`App.start_unix*`), `ServerLifecycle` startup/shutdown hooks (`App.start_with_lifecycle*`), and one-call multi-core `start_sharded_until`.
- **Compile-Time `@derive(pulse.Validate)` & OpenAPI 3.1 Enhancements:**
  - Compile-time `@derive(pulse.Validate)` with `@pulse.Validate(...)` field attributes (`non_empty`, `min_len`, `max_len`, `min`, `max`, `email`, `url`, `ascii`, `one_of`, `skip`), compile-time rule/type checking, recursive nested struct / `Option<T>` / `Vec<T>` dotted paths (`address.city`, `tags[0].label`), and `ValidationError` combinators.
  - OpenAPI 3.1 `components.schemas` + `$ref` deduplication (`Schema.ref_name`, `OpenApiConfig.with_schema`, `RouteDoc.request_body_ref`/`response_ref`), `multipart/form-data` & `Schema.binary()`, `ToSchema` impls for all error/problem types, and opt-in `auto_error_responses` (`401`/`422`).

## [0.1.0-alpha.1] - 2026-12-26

First public alpha release of `pulse`, built and verified against **Blood `v0.0.23` (`#d1b78d0b`)** and official `pkg/http` (`v0.0.23`, zero `std.Unsafe`, zero FFI).

### Added

#### Radix Router & Nestable Groups
- Compact per-method flat-array radix tree router ([`router.blood`](router.blood)) supporting `GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD`, `OPTIONS`, `ANY`, and `MATCH`.
- Deterministic route precedence (`Static > :param > *`) with inline first-edge dispatch, SIMD slice/byte scanning, bounded iterative backtracking, and a shadow allow-mask tree for single-walk `404 Not Found` vs `405 Method Not Allowed` with accurate `Allow` headers.
- Zero-allocation / zero-buffer-copy `lookup_into` hot path, route naming (`.name_route`), reverse URL generation (`app.reverse`), route introspection (`app.routes`), and total panic-free path percent-decoding against hostile inputs.
- Arbitrarily nestable route groups ([`group.blood`](group.blood), `AppGroup` in [`lib.blood`](lib.blood)) inheriting path prefixes, scoped middleware chains, and OpenAPI tags/security schemes.

#### Core Request/Response, Errors & Dependency Injection
- Value-returning `Response` builder ([`context.blood`](context.blood)) with `.json`, `.text`, `.html`, `.blob`, `.no_content`, `.redirect`, `.stream`, `.sse`, and chainable `.with_header`, `.with_added_header`, `.with_content_type`, `.with_cookie`, `.with_status`, plus zero-lock-in `.from_raw`/`.into_raw` access to `pkg/http`.
- `Context` request accessors (`method`, `path`, `param`, `query`, `queries`, `header`, `bearer`, `cookie`, `real_ip`, `body_bytes`, `set`/`get`), inline path parameter storage (0 heap allocations for 0..2 parameters), and thin SSE/WebSocket escape hatches over `pkg/http`.
- Structured `HttpError` + `IntoHttpError` trait ([`error.blood`](error.blood)) with `pulse.adapt` / `pulse.map_err` helpers, customizable global `ErrorHandler`, default JSON error envelope (`{"error":{"code","message","request_id"}}`), and strict debug-mode gating of server-only `internal` details.
- Dual-mode handler architecture ([`lib.blood`](lib.blood)): Mode A (`needs`-based DI via `pub shareable service pulse.Dispatch`) and Mode B (zero-boilerplate direct pure handlers) coexisting in the same `App`.

#### Unified Binder & Validation
- Unified request binder ([`binder.blood`](binder.blood)): `bind_json`, `bind_query`, `bind_form`, `bind_params`, `bind_headers`, and Content-Type-aware `bind` (`400` / `415`).
- Pluggable `Validate` trait (`ValidationError` -> `422 Unprocessable Entity` via `IntoHttpError`) plus `bind_*_and_validate` convenience methods.

#### Pre-Composed Middleware Pipeline & 9-Module Suite
- Pre-composed `Pre -> Router -> Global -> Group -> Route -> Handler -> ErrorHandler` pipeline ([`middleware/pipeline.blood`](middleware/pipeline.blood)) with stack-allocated unwind frames, `Config.default()`, and optional `skipper: Option<fn(Context) -> bool>`.
- All 9 v0.1 API middleware modules:
  1. `Pre`: `RemoveTrailingSlash`, `AddTrailingSlash`, rule-based `Rewrite` with optional redirect ([`middleware/rewrite.blood`](middleware/rewrite.blood))
  2. `RequestID`: sanitized incoming propagation or atomic sequence generation + response echo ([`middleware/request_id.blood`](middleware/request_id.blood))
  3. `Logger`: low-overhead structured `std.Log` emission + custom `on_log` callback ([`middleware/logger.blood`](middleware/logger.blood))
  4. `CORS`: exact/wildcard/subdomain/predicate origins, credentials safety, automatic `OPTIONS` preflight ([`middleware/cors.blood`](middleware/cors.blood))
  5. `BodyLimit`: `413 Payload Too Large` + `App.serve_options()` sync with `pkg/http`'s wire `max_body` ([`middleware/body_limit.blood`](middleware/body_limit.blood))
  6. `RateLimiter`: lock-free SipHash-1-3 atomic CAS token bucket returning `429` + `Retry-After` ([`middleware/rate_limit.blood`](middleware/rate_limit.blood))
  7. `Timeout`: preemptive deadline via `std.tasks.with_timeout` returning `504 Gateway Timeout` ([`middleware/timeout.blood`](middleware/timeout.blood))
  8. `Secure`: `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `CSP`, `HSTS` ([`middleware/secure.blood`](middleware/secure.blood))
  9. `BasicAuth` & `KeyAuth`: header/query/cookie lookup, constant-time `std.crypto.ct_eq`, `401` + `WWW-Authenticate` ([`middleware/auth.blood`](middleware/auth.blood))

#### Zero-Overhead Opt-In OpenAPI 3.1 & Swagger UI / Scalar
- Compile-time `@derive(pulse.ToSchema)` deriver ([`openapi.blood`](openapi.blood)) supporting nested structs, `Option<T>`, `Vec<T>`, `Map<str, T>`, unit and payload enums, default values, `priv` field omission, and `///` doc comments as JSON Schema `"description"`.
- Composable manual `Schema` builders (`Schema.string`, `Schema.integer`, `Schema.object_builder`, constraints, formats, unions).
- Off-hot-path `RouteDoc` metadata side table, automatic `:param`/`*` path parameter extraction, inherited group tags/security, `Bearer`/`ApiKey`/`Basic` security schemes, one-time pre-serialized `/openapi.json`, and Swagger UI 5 / Scalar HTML at `/docs`.

#### Server Lifecycle, Multi-Core Scaling & In-Memory Testing
- `App.start`, `App.start_with`, `App.start_port_with`, `App.start_on_signals` with graceful `SIGINT`/`SIGTERM` shutdown.
- `App.start_reuseport` for multi-process horizontal scaling via `SO_REUSEPORT`, and `PulseHandler` (`impl http.Handler`) for lock-free multi-core sharded serving via `http.listen_shards` + `http.serve_sharded_until`.
- First-class in-memory testing harness ([`testing.blood`](testing.blood)): `pulse.test_app` over `http.Call.Loopback` supporting `send`, `send_with_dispatch`, `send_with_log`, `send_full`, and fluent one-shot builders.
- Complete example REST API ([`examples/rest_api.blood`](examples/rest_api.blood)).

### Performance
- Verified against **Go `1.27.5` + Echo `v5.5.0`** on Apple M4 Pro (14-core ARM64):
  - **1.32×–2.18× faster** 40-route radix lookup (7.12–31.41 ns, 0 heap allocations).
  - **1.36× faster** bare JSON pipeline and **6.06× faster** `POST` JSON bind + validate.
  - **+37% to +64% higher HTTP/1.1 throughput** across single-core, 8-shard multi-core (up to **203.7k req/s**, **2.91 MiB RSS**), and 8-process `SO_REUSEPORT` (up to **178.2k req/s** at `c=512`/`c=1024`) with **4.3×–14.6× lower memory footprint** and a **1.1 MiB** release binary (vs 9.9 MiB).
  - Preserved `http.Request.rx` across `App.handle_request` so `pkg/http`'s `Reactor` maintains full HTTP/1.1 keep-alive without premature connection closes.

### Known Limitations
- Pre-alpha Blood `v0.0.23` compiler constraints and idiomatic workarounds are documented in [`docs/limitations.md`](docs/limitations.md).
