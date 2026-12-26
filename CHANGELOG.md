# Changelog

All notable changes to `pulse` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
- Complete example REST API ([`examples/rest_api.blood`](examples/rest_api.blood)) and full benchmark suite ([`benchmarks/`](benchmarks/)).

### Performance
- Verified against **Go `1.27.5` + Echo `v5.5.0`** on Apple M4 Pro (14-core ARM64):
  - **1.32×–2.18× faster** 40-route radix lookup (7.12–31.41 ns, 0 heap allocations).
  - **1.36× faster** bare JSON pipeline and **6.06× faster** `POST` JSON bind + validate.
  - **+37% to +64% higher HTTP/1.1 throughput** across single-core, 8-shard multi-core (up to **203.7k req/s**, **2.91 MiB RSS**), and 8-process `SO_REUSEPORT` (up to **178.2k req/s** at `c=512`/`c=1024`) with **4.3×–14.6× lower memory footprint** and a **1.1 MiB** release binary (vs 9.9 MiB).
  - Preserved `http.Request.rx` across `App.handle_request` so `pkg/http`'s `Reactor` maintains full HTTP/1.1 keep-alive without premature connection closes.

### Known Limitations
- Pre-alpha Blood `v0.0.23` compiler constraints and idiomatic workarounds are documented in [`docs/limitations.md`](docs/limitations.md).
