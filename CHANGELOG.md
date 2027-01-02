# Changelog

All notable changes to `pulse` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.1] - 2027-01-02

Maintenance and **Blood `v0.0.30`** compatibility release — 100% API-compatible with `v0.3.0`, preserving **zero `std.Unsafe`, zero FFI, zero traps, `0` lint findings, `0` dead private defs, and 100.0% symbol & line coverage (`657/657` symbols, `7,311/7,311` lines)**.

### Blood `v0.0.30` Toolchain & Compatibility
- **Blood `v0.0.30` Upgrade (#29):** Updated toolchain, CI matrix, GitHub Pages workflow, `Dockerfile` (installing `clang-19` / `lld-19` on `debian:bookworm-slim` for the non-Windows AArch64 Clang 18+ floor), SHA-256 installer, and locked dependencies (`html`, `http`, `schedule`, `tls`, `tls.io` at `c28f09053cb2`).
- **`http.SocketTransport` `BorrowedFd` Alignment (#29):** Updated `pulse.start_sharded_until` internals to pass `std.os.BorrowedFd` (replacing raw `i32`) to `http.SocketTransport` for Blood `v0.0.29+` / `v0.0.30` compatibility.
- **Docs, Skill & Website (#29):** Updated `README.md`, `CONTRIBUTING.md`, `docs/`, `llms.txt`, `skills/pulse/SKILL.md`, `pulse_pq_status()`, and re-exported `site/`.

## [0.3.0] - 2026-12-30

**Blood `v0.0.28`** compatibility and **pluggable `tls.Tls` capability** release — preserving **zero `std.Unsafe`, zero FFI, zero traps, `0` lint findings, `0` dead private defs, and 100.0% symbol & line coverage (`657/657` symbols, `7,306/7,306` lines)**.

### Breaking Changes
- **Explicit `tls.Tls` Capability for TLS 1.3 Servers (#27):** Migrated `tls_server_from_pem`, `tls_server_from_files`, `App.start_tls`, and `App.start_tls_on_signals` from `tls.TlsServer` to `tls.Server` + `needs { tls.Tls }` (`tls.Tls.open_server` / `close_server`), matching Blood `v0.0.27`/`v0.0.28` `pkg/http`. Callers now select their TLS backend once at `main`/`test` (`tls.Unaudited` pure-Blood or `tls.awslc.Live` statically linked AWS-LC) while `pulse` remains 100% zero-`Unsafe` and zero-FFI.
- **Root `Grant.source` in `package.blood` (#27):** Downstream manifests targeting Blood `v0.0.27+` / `v0.0.28` require `source: .Blood` on root `Grant` entries.

### Blood `v0.0.28` Toolchain & Dependencies
- **Blood `v0.0.28` Upgrade (#27):** Updated toolchain, CI matrix, GitHub Pages workflow, `Dockerfile`, SHA-256 installer, locked dependencies (`html`, `http`, `schedule`, `tls`, `tls.io` at `c3b7430d145e`), P-384 ECDHE transport status (`pulse_pq_status()`), docs, `llms.txt`, AI Agent Skill, and self-hosted site.

## [0.2.1] - 2026-12-29

Maintenance, performance, developer experience, supply-chain hardening, and **Blood `v0.0.26`** release — 100% API-compatible with `v0.2.0`, preserving **zero `std.Unsafe`, zero FFI, zero traps, `0` lint findings, `0` dead private defs, and 100.0% symbol & line coverage**.

### Blood `v0.0.26` Compatibility
- **Blood `v0.0.26` Upgrade (#25):** Updated toolchain, CI matrix, GitHub Pages workflow, `Dockerfile`, SHA-256 installer, and locked dependencies (`html`, `http`, `schedule`, `tls`, `tls.io`) to **Blood `v0.0.26` (`5e39bf1df33b`)**.
- **Strict Dependency Declarations (`#8925`):** Declared `html` and `tls` as direct dependencies in `package.blood`.
- **Sharded Multi-Core Serving (`std.Storable`):** Updated `pulse.start_sharded_until` to drive per-shard `http.Reactor` loops directly with `std.sys.Waker` supervision and linear teardown, keeping `PulseHandler`'s zero-copy pure-handler dispatch compatible with `http.serve_sharded_until`'s new `std.Storable` bound.

### Performance & Developer Experience
- **Single-Lookup Wire Dispatch (#21):** Eliminated redundant radix lookups and allocations on `PulseHandler` hot paths (`/healthz`, `/readyz`, `/metrics`, default `404`/`405`, OpenAPI `PreparedReply`, and single-lookup middleware pipelines).
- **Official Self-Hosted Site & DX Assets (#17, #18, #19, #20, #22, #23):** Added the GitHub Pages website generated directly by `pulse` (`examples/site.blood` + `html.Buffer` + OpenAPI 3.1), minimal Blood/ECG brand assets, `llms.txt`, AI Agent Skill (`skills/pulse/SKILL.md`), 50-line starter (`examples/hello.blood`), and reproducible multi-stage `Dockerfile`.

### Security & Supply-Chain Hardening
- **OpenSSF Scorecard `Pinned-Dependencies` 10/10 (#24):** Pinned `Dockerfile` `debian:bookworm-slim` builder and runtime stages to their multi-arch OCI manifest digest (with automated Dependabot `docker` updates), hash-pinned CI Python linters in `.github/requirements-lint.txt` (`--require-hashes --only-binary=:all:`), and fixed `PATH` propagation in the `blood-test-sanitizers` pre-push hook.

## [0.2.0] - 2026-12-27

Major feature, performance, and **Post-Quantum Cryptography by Default** release — built and verified on **Blood `v0.0.25`**, surpassing Go Echo `v5.5.0` across router, middleware pipeline, JSON bind+validate, and real HTTP/1.1 Keep-Alive throughput while preserving **zero `std.Unsafe`, zero FFI, zero traps, and 100.0% symbol & line coverage (`1,142/1,142` symbols, `17,475/17,475` lines)**.

### Post-Quantum Cryptography by Default (Pure Blood, Zero FFI)
- **NIST FIPS 203 `ML-KEM-768` & Hybrid `X25519-MLKEM768` ([`src/crypto/mlkem.blood`](src/crypto/mlkem.blood)):**
  - Pure-Blood `mlkem768_keygen*`, `mlkem768_encaps*`, `mlkem768_decaps` (with constant-time implicit rejection & strict modulus validation), IETF wire-order `X25519-MLKEM768`, and authenticated **PQ Sealed Envelopes** (`pq_seal_envelope` / `pq_open_envelope` using `X25519-MLKEM768 + AES-256-GCM`).
  - `CryptoPolicy.PostQuantum` default (`default_crypto_policy()`) and `pulse_pq_status() -> PqSecurityReport`.
- **NIST FIPS 204 `ML-DSA-65` ([`src/crypto/mldsa.blood`](src/crypto/mldsa.blood)):**
  - Pure-Blood `mldsa65_keygen*`, `mldsa65_sign*`, and `mldsa65_verify` (55.3 µs verify / 56.3 µs full HTTP+JWT dispatch per core on Apple M4 Pro).
- **Post-Quantum Defaults Across the Entire Framework:**
  - **JWT ([`src/middleware/jwt.blood`](src/middleware/jwt.blood)):** `JwtConfig.default()` now defaults to **`JwtAlg.MLDSA65`**, `JwtConfig.hmac(...)` defaults to Grover-safe **`JwtAlg.HS512`**, plus `JwtConfig.mldsa65`, `jwt_sign_pq`, `JwtAlg.ES256`, `kid` multi-key rotation, and JWKS (`oct`/`OKP`/`EC`/`AKP`).
  - **Cookies & Sessions ([`src/core/cookies.blood`](src/core/cookies.blood), [`src/middleware/session.blood`](src/middleware/session.blood), [`src/middleware/csrf.blood`](src/middleware/csrf.blood)):** Upgraded signed cookies to **HMAC-SHA-512**, enforced **32-byte AES-256-GCM** keys on encrypted cookies, added asymmetric `with_pq_sealed_cookie`/`pq_sealed_cookie`, upgraded `generate_session_id()` to **256-bit CSPRNG**, and upgraded CSRF tokens to **256-bit SHA3-256**.

### Repository Structure & Blood `v0.0.25`
- **Structured `src/` & `tests/` Layout:** Organized all library code under domain-focused folders (`src/app.blood`, `src/core/`, `src/routing/`, `src/binding/`, `src/crypto/`, `src/middleware/`, `src/server/`, `src/openapi/`, `src/testing/`) and moved all 14 test suites into `tests/` while preserving a single `namespace pulse` with zero breaking API changes. Extracted `AppGroup` into [`src/routing/group.blood`](src/routing/group.blood) and `AddrError`/`App.start*`/`PulseHandler` into [`src/server/handler.blood`](src/server/handler.blood).
- **Blood `v0.0.25` Upgrade:** Updated toolchain, CI, SHA-256 installer, locked dependencies (`http`, `tls`, `tls.io`, `html`, `schedule`), and strict `view_escapes` / `ClientHeaders` compatibility.

### Performance & Hot-Path Architecture
- **Zero-Copy Pipeline & Header Fusion:**
  - Replaced `CompiledMiddleware` value copies with 8-byte `@derive(Copy)` `MwSlot` + typed `MwStore` side-tables, cutting `MW stack` latency by **~50%** (`505.5 ns` vs Echo `737.7 ns`, **1.46× faster**) and `MW + RateLimiter` to **`715.1 ns`** vs Echo `1,031 ns` (**1.44× faster**).
  - Single-pass `prescan_mw_headers`, LIFO collision-free header fusion, single-lookup dispatch in `App.handle_request_with_log`, zero-copy `req.rx` swap-in/swap-out on zero-middleware Mode A `Dispatch`, parallel `edge_bytes`/`edge_nodes` in `Router`, and wire-level zero-`Context` `StaticAssetBundle` serving on `PulseHandler`.
  - Flat `Router.edge_pool` POD `RadixNode`, zero-alloc SSO `RequestID`, power-of-2 bitmask `RateLimitTable`, and pre-baked `http.PreparedReply` OpenAPI fast paths.
- **Security, correctness & quality fixes:**
  - Fixed `run_with_timeout` preemptive `with_timeout` BIR lowering and enforced **100.0% symbol coverage** & `0` dead private defs in CI and pre-commit hooks.
  - Spoofing-resistant `TrustedProxyConfig` right-to-left `X-Forwarded-For` extraction, group-scoped CORS `OPTIONS` preflight, RFC 9457 `ProblemDetails`, and IPv6/IPv4 `parse_socket_addr`.

### Added
- **Sessions, Response Cache, Distributed RateLimitStore & RFC 9110 Range 206:**
  - Stateless AES-256-GCM cookie sessions & stateful `pub shareable service SessionStore` + `MemorySessionStore` (flash messages, ID rotation, expiration).
  - Affine, thread-safe atomic circular-slab `ResponseCache` middleware (`app.use_response_cache`, `X-Cache: HIT|MISS`, `Cache-Control` respect) + pluggable `CacheStore`.
  - `X-RateLimit-Reset` header emission + pluggable `pub shareable service RateLimitStore` (`rate_limit_check_store`).
  - Static `StaticAssetBundle` RFC 9110 `Accept-Ranges: bytes`, `206 Partial Content` + `Content-Range`, and `416 Range Not Satisfiable`.
- **Observability, Kubernetes Health Probes & Real-Time Hubs:**
  - Bounded lock-free per-route Prometheus metrics (`{prefix}_http_requests_by_route_total{method,route,status_class}` & duration sum, `<unmatched>` 404 cap).
  - W3C Trace Context middleware (`src/middleware/trace.blood`, `app.use_trace`, `traceparent`/`tracestate` propagation, zero-syscall SplitMix64 IDs, `LogEntry.trace_id` correlation).
  - Kubernetes `/healthz` & `/readyz` probes (`src/server/health.blood`, `app.mount_health`, atomic `set_health_draining` -> immediate `503`, `HealthCheck` service).
  - High-level `SseBroker` (room pub-sub, monotonic IDs, `Last-Event-ID` ring replay) and `WsHub` (room membership & single-encode RFC 6455 broadcast).
- **OpenAPI 3.1 Constraints, Native Blood `html` Adapter & DX:**
  - Declarative `@pulse.ToSchema(min_len, max_len, min, max, format, example, one_of, deprecated)` compile-time JSON Schema 2020-12 constraints working seamlessly alongside `@pulse.Validate(...)`.
  - Native Blood `html` adapter ([`src/core/html.blood`](src/core/html.blood)): `Response.html_doc`, `Response.html_render`, `Context.html_doc`, `Context.html_render`, `html_page_document`.
  - Ergonomic inline scoped middleware helpers on `AppGroup` (`g.use_jwt`, `g.use_cors`, `g.use_rate_limit`, `g.use_response_cache`, `g.use_trace`, `g.use_metrics`, …), `App.format_routes` / `App.print_routes`, and automatic cookie-jar **`TestSession`** in [`src/testing/testing.blood`](src/testing/testing.blood).
- **Routing & Context Ergonomics:**
  - Suffix path parameters (`/files/:name.json`, `/users/:id-profile`) in `Router`, auto-`HEAD` fallback (`app.set_auto_head`), custom `404`/`405` handlers, `CleanPath` pre-middleware, and virtual-host/subdomain `HostRouter`.
  - `FromParam` trait + `c.param_as<T>` / `c.query_as<T>` / `c.query_or` / `c.query_all` / `c.headers_all`, `c.host`, `c.scheme`, `c.is_tls`, `c.is_ajax`, RFC 9110 `c.accepts`, `json_raw`, `json_pretty`, sanitized `attachment`/`inline_file`, `pub shareable service Renderer` + `c.render`, and total RFC 7578 `multipart/form-data` parsing (`c.multipart_form`, `c.form_file`).
- **Security, Compression & Middleware Parity:**
  - `Compress` (`zstd`/`gzip`/`deflate` with q-value negotiation and zero-inflation guard) & `Decompress` (zip-bomb `max_decompressed_bytes` -> `413`).
  - `JWT` (`HS256`/`HS384`/`HS512`, `EdDSA`/`Ed25519`, `jwt_sign`/`jwt_verify`, `alg: none` & confusion protection).
  - `CSRF` (`Sec-Fetch-Site` + `trusted_origins` + constant-time double-submit cookie/header).
  - Signed (HMAC-SHA-512) and encrypted (AES-256-GCM AEAD) cookies (`src/core/cookies.blood`).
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
- Compact per-method flat-array radix tree router ([`src/routing/router.blood`](src/routing/router.blood)) supporting `GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD`, `OPTIONS`, `ANY`, and `MATCH`.
- Deterministic route precedence (`Static > :param > *`) with inline first-edge dispatch, SIMD slice/byte scanning, bounded iterative backtracking, and a shadow allow-mask tree for single-walk `404 Not Found` vs `405 Method Not Allowed` with accurate `Allow` headers.
- Zero-allocation / zero-buffer-copy `lookup_into` hot path, route naming (`.name_route`), reverse URL generation (`app.reverse`), route introspection (`app.routes`), and total panic-free path percent-decoding against hostile inputs.
- Arbitrarily nestable route groups ([`src/routing/group.blood`](src/routing/group.blood)) inheriting path prefixes, scoped middleware chains, and OpenAPI tags/security schemes.

#### Core Request/Response, Errors & Dependency Injection
- Value-returning `Response` builder ([`src/core/context.blood`](src/core/context.blood)) with `.json`, `.text`, `.html`, `.blob`, `.no_content`, `.redirect`, `.stream`, `.sse`, and chainable `.with_header`, `.with_added_header`, `.with_content_type`, `.with_cookie`, `.with_status`, plus zero-lock-in `.from_raw`/`.into_raw` access to `pkg/http`.
- `Context` request accessors (`method`, `path`, `param`, `query`, `queries`, `header`, `bearer`, `cookie`, `real_ip`, `body_bytes`, `set`/`get`), inline path parameter storage (0 heap allocations for 0..2 parameters), and thin SSE/WebSocket escape hatches over `pkg/http`.
- Structured `HttpError` + `IntoHttpError` trait ([`src/core/error.blood`](src/core/error.blood)) with `pulse.adapt` / `pulse.map_err` helpers, customizable global `ErrorHandler`, default JSON error envelope (`{"error":{"code","message","request_id"}}`), and strict debug-mode gating of server-only `internal` details.
- Dual-mode handler architecture ([`src/app.blood`](src/app.blood)): Mode A (`needs`-based DI via `pub shareable service pulse.Dispatch`) and Mode B (zero-boilerplate direct pure handlers) coexisting in the same `App`.

#### Unified Binder & Validation
- Unified request binder ([`src/binding/binder.blood`](src/binding/binder.blood)): `bind_json`, `bind_query`, `bind_form`, `bind_params`, `bind_headers`, and Content-Type-aware `bind` (`400` / `415`).
- Pluggable `Validate` trait (`ValidationError` -> `422 Unprocessable Entity` via `IntoHttpError`) plus `bind_*_and_validate` convenience methods.

#### Pre-Composed Middleware Pipeline & 9-Module Suite
- Pre-composed `Pre -> Router -> Global -> Group -> Route -> Handler -> ErrorHandler` pipeline ([`src/middleware/pipeline.blood`](src/middleware/pipeline.blood)) with stack-allocated unwind frames, `Config.default()`, and optional `skipper: Option<fn(Context) -> bool>`.
- All 9 v0.1 API middleware modules:
  1. `Pre`: `RemoveTrailingSlash`, `AddTrailingSlash`, rule-based `Rewrite` with optional redirect ([`src/middleware/rewrite.blood`](src/middleware/rewrite.blood))
  2. `RequestID`: sanitized incoming propagation or atomic sequence generation + response echo ([`src/middleware/request_id.blood`](src/middleware/request_id.blood))
  3. `Logger`: low-overhead structured `std.Log` emission + custom `on_log` callback ([`src/middleware/logger.blood`](src/middleware/logger.blood))
  4. `CORS`: exact/wildcard/subdomain/predicate origins, credentials safety, automatic `OPTIONS` preflight ([`src/middleware/cors.blood`](src/middleware/cors.blood))
  5. `BodyLimit`: `413 Payload Too Large` + `App.serve_options()` sync with `pkg/http`'s wire `max_body` ([`src/middleware/body_limit.blood`](src/middleware/body_limit.blood))
  6. `RateLimiter`: lock-free SipHash-1-3 atomic CAS token bucket returning `429` + `Retry-After` ([`src/middleware/rate_limit.blood`](src/middleware/rate_limit.blood))
  7. `Timeout`: preemptive deadline via `std.tasks.with_timeout` returning `504 Gateway Timeout` ([`src/middleware/timeout.blood`](src/middleware/timeout.blood))
  8. `Secure`: `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `CSP`, `HSTS` ([`src/middleware/secure.blood`](src/middleware/secure.blood))
  9. `BasicAuth` & `KeyAuth`: header/query/cookie lookup, constant-time `std.crypto.ct_eq`, `401` + `WWW-Authenticate` ([`src/middleware/auth.blood`](src/middleware/auth.blood))

#### Zero-Overhead Opt-In OpenAPI 3.1 & Swagger UI / Scalar
- Compile-time `@derive(pulse.ToSchema)` deriver ([`src/openapi/openapi.blood`](src/openapi/openapi.blood)) supporting nested structs, `Option<T>`, `Vec<T>`, `Map<str, T>`, unit and payload enums, default values, `priv` field omission, and `///` doc comments as JSON Schema `"description"`.
- Composable manual `Schema` builders (`Schema.string`, `Schema.integer`, `Schema.object_builder`, constraints, formats, unions).
- Off-hot-path `RouteDoc` metadata side table, automatic `:param`/`*` path parameter extraction, inherited group tags/security, `Bearer`/`ApiKey`/`Basic` security schemes, one-time pre-serialized `/openapi.json`, and Swagger UI 5 / Scalar HTML at `/docs`.

#### Server Lifecycle, Multi-Core Scaling & In-Memory Testing
- `App.start`, `App.start_with`, `App.start_port_with`, `App.start_on_signals` with graceful `SIGINT`/`SIGTERM` shutdown.
- `App.start_reuseport` for multi-process horizontal scaling via `SO_REUSEPORT`, and `PulseHandler` (`impl http.Handler`) for lock-free multi-core sharded serving via `http.listen_shards` + `http.serve_sharded_until`.
- First-class in-memory testing harness ([`src/testing/testing.blood`](src/testing/testing.blood)): `pulse.test_app` over `http.Call.Loopback` supporting `send`, `send_with_dispatch`, `send_with_log`, `send_full`, and fluent one-shot builders.
- Complete example REST API ([`examples/rest_api.blood`](examples/rest_api.blood)).

### Performance
- Verified against **Go `1.27.5` + Echo `v5.5.0`** on Apple M4 Pro (14-core ARM64):
  - **1.32×–2.18× faster** 40-route radix lookup (7.12–31.41 ns, 0 heap allocations).
  - **1.36× faster** bare JSON pipeline and **6.06× faster** `POST` JSON bind + validate.
  - **+37% to +64% higher HTTP/1.1 throughput** across single-core, 8-shard multi-core (up to **203.7k req/s**, **2.91 MiB RSS**), and 8-process `SO_REUSEPORT` (up to **178.2k req/s** at `c=512`/`c=1024`) with **4.3×–14.6× lower memory footprint** and a **1.1 MiB** release binary (vs 9.9 MiB).
  - Preserved `http.Request.rx` across `App.handle_request` so `pkg/http`'s `Reactor` maintains full HTTP/1.1 keep-alive without premature connection closes.

### Known Limitations
- Pre-alpha Blood `v0.0.23` compiler constraints and idiomatic workarounds are documented in [`docs/limitations.md`](docs/limitations.md).
