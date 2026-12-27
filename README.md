<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/banner-light.svg">
    <img alt="pulse — Ultra-fast HTTP framework for Blood" src="assets/banner-light.svg" width="540">
  </picture>
</p>

<p align="center">
  <a href="https://simonepelosi.github.io/pulse/"><img src="https://img.shields.io/badge/website-pulse-e11d48.svg" alt="Website"></a>
  <a href="https://github.com/simonepelosi/pulse/actions/workflows/ci.yml"><img src="https://github.com/simonepelosi/pulse/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/simonepelosi/pulse/actions/workflows/security.yml"><img src="https://github.com/simonepelosi/pulse/actions/workflows/security.yml/badge.svg" alt="Security"></a>
  <a href="https://github.com/simonepelosi/pulse/releases/tag/v0.2.0"><img src="https://img.shields.io/badge/release-v0.2.0-blue.svg" alt="Version"></a>
  <a href="https://github.com/anomalyco/blood"><img src="https://img.shields.io/badge/Blood-v0.0.25-crimson.svg" alt="Blood"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="License: MIT"></a>
  <a href="docs/rfc-001.md"><img src="https://img.shields.io/badge/std.Unsafe%20%2F%20FFI-zero-brightgreen.svg" alt="Zero Unsafe/FFI"></a>
  <a href="src/crypto/mldsa.blood"><img src="https://img.shields.io/badge/Post--Quantum-FIPS%20203%2F204%20Default-blueviolet.svg" alt="Post-Quantum Default"></a>
  <a href="scripts/coverage-gate.py"><img src="https://img.shields.io/badge/symbol%20coverage-100%25-brightgreen.svg" alt="100% Symbol Coverage"></a>
</p>

