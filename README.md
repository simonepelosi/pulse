<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/banner-light.svg">
    <img alt="pulse — Ultra-fast HTTP framework for Blood" src="assets/banner-light.svg" width="540">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/simonepelosi/pulse/actions/workflows/ci.yml"><img src="https://github.com/simonepelosi/pulse/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/simonepelosi/pulse/actions/workflows/security.yml"><img src="https://github.com/simonepelosi/pulse/actions/workflows/security.yml/badge.svg" alt="Security"></a>
  <a href="https://github.com/simonepelosi/pulse/releases/tag/v0.1.0-alpha.1"><img src="https://img.shields.io/badge/release-v0.1.0--alpha.1-blue.svg" alt="Version"></a>
  <a href="https://github.com/anomalyco/blood"><img src="https://img.shields.io/badge/Blood-v0.0.23-crimson.svg" alt="Blood"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="License: MIT"></a>
  <a href="docs/rfc-001.md"><img src="https://img.shields.io/badge/std.Unsafe%20%2F%20FFI-zero-brightgreen.svg" alt="Zero Unsafe/FFI"></a>
</p>

A minimal, ultra-low-overhead, high-performance HTTP web framework built natively for the [Blood](https://github.com/anomalyco/blood) programming language.

`pulse` combines clean, minimal developer ergonomics with Blood-native design: **value-returning handlers**, **compile-time typed domain errors (`IntoHttpError`)**, **`needs`-based dependency injection**, **zero `std.Unsafe` / zero FFI** in the core, **first-class in-memory testing over `http.Call.Loopback`**, and **zero-overhead opt-in OpenAPI 3.1 / Swagger UI & Scalar**.

> **Pre-Alpha Notice (`v0.1.0-alpha.1`):** Built and verified against **Blood `v0.0.23` (`#d1b78d0b`)** and official `pkg/http`. Blood is a fast-moving pre-alpha language; see [`docs/limitations.md`](docs/limitations.md) for documented compiler constraints and idiomatic workarounds.

---

## Architecture Highlights (RFC-001)

1. **Minimal Core, Maximum Performance:**
   - Separate compact flat-array radix trees per HTTP method (`Static > :param > *`) with inline first-edge dispatch, SIMD slice/byte scanning, bounded iterative backtracking, and a shadow allow-mask tree for single-walk exact `404` vs `405` + `Allow` headers.
   - **Zero heap allocations / zero buffer copies** on router lookup (`lookup_into`), inline path parameter names in `Context` (0 heap allocs for 0..2 params), stack-allocated middleware unwind arrays, and **pre-composed per-route middleware chains** (`Global -> Group -> Route`).
2. **Value-Returning Handlers (Profile 1B):**
   - Handlers take `Context` and return `Response` (failing with typed errors via `fails`), preventing double-writes or forgotten responses while aligning with Blood's affine/linear ownership model.
3. **Typed Domain Errors via `IntoHttpError` (Profile 2B):**
   - Domain enums (`TaskError.NotFound`, `ValidationError`, etc.) implement `pulse.IntoHttpError` and automatically render as structured JSON (`{"error":{"code":"...","message":"...","request_id":"..."}}`). Server-only `internal` details are **never** leaked unless `app.set_debug(true)` is explicitly enabled.
4. **Simple Composable Middleware + `needs` DI (Profile 3A):**
   - Real application dependencies (`TaskRepo`, databases, clocks) flow through Blood `service` + `layer` (`pulse.Dispatch` + `needs { ... }`), not untyped context maps.
   - All 9 built-in middleware modules support `Config.default()` and a `skipper: Option<fn(Context) -> bool>`.
5. **Thin & Total Over `pkg/http` — Zero Traps, Zero `Unsafe`, Opt-In OpenAPI 3.1 (Profile 4B):**
   - Strictly built over Blood's official `pkg/http` (HTTP/1.1, SSE, WebSocket, `http.Call.Loopback`, multi-core `http.serve_sharded_until`, and multi-process `SO_REUSEPORT`). Zero `std.Unsafe` and zero `allow_ffi`.
   - No fake `Recover` middleware: all routing, percent-decoding, UTF-8 handling, header/query/form/JSON binding, and middleware logic are total and panic-free against hostile network inputs.

---

## Quickstart

### 1. Value-Returning Handlers, Validation, OpenAPI 3.1 & Swagger UI

```blood
namespace myapi

/// Payload for creating a task — validated at compile time with zero runtime reflection!
@derive(std.Json, pulse.Validate, pulse.ToSchema)
pub struct CreateTask {
    /// Short task title (3..120 chars)
    @pulse.Validate(non_empty, min_len: 3, max_len: 120)
    pub title: str
    /// Priority from 1 (low) to 5 (high)
    @pulse.Validate(min: 1, max: 5)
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

pub fn build_app() -> pulse.App fails { pulse.RouteError } {
    let app = pulse.new()
    app.pre_remove_trailing_slash()
    let _ = app.use_request_id()
    let _ = app.use_logger()
    let _ = app.use_secure()
    let _ = app.use_cors()

    let ids = app.group("/api/v1") { mut api =>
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
        version: "0.1.0",
        spec_path: "/openapi.json",
        docs_path: "/docs",
        ui: pulse.DocsUi.Swagger, // or pulse.DocsUi.Scalar
    })?

    app
}
```

### 2. First-Class In-Memory Testing (`http.Call.Loopback`)

```blood
test "POST /api/v1/tasks validates and returns 201 + OpenAPI docs" {
    let client = pulse.test_app(build_app()?)

    let bad = client.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .json(CreateTask { title: "x", priority: 9u8 }),
    )?
    assert bad.status() == 422u16

    let ok = client.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .json(CreateTask { title: "Ship pulse v0.1", priority: 5u8 }),
    )?
    assert ok.status() == 201u16
    assert ok.json<TaskOut>()?.title == "Ship pulse v0.1"

    let docs = client.send(pulse.TestRequest.get("/docs"))?
    assert docs.status() == 200u16
    assert docs.text()?.contains("SwaggerUIBundle")
}
```

For a complete end-to-end example combining **`needs { TaskRepo }` DI**, **`std.sync.Mutex`**, **typed domain `IntoHttpError`**, **nested groups**, **scoped `KeyAuth`**, **`Validate`**, **reverse routing**, and **Swagger UI**, see [`examples/rest_api.blood`](examples/rest_api.blood).

---

## Feature Suite

| Area | Capabilities |
| :--- | :--- |
| **Router & Subdomains** ([`router.blood`](router.blood), [`host_router.blood`](host_router.blood)) | Per-method flat-pool POD radix trees (`GET..OPTIONS`, `ANY`, `MATCH`), `Static > :param > *` plus **suffix params** (`/files/:name.json`), automatic `404` vs `405` + `Allow`, **auto-`HEAD`**, custom `404`/`405` handlers, **subdomain/virtual-host `HostRouter`**, `.name(...)`, `app.reverse(...)`, `app.routes()`, 0-alloc `lookup_into` |
| **Groups** ([`group.blood`](group.blood), [`lib.blood`](lib.blood)) | Arbitrarily nestable `app.group("/api/v1")`, scoped middleware inheritance (including group-scoped CORS `OPTIONS` preflight), inherited OpenAPI `.tag(...)` & `.security(...)` |
| **Context, Cookies & Multipart** ([`context.blood`](context.blood), [`cookies.blood`](cookies.blood), [`multipart.blood`](multipart.blood)) | `param_as<T>`, `query_as<T>`, `query_or`, `query_all`, `headers_all`, `host`, `scheme`, `is_tls`, `is_ajax`, RFC 9110 `accepts`, **trusted proxy hop/CIDR-safe `real_ip`** (`TrustedProxyConfig`), **signed (HMAC-SHA256) & encrypted (AES-GCM) cookies**, total RFC 7578 **`multipart/form-data`** parser, `json`/`json_raw`/`json_pretty`/`attachment`/`inline_file`/`render` (`Renderer` service)/`stream`/`file` |
| **Errors & Validation** ([`error.blood`](error.blood), [`binder.blood`](binder.blood), [`validate_derive.blood`](validate_derive.blood)) | Typed domain `IntoHttpError`, structured `error.fields[]`, opt-in **RFC 9457 `ProblemDetails`**, unified binder (`bind_json`, `bind_query`, `bind_form`, `bind_params`, `bind_headers`, `bind`), **compile-time `@derive(pulse.Validate)`** with `@pulse.Validate(...)` field rules (`non_empty`, `min_len`, `max_len`, `min`, `max`, `email`, `url`, `ascii`, `one_of`, `skip`) + nested dotted paths (`address.city`, `items[0].name`) + combinators |
| **Middleware Suite (20+ Built-Ins)** ([`middleware/`](middleware/)) | Pre-compiled static header fast paths (`CompiledMiddleware`) across `Pre -> Router -> Global -> Group -> Route -> Handler -> ErrorHandler`: `RemoveTrailingSlash`/`AddTrailingSlash`/`Rewrite`/`CleanPath`/`MethodOverride`, `RequestID` (zero-alloc SSO), `Logger`, `CORS`, `BodyLimit`, `RateLimiter` (lock-free power-of-2 SipHash CAS), `Timeout` (preemptive), `Secure`, `BasicAuth` & `KeyAuth`, **`JWT` (HS256/384/512 + EdDSA/Ed25519)**, **`CSRF`** (`Sec-Fetch-Site` + double-submit), **`Compress` (zstd/gzip/deflate) & `Decompress`** (zip-bomb safe), **`ETag` (BLAKE2s + 304)**, **`HTTPSRedirect`/`WWWRedirect`/`NonWWWRedirect`**, **`BodyDump`**, **`ConcurrencyLimit`** (lock-free 503), **Prometheus `Metrics`** |
| **Static Files & Reverse Proxy** ([`static.blood`](static.blood), [`proxy.blood`](proxy.blood)) | Filesystem static directory serving (`serve_static_dir`, `c.file`, SPA fallback), **zero-syscall pre-compressed in-memory `StaticAssetBundle`** (`zstd`/`gzip` + BLAKE2s ETag + `304`), and weighted round-robin **`ReverseProxy`** (`http.Call` forwarding + `http.Outcome.Pipe` zero-copy splicing) |
| **OpenAPI 3.1 & Docs** ([`openapi.blood`](openapi.blood)) | Compile-time `@derive(pulse.ToSchema)` + manual `Schema` builders + **`components.schemas` & `$ref` deduplication**, `multipart/form-data` & `Schema.binary()`, built-in error `ToSchema` impls, opt-in **`auto_error_responses` (`401`/`422`)**, pre-baked `http.PreparedReply` O(1) `/openapi.json` & Swagger UI / Scalar `/docs` |
| **Production Servers & Streaming** ([`lib.blood`](lib.blood), [`server.blood`](server.blood)) | IPv4/IPv6 serving, **native TLS 1.3** (`start_tls`, `tls_server_from_pem`/`files`), **Unix domain sockets** (`start_unix`), **`ServerLifecycle` hooks**, **`PulseExchange` + `LiveStream`** (`Outcome.Pull` chunked streaming, live `Outcome.Sse`, WebSocket `Outcome.Upgrade`, `Outcome.Pipe`), multi-process `SO_REUSEPORT`, and one-call multi-core **`start_sharded_until`** |

---

## Benchmarks (`pulse` vs Raw `pkg/http` vs Go `1.27.5` + Echo `v5.5.0`)

All benchmarks were measured on **Apple M4 Pro (14-core ARM64, macOS)** using identical **40-route GitHub-like API topologies**, identical JSON payloads, and identical middleware stacks (`RequestID + Secure + CORS`).

- **Toolchains:** `blood 0.0.23` (`-O3`, `--release --opt 3 --lto thin`) vs **`go 1.27.5`** + **`github.com/labstack/echo/v5 v5.5.0`**
- **Release server binary size:** `pulse` **1.1 MiB** vs Echo v5 **9.9 MiB** (**9.0× smaller**)

### 1. Router Microbenchmarks (40 Routes, Single-Core)

| Route Case | `pulse` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Speedup (`pulse`) |
| :--- | ---: | ---: | ---: |
| **Wildcard** (`/static/...`) | **7.12 ns** (0 alloc) | 14.34 ns (0 alloc) | **2.01× faster** |
| **Param1** (`/api/v1/users/42`) | **13.71 ns** (0 alloc) | 24.24 ns (0 alloc) | **1.77× faster** |
| **Static** (`/api/v1/users/admin/dashboard`) | **15.69 ns** (0 alloc) | 26.83 ns (0 alloc) | **1.71× faster** |
| **Backtrack** (`/api/v1/users/admin/posts/99`) | **21.85 ns** (0 alloc) | 43.61 ns (0 alloc) | **2.00× faster** |
| **Param3** (`/api/v1/repos/:o/:r/issues/:n/comments`) | **27.09 ns** (0 alloc) | 49.76 ns (0 alloc) | **1.84× faster** |
| **405 Method Not Allowed** (with `Allow`) | **29.41 ns** (0 alloc) | 64.01 ns (16 B / 1 alloc) | **2.18× faster** |
| **404 Not Found** | **31.41 ns** (0 alloc) | 41.54 ns (0 alloc) | **1.32× faster** |

### 2. Pipeline & JSON Roundtrip Microbenchmarks (vs Raw `pkg/http` & Echo `v5.5.0`)

| Workload (40-route app) | `pulse` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Notes |
| :--- | ---: | ---: | :--- |
| **Raw `pkg/http` baseline** (wire parse + JSON) | **105.6 ns** (1.9 MiB RSS) | — | Direct `pkg/http` floor |
| **`pulse` bare JSON** (`GET /api/v1/users/42`) | **210.9 ns** (2.2 MiB RSS) | 287.5 ns (120 B / 4 allocs) | **1.36× faster** (includes HTTP/1.1 wire parse) |
| **POST JSON bind + Validate + JSON** (`/api/v1/echo`) | **201.3 ns** (2.2 MiB RSS) | 1,221 ns (5,668 B / 17 allocs) | **6.06× faster** (compile-time SIMD `std.Json`) |
| **Pre-cached OpenAPI** (`GET /openapi.json`) | **255.8 ns** (2.2 MiB RSS) | 147.1 ns (32 B / 2 allocs) | O(1) cached JSON blob |
| **MW stack** (`RequestID + Secure + CORS`) | **996.1 ns** (2.3 MiB RSS) | 700.6 ns (264 B / 12 allocs) | Includes full HTTP/1.1 wire parse |
| **MW stack + RateLimiter** | **1,206 ns** (2.3 MiB RSS) | 988.8 ns (361 B / 18 allocs) | Lock-free SipHash-1-3 atomic CAS |

### 3. Real HTTP/1.1 Keep-Alive Load Benchmarks — Single-Core, Multi-Core & Multi-Process

Measured over real loopback TCP sockets (`ulimit -n 8192`, zero-alloc HTTP/1.1 keep-alive load generator, 3s sustained windows after 500ms warmup):

#### Suite A — Single-Core (`1` Reactor `pulse` vs `GOMAXPROCS=1` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo `v5.5.0` p99 | Echo RSS | Throughput |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=64` | **148,293** | **0.87 ms** | **2.73 MiB** | 98,815 | 1.28 ms | 16.38 MiB | **+50%** |
| `GET /users/:id` (bare) | `c=256` | **149,716** | **2.32 ms** | **2.89 MiB** | 93,614 | 4.29 ms | 20.16 MiB | **+60%** |
| `POST /echo` (bind+val) | `c=64` | **147,515** | **0.88 ms** | **2.89 MiB** | 90,177 | 1.37 ms | 20.22 MiB | **+64%** |
| `GET /openapi.json` | `c=64` | **141,232** | **0.93 ms** | **2.95 MiB** | 98,163 | 1.26 ms | 15.47 MiB | **+44%** |
| `GET /users/:id` (MW) | `c=64` | **124,561** | **1.04 ms** | **2.89 MiB** | 87,624 | 1.34 ms | 16.72 MiB | **+42%** |
| `GET /users/:id` (MW) | `c=256` | **127,779** | **2.67 ms** | **3.11 MiB** | 93,282 | 4.06 ms | 20.56 MiB | **+37%** |

#### Suite B — Multi-Core Single-Process High Concurrency (`8` Shards `pulse` vs `GOMAXPROCS=8` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo `v5.5.0` p99 | Echo RSS | Throughput / RAM |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=256` | **180,219** | **1.63 ms** | **4.56 MiB** | 152,203 | 5.84 ms | 26.81 MiB | **+18% / 5.9× less RAM** |
| `GET /users/:id` (bare) | `c=512` | **179,667** | **3.23 ms** | **2.92 MiB** | 154,278 | 10.20 ms | 37.61 MiB | **+16% / 12.9× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **177,099** (`0 err`) | **6.64 ms** | **3.20 MiB** | 154,797 (`152 err`) | 11.17 ms | 44.39 MiB | **+14% / 13.9× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **203,723** | **1.83 ms** | **2.91 MiB** | 152,359 | 4.57 ms | 42.45 MiB | **+34% / 14.6× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **166,660** | **1.95 ms** | **3.22 MiB** | 151,227 | 4.06 ms | 26.16 MiB | **+10% / 8.1× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **157,009** | **7.39 ms** | **3.88 MiB** | 150,177 | 6.81 ms | 34.61 MiB | **+5% / 8.9× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **162,569** | **7.84 ms** | **4.28 MiB** | 119,373 | 46.59 ms | 58.88 MiB | **+36% / 5.9× lower p99** |

#### Suite C — Multi-Process `SO_REUSEPORT` High Concurrency (`8` Independent OS Processes Each)

| Scenario | Concurrency | `pulse` (8 proc) req/s | `pulse` p99 | `pulse` Total RSS | Echo `v5.5.0` (8 proc) req/s | Echo p99 | Echo Total RSS | Throughput / RAM |
| :--- | :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `GET /users/:id` (bare) | `c=256` | **153,736** | 6.04 ms | **20.47 MiB** | 117,596 | **3.29 ms** | 89.25 MiB | **+31% / 4.4× less RAM** |
| `GET /users/:id` (bare) | `c=512` | **178,200** | **3.11 ms** | **20.66 MiB** | 118,647 | 6.10 ms | 96.58 MiB | **+50% / 4.7× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **176,487** | **6.29 ms** | **20.88 MiB** | 107,998 | 13.15 ms | 112.39 MiB | **+63% / 5.4× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **172,559** | **1.68 ms** | **20.88 MiB** | 114,045 | 3.53 ms | 112.45 MiB | **+51% / 5.4× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **164,134** | **1.77 ms** | **20.88 MiB** | 108,485 | 3.61 ms | 89.36 MiB | **+51% / 4.3× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **165,116** | **3.43 ms** | **21.50 MiB** | 105,417 | 6.87 ms | 97.22 MiB | **+57% / 4.5× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **165,749** (`0 err`) | **6.81 ms** | **21.88 MiB** | 103,626 (`55 err`) | 12.62 ms | 110.95 MiB | **+60% / 5.1× less RAM** |

> *Note:* In Suites B & C, both the 8-core server and the high-concurrency load generator share the same host loopback interface, so the ~180–204k req/s ceiling reflects combined server + kernel + client saturation on one machine; both frameworks are measured identically under the same load generator.

### Verification

```bash
# Typecheck, run full test suite, and verify 0 lint findings
blood check && blood test && blood lint
```

---

## Documentation

| Document | Contents |
| :--- | :--- |
| [**Developer Guide (`docs/guide.md`)**](docs/guide.md) | Complete step-by-step manual: routing, groups, `Context`/`Response`, `IntoHttpError`, `needs` DI, binder/validation, all 9 middlewares, OpenAPI 3.1/Swagger, SSE/WS, testing & deployment |
| [**Architecture Deep-Dive (`docs/architecture.md`)**](docs/architecture.md) | Flat radix tree internals, zero-alloc hot path, pre-composed pipeline, lock-free SipHash rate limiter, `pkg/http` keep-alive contract, multi-core & multi-process scaling |
| [**RFC-001 (`docs/rfc-001.md`)**](docs/rfc-001.md) | Architectural vision, 5 non-negotiable pillars & module layout |
| [**Known Limitations (`docs/limitations.md`)**](docs/limitations.md) | Blood `v0.0.23` pre-alpha constraints & idiomatic workarounds |
| [**Example App (`examples/rest_api.blood`)**](examples/rest_api.blood) | Full CRUD Tasks REST API (`needs` DI + `std.sync.Mutex` + `Validate` + `KeyAuth` + Swagger UI + Loopback tests) |
| [**Changelog (`CHANGELOG.md`)**](CHANGELOG.md) | Release notes for `v0.1.0-alpha.1` |
| [**Contributing (`CONTRIBUTING.md`)**](CONTRIBUTING.md) | Verification gates, coding conventions & commit guidelines |

---

## License

Released under the [MIT License](LICENSE). Copyright © 2026 Simone Pelosi.