A minimal, ultra-low-overhead, **Post-Quantum-by-default** HTTP web framework built natively for the [Blood](https://github.com/anomalyco/blood) programming language.

`pulse` exceeds Go Echo `v5.5.0` in both features and performance while staying 100% Blood-native: **value-returning handlers**, **compile-time typed domain errors (`IntoHttpError`)**, **`needs`-based dependency injection**, **NIST FIPS 203 (`ML-KEM-768` / `X25519-MLKEM768`) & FIPS 204 (`ML-DSA-65`) Post-Quantum crypto by default**, **zero `std.Unsafe` / zero FFI**, **100.0% symbol & line coverage**, **first-class in-memory testing (`TestApp` & cookie-jar `TestSession`)**, and **zero-overhead opt-in OpenAPI 3.1 / Swagger UI & Scalar**.

> **Release `v0.2.0`:** Built and verified against **Blood `v0.0.25`** and official `pkg/http`. See [`docs/limitations.md`](docs/limitations.md) for documented compiler constraints and idiomatic workarounds.

---

## Architecture Highlights (RFC-001)

1. **Zero-Copy Hot Path, Maximum Performance:**
   - Per-method flat-pool POD radix trees (`Static > :param > *` + suffix params `/files/:name.json`) with parallel `edge_bytes`/`edge_nodes` tables, inline first-edge dispatch, bounded iterative backtracking, and single-walk `404`/`405` + `Allow`.
   - Compact 8-byte `@derive(Copy)` `MwSlot` + typed `MwStore` pools (zero per-request config cloning), single-pass `prescan_mw_headers`, LIFO collision-free header fusion, zero-copy `req.rx` swap-in/swap-out on zero-middleware Mode A `Dispatch`, and wire-level zero-`Context` `StaticAssetBundle` + `PreparedReply` fast paths on `PulseHandler`.
2. **Post-Quantum Cryptography by Default (Pure Blood, Zero FFI):**
   - **NIST FIPS 204 `ML-DSA-65`** is the default JWT signing/verification algorithm (`JwtConfig.default()`, `jwt_sign_pq`, JWKS `kty: "AKP"`), with Grover-safe **`HS512`** as the default symmetric HMAC.
   - **NIST FIPS 203 `ML-KEM-768`** & IETF **Hybrid `X25519-MLKEM768`** power asymmetric PQ sealed envelopes (`pq_seal_envelope`/`pq_open_envelope`) and PQ sealed cookies (`with_pq_sealed_cookie`/`pq_sealed_cookie`).
   - **256-bit Grover-safe symmetric defaults** everywhere: **AES-256-GCM (32-byte key required)** for encrypted cookies/sessions, **HMAC-SHA-512** for signed cookies, and **256-bit** CSPRNG session IDs & SHA3-256 CSRF tokens.
   - *Transport note (`pkg/tls v0.0.25`):* 256-bit TLS 1.3 cipher suites (`AES-256-GCM-SHA384`, `ChaCha20-Poly1305`) are active; hybrid TLS KEX `X25519MLKEM768 (0x11ec)` is pending upstream `pkg/tls` (tracked via `pulse.pulse_pq_status()`).
3. **Value-Returning Handlers & Typed Domain Errors (`IntoHttpError`):**
   - Handlers return `Response` (failing with typed domain enums or `HttpError`), preventing double-writes or forgotten responses and hiding `internal` diagnostics unless `app.set_debug(true)`.
4. **Simple Composable Middleware + `needs` DI (`pulse.Dispatch`):**
   - Real application dependencies (`UserRepo`, `SessionStore`, `RateLimitStore`, `CacheStore`, `HealthCheck`, `Renderer`, `LiveStream`) flow through Blood `service` + `layer`.
5. **100% Pure Safe Blood — Zero `std.Unsafe`, Zero FFI, Zero Traps, 100.0% Coverage:**
   - Every production `.blood` file is verified free of `std.Unsafe`, FFI, and trap primitives, and gated on **100.0% symbol & line coverage** (`1,142/1,142` symbols, `0` dead private defs, `0` lint findings) across `dev`, `--release`, `--guard`, `--asan`, and `--ubsan`.

---

## Quickstart

### 0. Install (`package.blood`)

Add `pulse` (and official `pkg/http`) in one command with `blood pkg`:

```bash
blood new my_api && cd my_api
blood pkg add http
blood pkg add github:simonepelosi/pulse@v0.2.0
blood pkg lock
```

Or declare it directly in `package.blood`:

```blood
Package {
    name: "my_api"
    entry: "my_api.main"
    deps: [
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep {
            name: "pulse"
            source: .Git { url: "https://github.com/simonepelosi/pulse.git", tag: "v0.2.0" }
            caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler]
        }
    ]
    grants: [
        Grant { via: ["http", "schedule"], caps: [.Clock] }
        Grant { via: ["http", "tls"], caps: [.Fs] }
        Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
```

Want a 50-line starting point? Copy [`examples/hello.blood`](examples/hello.blood) or build a container image directly with [`Dockerfile`](Dockerfile).

### 1. Value-Returning Handlers, Compile-Time Validation, OpenAPI 3.1 Constraints & PQ JWT

```blood
namespace myapi

/// Payload validated AND documented at compile time with zero runtime reflection!
@derive(std.Json, pulse.Validate, pulse.ToSchema)
pub struct CreateTask {
    /// Short task title (3..120 chars)
    @pulse.Validate(non_empty, min_len: 3, max_len: 120)
    @pulse.ToSchema(min_len: 3, max_len: 120, example: "Ship pulse v0.2")
    pub title: str
    /// Priority from 1 (low) to 5 (high)
    @pulse.Validate(min: 1, max: 5)
    @pulse.ToSchema(min: 1, max: 5)
    pub priority: u8 = 3u8
}

@derive(std.Json, pulse.ToSchema)
pub struct TaskOut {
    pub id: u64
    pub title: str
    pub priority: u8
}

priv fn create_task(move c: pulse.Context) -> Result<pulse.Response, pulse.HttpError> {
    let input = match try c.bind_json_and_validate<CreateTask>() {
        .Ok(v) => v,
        .Err(e) => return .Err(move e),
    }
    .Ok(c.json(201u16, TaskOut { id: 1u64, title: input.title, priority: input.priority }))
}

pub fn build_app(pq_jwt_pk: [u8]) -> pulse.App fails { pulse.RouteError } {
    let app = pulse.new()
    app.pre_remove_trailing_slash()
    let _ = app.use_request_id()
    let _ = app.use_trace()
    let _ = app.use_logger()
    let _ = app.use_metrics()
    let _ = app.use_secure()
    let _ = app.use_cors()

    let _ = app.mount_health("/healthz", "/readyz")?
    app.mount_metrics("/metrics")?

    let ids = app.group("/api/v1") { mut api =>
        api.use_jwt(pulse.JwtConfig.mldsa65(pq_jwt_pk)) // Post-Quantum FIPS 204 default!
        api.group("/tasks") { mut tasks =>
            tasks.tag("Tasks")
            let _ = tasks.post("", create_task)
            tasks.name_last("tasks.create")
        }
    }?

    app.doc(
        ids[0],
        pulse.RouteDoc.new()
            .summary("Create a task")
            .request_body<CreateTask>("New task payload")
            .response<TaskOut>(201u16, "Created"),
    )

    // Pre-serializes OpenAPI 3.1.0 JSON once; zero hot-path overhead on API routes
    app.mount_openapi(pulse.OpenApiConfig {
        title: "Tasks API",
        version: "0.2.0",
        spec_path: "/openapi.json",
        docs_path: "/docs",
        ui: pulse.DocsUi.Swagger, // or pulse.DocsUi.Scalar
    })?

    app
}
```

### 2. First-Class In-Memory Testing (`TestApp` & Stateful Cookie-Jar `TestSession`)

```blood
test "POST /api/v1/tasks authenticates with PQ ML-DSA-65 JWT, validates, and returns 201" {
    let (pk, sk) = pulse.mldsa65_keygen_deterministic([0x42u8; 32])
    let token = pulse.jwt_sign_pq(sk.view_of(), "{\"sub\":\"alice\"}")?
    let client = pulse.test_app(build_app(pk.view_of())?)

    let bad = client.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .bearer(token)
            .json(CreateTask { title: "x", priority: 9u8 }),
    )?
    assert bad.status() == 422u16

    let ok = client.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .bearer(token)
            .json(CreateTask { title: "Ship pulse v0.2", priority: 5u8 }),
    )?
    assert ok.status() == 201u16
    assert ok.json<TaskOut>()?.title == "Ship pulse v0.2"
}
```

For a complete end-to-end example combining **`needs { TaskRepo }` DI**, **`std.sync.Mutex`**, **typed domain `IntoHttpError`**, **nested groups**, **scoped `KeyAuth`**, **`Validate`**, **reverse routing**, and **Swagger UI**, see [`examples/rest_api.blood`](examples/rest_api.blood).

---

## Feature Suite

| Area | Capabilities |
| :--- | :--- |
| **Post-Quantum Crypto (Default)** ([`src/crypto/mlkem.blood`](src/crypto/mlkem.blood), [`src/crypto/mldsa.blood`](src/crypto/mldsa.blood)) | Pure-Blood **NIST FIPS 203 `ML-KEM-768`**, **Hybrid `X25519-MLKEM768`**, **PQ Sealed Envelopes (`pq_seal_envelope`/`pq_open_envelope`)**, **NIST FIPS 204 `ML-DSA-65`**, **`CryptoPolicy.PostQuantum`** default, `pulse_pq_status()`, 256-bit AES-256-GCM / HMAC-SHA-512 / SHA3-256 defaults |
| **Router & Subdomains** ([`src/routing/router.blood`](src/routing/router.blood), [`src/routing/host_router.blood`](src/routing/host_router.blood)) | Per-method flat-pool POD radix trees (`GET..OPTIONS`, `ANY`, `MATCH`), `Static > :param > *` + **suffix params** (`/files/:name.json`), automatic `404`/`405` + `Allow`, **auto-`HEAD`**, custom `404`/`405`, **`HostRouter`** virtual hosts, `.name_route`, `app.reverse`, `app.routes`, `app.format_routes` / `app.print_routes` |
| **Groups** ([`src/routing/group.blood`](src/routing/group.blood)) | Arbitrarily nestable `app.group("/api/v1")`, **inline scoped middleware helpers** (`g.use_jwt`, `g.use_cors`, `g.use_rate_limit`, `g.use_response_cache`, `g.use_trace`, `g.use_metrics`, …), group-scoped CORS `OPTIONS` preflight, inherited OpenAPI `.tag` & `.security` |
| **Context, Cookies, Sessions, Multipart & HTML** ([`src/core/context.blood`](src/core/context.blood), [`src/core/cookies.blood`](src/core/cookies.blood), [`src/middleware/session.blood`](src/middleware/session.blood), [`src/core/multipart.blood`](src/core/multipart.blood), [`src/core/html.blood`](src/core/html.blood)) | `param_as<T>`, `query_as<T>`, `query_or`, `query_all`, `headers_all`, `host`, `scheme`, `is_tls`, `is_ajax`, RFC 9110 `accepts`, **spoof-proof `TrustedProxyConfig`**, **HMAC-SHA-512 signed**, **AES-256-GCM encrypted**, and **PQ `X25519-MLKEM768` sealed cookies**, **stateless & stateful `SessionStore` (`MemorySessionStore`, flashes, ID rotation)**, RFC 7578 `multipart/form-data`, **native Blood `html` adapter (`c.html_doc`, `c.html_render`, `html_page_document`)**, `Renderer` service |
| **Errors & Validation** ([`src/core/error.blood`](src/core/error.blood), [`src/binding/binder.blood`](src/binding/binder.blood), [`src/binding/validate.blood`](src/binding/validate.blood)) | Typed domain `IntoHttpError`, structured `error.fields[]`, **RFC 9457 `ProblemDetails`**, unified binder (`bind_json`, `bind_query`, `bind_form`, `bind_params`, `bind_headers`, `bind`), **compile-time `@derive(pulse.Validate)`** (`non_empty`, `min_len`, `max_len`, `min`, `max`, `email`, `url`, `ascii`, `one_of`, `skip`) + nested dotted paths |
| **Middleware Suite (23+ Built-Ins)** ([`src/middleware/`](src/middleware/)) | Zero-copy `MwSlot`/`MwStore` + `prescan_mw_headers` + LIFO header fusion across `Pre -> Router -> Global -> Group -> Route -> Handler -> ErrorHandler`: `RemoveTrailingSlash`/`AddTrailingSlash`/`Rewrite`/`CleanPath`/`MethodOverride`, `RequestID`, `Logger` (with `trace_id`), **W3C `Trace`** (`traceparent`/`tracestate`), `CORS`, `BodyLimit`, **`RateLimiter`** (`X-RateLimit-Reset` + pluggable **`RateLimitStore`**), **`ResponseCache`** (bounded atomic circular-slab + **`CacheStore`**), `Timeout` (preemptive), `Secure`, `BasicAuth`, `KeyAuth`, **`JWT` (`ML-DSA-65` PQ default, `HS512`/`HS384`/`HS256`, `EdDSA`, `ES256`, `kid` rotation & JWKS `oct`/`OKP`/`EC`/`AKP`)**, `CSRF` (256-bit SHA3-256), `Compress`/`Decompress`, `ETag`, `HTTPSRedirect`/`WWWRedirect`/`NonWWWRedirect`, `BodyDump`, `ConcurrencyLimit`, **per-route Prometheus `Metrics`** |
| **Static Files, Health, Real-Time & Proxy** ([`src/server/static.blood`](src/server/static.blood), [`src/server/health.blood`](src/server/health.blood), [`src/server/realtime.blood`](src/server/realtime.blood), [`src/server/proxy.blood`](src/server/proxy.blood)) | Filesystem static serving + **zero-syscall pre-compressed `StaticAssetBundle`** with **RFC 9110 `Range` (`206 Partial Content` / `416`)**, **Kubernetes `/healthz` & `/readyz` probes with atomic drain awareness (`HealthState`, `HealthCheck`)**, **`SseBroker`** (`Last-Event-ID` replay) & **`WsHub`** (RFC 6455 room broadcast), weighted round-robin **`ReverseProxy`** |
| **OpenAPI 3.1 & Docs** ([`src/openapi/openapi.blood`](src/openapi/openapi.blood)) | Compile-time **`@derive(pulse.ToSchema)` with `@pulse.ToSchema(...)` JSON Schema 2020-12 constraints** (`min_len`, `max_len`, `min`, `max`, `format`, `example`, `one_of`, `deprecated`), **`components.schemas` + `$ref`**, `multipart/form-data`, `auto_error_responses`, pre-baked `http.PreparedReply` `/openapi.json` & Swagger UI / Scalar `/docs` |
| **Production Servers & Testing** ([`src/app.blood`](src/app.blood), [`src/server/handler.blood`](src/server/handler.blood), [`src/server/server.blood`](src/server/server.blood), [`src/testing/testing.blood`](src/testing/testing.blood)) | IPv4/IPv6, **TLS 1.3** (`start_tls`), **Unix sockets** (`start_unix`), **`ServerLifecycle` hooks**, **`PulseExchange` + `LiveStream`**, `SO_REUSEPORT`, multi-core **`start_sharded_until`**, in-memory **`TestApp`** & automatic cookie-jar **`TestSession`** |

---

## Benchmarks (`pulse v0.2.0` vs Go `1.27.5` + Echo `v5.5.0`)

All benchmarks were measured on **Apple M4 Pro (14-core ARM64, macOS)** using identical **40-route GitHub-like API topologies**, identical JSON payloads, and identical middleware stacks (`RequestID + Secure + CORS`).

- **Toolchains:** `blood 0.0.23` (`-O3`, `--release --opt 3 --lto thin`) vs **`go 1.27.5`** + **`github.com/labstack/echo/v5 v5.5.0`**
- **Release server binary size:** `pulse` **2.0 MiB** vs Echo v5 **9.9 MiB** (**4.95× smaller**)

### 1. Router Microbenchmarks (40 Routes, Single-Core)

| Route Case | `pulse v0.2.0` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Speedup (`pulse`) |
| :--- | ---: | ---: | ---: |
| **Wildcard** (`/static/...`) | **8.11 ns** (0 alloc) | 14.40 ns (0 alloc) | **1.78× faster** |
| **Param1** (`/api/v1/users/42`) | **14.56 ns** (0 alloc) | 25.69 ns (0 alloc) | **1.76× faster** |
| **Static** (`/api/v1/users/admin/dashboard`) | **16.55 ns** (0 alloc) | 30.60 ns (0 alloc) | **1.85× faster** |
| **Backtrack** (`/api/v1/users/admin/posts/99`) | **25.54 ns** (0 alloc) | 47.18 ns (0 alloc) | **1.85× faster** |
| **Param3** (`/api/v1/repos/:o/:r/issues/:n/comments`) | **25.64 ns** (0 alloc) | 53.88 ns (0 alloc) | **2.10× faster** |
| **405 Method Not Allowed** (with `Allow`) | **30.62 ns** (0 alloc) | 69.04 ns (16 B / 1 alloc) | **2.25× faster** |
| **404 Not Found** | **42.42 ns** (0 alloc) | 45.63 ns (0 alloc) | **1.08× faster** |

### 2. Pipeline & JSON Roundtrip Microbenchmarks (vs Raw `pkg/http` & Echo `v5.5.0`)

| Workload (40-route app) | `pulse v0.2.0` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Speedup (`pulse`) |
| :--- | ---: | ---: | ---: |
| **Raw `pkg/http` baseline** (wire parse + JSON) | **103.5 ns** (2.2 MiB RSS) | — | Direct `pkg/http` floor |
| **POST JSON bind + Validate + JSON** (`/api/v1/echo`) | **155.3 ns** (2.6 MiB RSS) | 1,251 ns (5,668 B / 17 allocs) | **8.06× faster** |
| **`pulse` bare JSON** (`GET /api/v1/users/42`) | **185.8 ns** (2.6 MiB RSS) | 303.8 ns (120 B / 4 allocs) | **1.64× faster** |
| **Pre-cached OpenAPI** (`GET /openapi.json`) | **216.5 ns** (2.6 MiB RSS) | 152.2 ns (32 B / 2 allocs) | O(1) cached (+ zero-alloc `PreparedReply` on wire) |
| **MW stack** (`RequestID + Secure + CORS`) | **505.5 ns** (2.7 MiB RSS) | 737.7 ns (264 B / 12 allocs) | **1.46× faster** (down from 996 ns in v0.1!) |
| **MW stack + RateLimiter** (`+ X-RateLimit-Reset`) | **715.1 ns** (2.8 MiB RSS) | 1,031 ns (361 B / 18 allocs) | **1.44× faster** (down from 1,206 ns in v0.1!) |

### 3. Post-Quantum Cryptography & JWT Benchmarks (Pure Blood `-O3`, Zero FFI, Zero Unsafe)

| Operation / Algorithm | Security Level | Median Latency | Throughput / Core | Peak RSS |
| :--- | :--- | ---: | ---: | ---: |
| **JWT Sign — `ML-DSA-65` (PQ Default)** | NIST Cat. 3 (FIPS 204) | **130.4 µs** | ~7,670 ops/s | 2.3 MiB |
| **JWT Verify — `ML-DSA-65` (PQ Default)** | NIST Cat. 3 (FIPS 204) | **55.3 µs** | ~18,090 ops/s | 2.5 MiB |
| **Full HTTP + `use_jwt` (`ML-DSA-65`)** | NIST Cat. 3 (FIPS 204) | **56.3 µs** | ~17,775 req/s | 2.7 MiB |
| **JWT Sign — `HS512` (PQ Symmetric Default)** | 256-bit Grover-safe | **460.3 ns** | ~2.17M ops/s | 2.1 MiB |
| **JWT Verify — `HS512` (PQ Symmetric Default)** | 256-bit Grover-safe | **700.3 ns** | ~1.43M ops/s | 2.3 MiB |
| **Full HTTP + `use_jwt` (`HS512`)** | 256-bit Grover-safe | **1.13 µs** | ~888k req/s | 2.6 MiB |
| *JWT Sign / Verify — `EdDSA` (Ed25519)* | Classical 128-bit | 8.29 µs / 15.53 µs | ~121k / ~64k ops/s | 2.5 MiB |
| *JWT Sign / Verify — `ES256` (ECDSA P-256)* | Classical 128-bit | 18.01 µs / 28.91 µs | ~55.5k / ~34.6k ops/s | 2.5 MiB |
| *JWT Sign / Verify — `HS256`* | Classical 128-bit | 204.4 ns / 431.5 ns | ~4.89M / ~2.32M ops/s | 2.3 MiB |
| **`ML-DSA-65` KeyGen** (FIPS 204) | NIST Cat. 3 PQ | **55.8 µs** | ~17,910 ops/s | 2.1 MiB |
| **`ML-KEM-768` KeyGen / Encaps / Decaps** (FIPS 203) | NIST Cat. 3 PQ | **16.3 / 19.7 / 25.2 µs** | ~61k / ~51k / ~40k ops/s | 2.0–2.1 MiB |
| **Hybrid `X25519-MLKEM768` Encaps / Decaps** | NIST Cat. 3 Hybrid PQ | **40.7 / 45.9 µs** | ~24.6k / ~21.8k ops/s | 2.2 MiB |

> **Highlight:** Verifying a full NIST FIPS 204 **`ML-DSA-65`** Post-Quantum JWT inside a live HTTP middleware pipeline takes just **56.3 µs** in 100% pure safe Blood (**only 1.91×** classical ECDSA P-256 verification and **zero C/FFI dependencies**), scaling to **~240k+ req/s** across 14 cores in under **3 MiB RSS**!

### 4. Real HTTP/1.1 Keep-Alive Load Benchmarks — Single-Core, Multi-Core & Multi-Process

Measured over real loopback TCP sockets (`ulimit -n 8192`, zero-alloc HTTP/1.1 keep-alive load generator, 3s sustained windows after 500ms warmup):

#### Suite A — Single-Core (`1` Reactor `pulse` vs `GOMAXPROCS=1` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo `v5.5.0` p99 | Echo RSS | Throughput / RAM |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=64` | **171,212** | **0.73 ms** | **3.17 MiB** | 125,147 | 0.95 ms | 16.39 MiB | **+37% / 5.2× less RAM** |
| `GET /users/:id` (bare) | `c=256` | **172,725** | **1.62 ms** | **3.31 MiB** | 121,941 | 3.10 ms | 20.09 MiB | **+42% / 6.1× less RAM** |
| `POST /echo` (bind+val) | `c=64` | **171,479** | **0.72 ms** | **3.33 MiB** | 118,124 | 1.05 ms | 20.20 MiB | **+45% / 6.1× less RAM** |
| `GET /openapi.json` | `c=64` | **164,989** | **0.77 ms** | **3.34 MiB** | 125,891 | 0.98 ms | 20.25 MiB | **+31% / 6.1× less RAM** |
| `GET /users/:id` (MW) | `c=64` | **166,670** | **0.76 ms** | **3.23 MiB** | 114,613 | 1.07 ms | 16.48 MiB | **+45% / 5.1× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **168,176** | **1.68 ms** | **3.45 MiB** | 110,494 | 3.40 ms | 20.64 MiB | **+52% / 6.0× less RAM** |

#### Suite B — Multi-Core Single-Process High Concurrency (`8` Shards `pulse` vs `GOMAXPROCS=8` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo `v5.5.0` p99 | Echo RSS | Throughput / RAM |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=256` | **177,273** | **1.57 ms** | **5.14 MiB** | 147,769 | 3.35 ms | 26.39 MiB | **+20% / 5.1× less RAM** |
| `GET /users/:id` (bare) | `c=512` | **177,727** (`0 err`) | **3.20 ms** | **5.33 MiB** | 149,666 (`26 err`) | 5.13 ms | 33.88 MiB | **+19% / 6.4× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **179,492** (`0 err`) | **6.16 ms** | **5.55 MiB** | 149,105 (`77 err`) | 9.28 ms | 47.42 MiB | **+20% / 8.5× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **177,655** | **1.61 ms** | **5.56 MiB** | 147,878 | 3.50 ms | 47.66 MiB | **+20% / 8.6× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **171,809** | **1.62 ms** | **5.41 MiB** | 147,884 | 3.56 ms | 26.55 MiB | **+16% / 4.9× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **172,618** (`0 err`) | **3.41 ms** | **5.66 MiB** | 148,426 (`7 err`) | 5.93 ms | 34.05 MiB | **+16% / 6.0× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **174,853** (`0 err`) | **6.15 ms** | **6.05 MiB** | 147,333 (`126 err`) | 8.55 ms | 45.44 MiB | **+19% / 7.5× less RAM** |

#### Suite C — Multi-Process `SO_REUSEPORT` High Concurrency (`8` Independent OS Processes Each)

| Scenario | Concurrency | `pulse` (8 proc) req/s | `pulse` p99 | `pulse` Total RSS | Echo `v5.5.0` (8 proc) req/s | Echo p99 | Echo Total RSS | Throughput / RAM |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=256` | **173,679** | **1.61 ms** | **22.80 MiB** | 121,292 | 3.16 ms | 89.30 MiB | **+43% / 3.9× less RAM** |
| `GET /users/:id` (bare) | `c=512` | **173,016** | **3.17 ms** | **22.97 MiB** | 119,489 | 5.96 ms | 97.12 MiB | **+45% / 4.2× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **172,100** | **6.23 ms** | **23.17 MiB** | 116,485 | 11.65 ms | 112.47 MiB | **+48% / 4.9× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **172,828** | **1.62 ms** | **23.19 MiB** | 112,737 | 3.48 ms | 112.53 MiB | **+53% / 4.9× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **167,835** | **1.69 ms** | **23.03 MiB** | 110,295 | 3.48 ms | 89.53 MiB | **+52% / 3.9× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **168,143** | **3.28 ms** | **23.31 MiB** | 108,893 | 6.50 ms | 97.39 MiB | **+54% / 4.2× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **168,581** | **6.28 ms** | **23.67 MiB** | 107,572 (`160 err`) | 10.59 ms | 107.80 MiB | **+57% / 4.6× less RAM** |

> *Note:* In Suites B & C, both the 8-core server and the high-concurrency load generator share the same host loopback interface, so the ~179k req/s ceiling reflects combined server + kernel + client saturation on one machine; both frameworks are measured identically under the same load generator.

### Verification

```bash
# Typecheck, run full test suite (85 tests, 100.0% symbol coverage), and verify 0 lint findings
blood check && blood test && blood lint && python3 scripts/coverage-gate.py --min-symbol-coverage 100.0
```

---

## Documentation

| Document | Contents |
| :--- | :--- |
| [**Developer Guide (`docs/guide.md`)**](docs/guide.md) | Complete step-by-step manual: routing, groups, Post-Quantum JWT/cookies, `Context`/`Response`, `IntoHttpError`, `needs` DI, binder/validation, middleware suite, OpenAPI 3.1/Swagger, SSE/WS, testing & deployment |
| [**Architecture Deep-Dive (`docs/architecture.md`)**](docs/architecture.md) | Flat radix tree internals, zero-copy `MwSlot`/`MwStore` pipeline, LIFO header fusion, atomic circular-slab cache, pure-Blood FIPS 203/204 PQ crypto, `pkg/http` keep-alive contract & multi-core scaling |
| [**RFC-001 (`docs/rfc-001.md`)**](docs/rfc-001.md) | Architectural vision, 5 non-negotiable pillars & module layout |
| [**Known Limitations (`docs/limitations.md`)**](docs/limitations.md) | Blood `v0.0.25` pre-alpha constraints & idiomatic workarounds |
| [**Minimal Starter (`examples/hello.blood`)**](examples/hello.blood) | 50-line Hello World + typed JSON param + Kubernetes `/healthz`/`/readyz` + `TestApp` test |
| [**REST API Example (`examples/rest_api.blood`)**](examples/rest_api.blood) | Full CRUD Tasks REST API (`needs` DI + `std.sync.Mutex` + `Validate` + `KeyAuth` + Swagger UI + Loopback tests) |
| [**Self-Hosted Website (`examples/site.blood`)**](examples/site.blood) | Official `pulse` GitHub Pages site generated by `pulse` itself (`html.Buffer`, OpenAPI 3.1, Swagger UI & JSON APIs) |
| [**Container Build (`Dockerfile`)**](Dockerfile) | Reproducible multi-stage Blood `v0.0.25` release build into a minimal non-root `debian:bookworm-slim` image |
| [**LLM Context (`llms.txt`)**](llms.txt) | Concise AI-ready index of `pulse` APIs, Post-Quantum defaults, module layout, and docs |
| [**AI Agent Skill (`skills/pulse/SKILL.md`)**](skills/pulse/SKILL.md) | Hallucination-proof coding skill for AI agents authoring `pulse` services in Blood `v0.0.25` |
| [**Changelog (`CHANGELOG.md`)**](CHANGELOG.md) | Release notes for `v0.2.0` & `v0.1.0-alpha.1` |
| [**Contributing (`CONTRIBUTING.md`)**](CONTRIBUTING.md) | Verification gates, coding conventions & commit guidelines |

---

## License

Released under the [MIT License](LICENSE). Copyright © 2026 Simone Pelosi.
