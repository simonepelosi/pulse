# `pulse` Developer Guide

A complete, practical manual covering every API and idiom in `pulse`. All code snippets are verified against **Blood `v0.0.28`**.

---

## Table of Contents

1. [Installation & Project Setup](#1-installation--project-setup)
2. [Routing, Suffix Parameters, Auto-HEAD & HostRouter](#2-routing-suffix-parameters-auto-head--hostrouter)
3. [Nestable Route Groups](#3-nestable-route-groups)
4. [Context, Typed Params, Cookies, Multipart & Responses](#4-context-typed-params-cookies-multipart--responses)
5. [Domain Errors, `IntoHttpError` & RFC 9457 Problem Details](#5-domain-errors-intohttperror--rfc-9457-problem-details)
6. [`needs`-Based Dependency Injection (`pulse.Dispatch`)](#6-needs-based-dependency-injection-pulsedispatch)
7. [Unified Binder & Compile-Time `@derive(pulse.Validate)`](#7-unified-binder--compile-time-derivepulsevalidate)
8. [Middleware Pipeline & Built-In Suite](#8-middleware-pipeline--built-in-suite)
9. [Static Files, Pre-Compressed Bundles, Reverse Proxy & Metrics](#9-static-files-pre-compressed-bundles-reverse-proxy--metrics)
10. [OpenAPI 3.1, `@derive(pulse.ToSchema)`, `$ref` & Swagger UI / Scalar](#10-openapi-31-derivepulsetoschema-ref--swagger-ui--scalar)
11. [Live Streaming (`PulseExchange` / `LiveStream`), SSE & WebSockets](#11-live-streaming-pulseexchange--livestream-sse--websockets)
12. [First-Class In-Memory Testing (`http.Call.Loopback`)](#12-first-class-in-memory-testing-httpcallloopback)
13. [Production Serving: TLS 1.3, Unix Sockets, Lifecycle Hooks & Sharding](#13-production-serving-tls-13-unix-sockets-lifecycle-hooks--sharding)

---

## 1. Installation & Project Setup

Add `pulse` (and `http`) to your Blood package using `blood pkg`:

```bash
blood new my_api
cd my_api
blood pkg add http
blood pkg add github:simonepelosi/pulse@v0.2.1
blood pkg lock
```

`pulse` requires **zero `allow_ffi`** and uses **zero `std.Unsafe`**.

---

## 2. Routing, Suffix Parameters, Auto-HEAD & HostRouter

`App` supports `get`, `post`, `put`, `patch`, `delete`, `head`, `options`, `any`, and `match_methods` (plus `*_id` variants for `needs` DI routes):

```blood
let app = pulse.new()

let _ = app.get("/health", health_handler)?
let show_id = app.get("/users/:id", show_user)?
let _ = app.get("/users/me", current_user)?        // Static beats :id regardless of registration order
let _ = app.get("/files/:name.json", json_file)?   // Suffix parameter captures `name` before `.json`
let _ = app.get("/files/*", serve_file)?           // Wildcard matches remaining path

// Opt-in automatic HEAD dispatch from GET routes (strips body, preserves headers)
app.set_auto_head(true)

// Custom 404 / 405 handlers
app.set_not_found_handler(my_404)
app.set_method_not_allowed_handler(my_405)

// Named routes & reverse URL generation
app.name_route(show_id, "users.show")?
let url = app.reverse("users.show", [("id", "42")])? // "/users/42"

// Subdomain / virtual-host routing (`HostRouter`)
let hosts = pulse.HostRouter.new()
hosts.add("api.example.com", move api_app)
hosts.add("*.tenant.example.com", move tenant_app)
hosts.set_fallback(move default_app)
```

### Precedence & Automatic `404` / `405`
- Deterministic route precedence: **Static (`/users/me`) > Named Parameter (`/users/:id`) > Wildcard (`/files/*`)**.
- Sending `DELETE /users/me` when only `GET` is registered automatically yields **`405 Method Not Allowed`** with an accurate `Allow: GET` header; unknown paths return **`404 Not Found`**.

---

## 3. Nestable Route Groups

Groups inherit URL prefixes, scoped middleware IDs, and OpenAPI `tag`/`security` metadata arbitrarily deep:

```blood
let auth_mw = app.register_mw(pulse.Middleware.KeyAuth(
    pulse.KeyAuthConfig.with_key("secret-token"),
))

let ids = app.group("/api/v1") { mut v1 =>
    v1.tag("v1")
    v1.group("/users") { mut users =>
        users.tag("Users")
        let _ = users.get("", list_users)
        users.name_last("users.list")

        // Nested subgroup with scoped auth middleware & OpenAPI security
        users.group("/admin") { mut admin =>
            admin.use_mw(auth_mw)
            admin.security("ApiKeyAuth")
            let _ = admin.delete("/:id", delete_user)
            admin.name_last("users.admin_delete")
        }
    }
}?
```

> **Path joining note:** `join_route_path("/api/v1/users", "")` produces `"/api/v1/users"`, while `join_route_path("/api/v1/users", "/")` preserves the explicit trailing slash (`"/api/v1/users/"`).

---

## 4. Context, Typed Params, Cookies, Multipart & Responses

Handlers explicitly return a `pulse.Response` (either `Result<Response, HttpError>` in Mode B or `Response fails { DomainError }` in Mode A):

```blood
priv fn show_user(move c: pulse.Context) -> Result<pulse.Response, pulse.HttpError> {
    let id = match try c.param_as<u64>("id") {
        .Ok(v) => v,
        .Err(e) => return .Err(move e),
    }
    let verbose = (try c.query_as<bool>("verbose") ?? .None) ?? false
    let page = c.query_or("page", "1")
    let fmt = c.accepts(["application/json", "text/html"]) ?? "application/json"
    let ip = c.real_ip() // respects TrustedProxyConfig right-to-left hop/CIDR verification

    .Ok(
        c.json(200u16, UserOut { id, verbose, page, fmt, ip })
            .with_header("X-Custom", "value")
            .with_signed_cookie("sid", "user-42", signing_key, http.CookieOptions { path: "/", http_only: true }),
    )
}
```

### Additional Context & Response Capabilities
- **Typed parameters:** `c.param_as<T>()` & `c.query_as<T>()` via `FromParam` (`str`, `u8`..`u64`, `i32`/`i64`, `f64`, `bool`), plus `c.query_or`, `c.query_all`, `c.headers_all`.
- **Request inspection:** `c.host()`, `c.scheme()`, `c.is_tls()`, `c.is_ajax()`, RFC 9110 `c.accepts(offers)`.
- **Post-Quantum Signed, Encrypted & Sealed Cookies (`src/core/cookies.blood`):** `Response.with_signed_cookie` / `Context.signed_cookie` (HMAC-SHA-512), `Response.with_encrypted_cookie_random` / `Context.encrypted_cookie` (AES-256-GCM 32-byte key required, AAD bound to cookie name), and asymmetric `Response.with_pq_sealed_cookie` / `Context.pq_sealed_cookie` (`X25519-MLKEM768 + AES-256-GCM`).
- **Native Blood `html` Adapter (`src/core/html.blood`):** `c.html_doc(200u16, doc)`, `c.html_render(200u16, widget)`, and XSS-safe `html_page_document(title, body)`.
- **Multipart uploads (`src/core/multipart.blood`):** `c.multipart_form(MultipartConfig.default())?` and `c.form_file("avatar")` (total RFC 7578 parser with field/file/size caps).
- **Response builders:** `json`, `json_raw`, `json_pretty`, `text`, `html`, `blob`, `no_content`, `redirect`, `stream`, `attachment`, `inline_file`, `file`, `c.render(200u16, "home.html", data)` (via `pub shareable service Renderer`), and `Response.from_raw` / `into_raw`.
- **Trusted proxies:** `app.set_trusted_proxy(TrustedProxyConfig.with_hops(1u64))` or `TrustedProxyConfig.with_trusted_ips(["10.0.0.1"])` for spoofing-resistant right-to-left `X-Forwarded-For` extraction.

---

## 5. Domain Errors, `IntoHttpError` & RFC 9457 Problem Details

Model business failures as Blood enums and implement `pulse.IntoHttpError`:

```blood
@derive(Show)
pub enum UserError {
    NotFound { id: u64 }
    EmailTaken { email: str }
    Http(pulse.HttpError)
}

impl pulse.IntoHttpError for UserError {
    fn into_http_error(move err: UserError) -> pulse.HttpError {
        match move err {
            .NotFound { id } => pulse.HttpError {
                status: 404u16,
                code: "user_not_found",
                message: "user not found",
                internal: "missing row users.id=$id", // Server-only unless debug=true
            },
            .EmailTaken { email } => pulse.HttpError {
                status: 409u16,
                code: "email_taken",
                message: "email already registered",
                internal: "unique violation email=$email",
            },
            .Http(herr) => move herr,
        }
    }
}
```

Bridge any `fails { DomainError }` handler into `pulse.HttpError` using Blood's `try`:
- In `fails { HttpError }` contexts (Mode A `Dispatch`): `pulse.map_err(try find_user(c))?`
- In `Result<Response, HttpError>` contexts (Mode B): `pulse.adapt(try find_user(c))`

### Error Envelope, Structured Fields & RFC 9457 Problem Details
The default `ErrorHandler` returns:

```json
{"error":{"code":"VALIDATION_ERROR","message":"email: must be a valid email address","request_id":"req-...","fields":[{"field":"email","code":"email","message":"must be a valid email address"}]}}
```

`internal` is **never serialized** unless `app.set_debug(true)` is explicitly enabled. For RFC 9457 `application/problem+json` responses, set `app.set_error_handler(pulse.problem_details_error_handler)` (or supply any custom `ErrorHandler`).

---

## 6. `needs`-Based Dependency Injection (`pulse.Dispatch`)

Inject repositories, databases, clocks, and external clients via Blood's native `service` + `layer` system:

```blood
pub shareable service UserRepo {
    fn find(id: u64) -> User fails { UserError }
}

priv const H_SHOW_USER: u32 = 1u32

priv fn show_user(c: pulse.Context) -> pulse.Response needs { UserRepo } fails { UserError } {
    let raw = c.param("id") ?? "0"
    let id = std.num.parse_u64(raw) ?? 0u64
    let user = UserRepo.find(id)?
    c.json(200u16, user)
}

pub layer ApiDispatch: pulse.Dispatch needs { UserRepo } {
    fn handle(handler_id: u32, mut c: pulse.Context) -> pulse.Response fails { pulse.HttpError } {
        if handler_id == H_SHOW_USER {
            pulse.map_err(try show_user(c))?
        } else {
            fail pulse.HttpError.not_found("route handler not found")
        }
    }
}
```

Register with `app.get_id("/users/:id", H_SHOW_USER)?` and wire at your application entry point or test:

```blood
provide { MemoryUserRepo(move db), ApiDispatch } {
    app.start("127.0.0.1:8080")?
}
```

See [`examples/rest_api.blood`](../examples/rest_api.blood) for a complete thread-safe `std.sync.Mutex`-backed repository example.

---

## 7. Unified Binder & Compile-Time `@derive(pulse.Validate)`

| Method | Source | Failure Status |
| :--- | :--- | :---: |
| `c.bind_json<T>()` (`T: std.Json`) | JSON request body | `400 Bad Request` |
| `c.bind_query<T>()` (`T: http.Query`) | URL query string | `400 Bad Request` |
| `c.bind_form<T>()` (`T: http.Query`) | `application/x-www-form-urlencoded` body | `400 Bad Request` |
| `c.bind_params<T>()` (`T: http.Query`) | Matched path parameters | `400 Bad Request` |
| `c.bind_headers<T>()` (`T: http.Query`) | Request headers (lowercased) | `400 Bad Request` |
| `c.bind<T>()` (`T: std.Json + http.Query`) | Dispatches on `Content-Type` (JSON, form, or query on GET/HEAD/DELETE) | `400` / `415` |
| `c.bind_*_and_validate<T>()` | Binds then runs `Validate.validate(v)?` | `400` / `415` / `422` |

### Declarative Compile-Time `@derive(pulse.Validate)`
Derive `pulse.Validate` directly on DTOs with zero runtime reflection — rule/type mismatches (e.g. `email` on an `i64` or `min` on a `str`) are rejected **at compile time**:

```blood
@derive(std.Json, pulse.Validate, pulse.ToSchema)
pub struct CreateUserRequest {
    @pulse.Validate(non_empty, min_len: 3, max_len: 64, ascii)
    pub username: str
    @pulse.Validate(email)
    pub email: str
    @pulse.Validate(min: 18, max: 120)
    pub age: u8
    @pulse.Validate(url)
    pub website: Option<str> = .None
    @pulse.Validate(one_of: "admin,member,guest")
    pub role: str = "member"
    pub address: Address // recursively validated -> dotted paths like "address.city"
    @pulse.Validate(non_empty, max_len: 5)
    pub tags: Vec<Tag>   // element-validated -> paths like "tags[0].label"
}
```

For custom business rules, implement `pulse.Validate` manually using `ValidationError` combinators (`check_non_empty`, `check_min_len`, `check_max_len`, `check_email`, `check_url`, `check_ascii`, `check_one_of`, `check_range_i64`, `check_range_u64`).

---

## 8. Middleware Pipeline & Built-In Suite

Execution order: **`Pre` → Radix Router → `Global Use` → `Group Use` → `Route Use` → Handler → `ErrorHandler` → LIFO `after` Unwind**.

Every built-in middleware supports `Config.default()` and `skipper: Option<fn(Context) -> bool>`:

1. **Pre-Routing ([`src/middleware/rewrite.blood`](../src/middleware/rewrite.blood), [`src/middleware/extras.blood`](../src/middleware/extras.blood)):**
   - `app.pre_remove_trailing_slash(...)`, `app.pre_add_trailing_slash(...)`, `app.pre_clean_path(...)`, `app.pre_rewrite(...)`, `app.pre_method_override(...)`
2. **RequestID ([`src/middleware/request_id.blood`](../src/middleware/request_id.blood)):**
   - `app.use_request_id()` — zero-alloc SSO sequence generator (`[u8; 20]` seeded once at registration, 0 clock syscalls/req) or sanitized incoming propagation.
3. **Structured Logger ([`src/middleware/logger.blood`](../src/middleware/logger.blood)):**
   - `app.use_logger()` — emits structured `std.Log` records (`method`, `path`, `status`, `latency_ns`, `request_id`, `remote_ip`, `error_code`) + optional `on_log` callback.
4. **CORS ([`src/middleware/cors.blood`](../src/middleware/cors.blood)):**
   - `app.use_cors(...)` — pre-compiled static headers, exact/wildcard/subdomain/predicate origins, group-scoped `OPTIONS` preflight, `Vary: Origin`, and credentials safety.
5. **BodyLimit ([`src/middleware/body_limit.blood`](../src/middleware/body_limit.blood)):**
   - `app.use_body_limit(BodyLimitConfig.mib(2u64))` — `413 Payload Too Large` + `App.serve_options()` wire sync.
6. **RateLimiter ([`src/middleware/rate_limit.blood`](../src/middleware/rate_limit.blood)):**
   - `app.use_rate_limit(RateLimitConfig.new(100u64, 200u64))` — lock-free power-of-2 SipHash-1-3 atomic CAS token bucket (`429` + `Retry-After`).
7. **Timeout ([`src/middleware/timeout.blood`](../src/middleware/timeout.blood)):**
   - `app.use_timeout(TimeoutConfig { timeout_ms: 5000, ..TimeoutConfig.default() })` — preemptive `std.tasks.with_timeout` (`504 Gateway Timeout`).
8. **Secure Headers ([`src/middleware/secure.blood`](../src/middleware/secure.blood)):**
   - `app.use_secure()` — pre-compiled CRLF header block (`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `CSP`, `HSTS`).
9. **BasicAuth & KeyAuth ([`src/middleware/auth.blood`](../src/middleware/auth.blood)):**
   - `app.use_basic_auth(...)` & `app.use_key_auth(...)` (header/query/cookie, constant-time `std.crypto.ct_eq`, `401` + `WWW-Authenticate`).
10. **JWT Authentication ([`src/middleware/jwt.blood`](../src/middleware/jwt.blood)):**
    - `app.use_jwt(JwtConfig.mldsa65(public_key))` (Post-Quantum FIPS 204 default), `JwtConfig.hmac(secret)` (`HS512` default), or `JwtConfig.ed25519(public_key)` — supports `ML-DSA-65`, `HS512`/`HS384`/`HS256`, `EdDSA`, `ES256`, `kid` rotation & JWKS (`oct`/`OKP`/`EC`/`AKP`), enforces `exp`/`nbf`/`iss`/`aud`, rejects `alg: none` & algorithm confusion, plus `jwt_sign_pq` / `jwt_sign` / `jwt_verify`.
11. **CSRF Protection ([`src/middleware/csrf.blood`](../src/middleware/csrf.blood)):**
    - `app.use_csrf()` — modern `Sec-Fetch-Site: cross-site` + `trusted_origins` check + constant-time 256-bit SHA3-256 double-submit cookie/header verification.
12. **Compress & Decompress ([`src/middleware/compress.blood`](../src/middleware/compress.blood)):**
    - `app.use_compress()` (`zstd`, `gzip`, `deflate` via `std.compress` with RFC 9110 q-value negotiation, `min_length`, MIME filter, `Vary: Accept-Encoding`, and zero-inflation guard).
    - `app.use_decompress()` (`zstd`/`gzip`/`deflate` request body decompression with zip-bomb `max_decompressed_bytes` -> `413`).
13. **ETag, Redirects, BodyDump & ConcurrencyLimit ([`src/middleware/extras.blood`](../src/middleware/extras.blood)):**
    - `app.use_etag()` (BLAKE2s-256 strong/weak + `If-None-Match` -> `304`), `app.use_https_redirect()`, `app.use_www_redirect()`, `app.use_non_www_redirect()`, `app.use_body_dump(callback)`, `app.use_concurrency_limit(ConcurrencyLimitConfig.new(256u64))` (`503 + Retry-After`).
14. **Prometheus Metrics ([`src/middleware/metrics.blood`](../src/middleware/metrics.blood)):**
    - `let reg = app.use_metrics()` + `app.mount_metrics("/metrics", reg)` — lock-free atomic counters, in-flight gauge, and 10-bucket latency histogram in Prometheus exposition text format.

### Custom Middleware
- Pure wrapping middleware: `app.use_fn(my_mw)` where `fn my_mw(move c: Context, move next: Next) -> Result<Response, HttpError>`.
- Before/after hook middleware (compatible with both pure and `needs { Dispatch }` routes): `app.use_hook(before_fn, after_fn)`.

---

## 9. Static Files, Pre-Compressed Bundles, Reverse Proxy & Metrics

- **Filesystem static serving ([`src/server/static.blood`](../src/server/static.blood)):** `pulse.serve_static_file(c, path)` / `c.file(path)` / `pulse.serve_static_dir(c, rel_path, StaticConfig { root: "./public", spa_fallback: .Some("index.html"), ..StaticConfig.default() })` over `http.serve_file`.
- **Zero-syscall pre-compressed in-memory assets:** build a `StaticAssetBundle` at startup (pre-computing BLAKE2s ETags plus `zstd` and `gzip` encodings once) and mount with `app.mount_static_assets("/assets", move bundle)` — serves `304`, `HEAD`, `zstd`/`gzip`/identity, and SPA fallback with zero disk I/O per request.
- **Reverse proxy ([`src/server/proxy.blood`](../src/server/proxy.blood)):** `ReverseProxy.new(ProxyConfig { targets: [ProxyTarget.new("http://127.0.0.1:9001")], ..ProxyConfig.default() })` with weighted round-robin atomic balancing, RFC 9110 hop-by-hop header stripping, `X-Forwarded-*` headers, `forward` over `http.Call`, and `build_pipe_outcome` returning `http.Outcome.Pipe` for zero-copy upstream splicing.

---

## 10. OpenAPI 3.1, `@derive(pulse.ToSchema)`, `$ref` & Swagger UI / Scalar

Annotate DTOs with `@derive(pulse.ToSchema)` — Blood's compile-time `@deriver` automatically handles nested structs, `Option<T>`, `Vec<T>`, `std.Map<str, T>`, unit enums (`"enum"`), payload enums (`"oneOf"`), defaults, `priv` field exclusion, and `///` doc comments. Built-in `ToSchema` impls are included for `FieldError`, `ErrorBody`, `ErrorEnvelope`, `ProblemDetails`, and `ValidationError`.

Deduplicate schemas into `components.schemas` with `$ref` and enable automatic `401`/`422` error responses:

```blood
app.doc(
    create_rid,
    pulse.RouteDoc.new()
        .summary("Create user")
        .security("BearerAuth")
        .request_body_ref("CreateUser", "New user payload")
        .response_ref(201u16, "Created", "UserDto"),
)

let cfg = pulse.OpenApiConfig {
    title: "My API",
    version: "1.0.0",
    auto_error_responses: true, // auto-registers ErrorEnvelope + attaches 401/422!
    security_schemes: [("BearerAuth", pulse.SecurityScheme.Bearer { bearer_format: "JWT" })],
}
    .with_schema<CreateUser>("CreateUser")
    .with_schema<UserDto>("UserDto")

app.mount_openapi(cfg)?
```

For file upload routes, use `RouteDoc.multipart_body(Schema.object_builder().required_prop("file", Schema.binary()).build())`.

---

## 11. Live Streaming (`PulseExchange` / `LiveStream`), SSE & WebSockets

`pulse` delegates directly to `pkg/http` without wrapping you out of low-level protocol control:

- **Live Streaming (`src/server/server.blood`):** implement `pulse.LiveStream` to intercept specific routes with non-buffered `http.Outcome.Pull` chunked streams, live `http.Outcome.Sse` hubs, `http.Outcome.Upgrade` WebSocket handoffs, or `http.Outcome.Pipe` reverse proxy splices while every other route flows through `pulse.App`. Serve with `app.start_exchange(...)` (TCP) or `app.start_tls(...)` (TLS 1.3), and test in-memory via `PulseExchangeView(app)` + `http.call_exchange`.
- **Buffered SSE & WebSocket helpers:** `Response.sse([SseMessage { event: .Some("tick"), id: .Some("1"), data: "hello" }])`, `c.is_websocket_upgrade()`, `c.websocket_upgrade_head(subprotocol)`, `pulse.ws_encode_text(msg)`, `pulse.ws_decode(bytes)`.

---

## 12. First-Class In-Memory Testing (`http.Call.Loopback`)

Test full HTTP routing, middleware, JSON serialization, error handling, and OpenAPI docs in memory without opening TCP sockets:

```blood
let client = pulse.test_app(move app)

// Pure routes
let res = client.send(pulse.TestRequest.get("/health"))?

// Routes with `needs { Dispatch }` DI
provide { MemoryRepo(move db), ApiDispatch } {
    let r = client.send_with_dispatch(
        pulse.TestRequest.post("/api/v1/tasks")
            .header("X-API-Key", "dev-secret-key")
            .json(payload),
    )?
    assert r.status() == 201u16
    let task = r.json<Task>()?
}

// Structured log assertions (`std.Log`)
let r_log = client.send_with_log(pulse.TestRequest.get("/health"))?

// Preemptive Timeout assertions (`std.tasks.PoolTasks` + `std.Log` + `Dispatch`)
let r_to = client.send_full(pulse.TestRequest.get("/slow"))?
```

---

## 13. Production Serving: TLS 1.3, Unix Sockets, Lifecycle Hooks & Sharding

### Single-Reactor, Lifecycle Hooks, TLS 1.3 & Unix Domain Sockets
`App.start`, `App.start_with`, `App.start_with_log`, `App.start_with_lifecycle`, `App.start_exchange`, `App.start_tls`, `App.start_unix`, and `App.start_reuseport` automatically apply `app.serve_options()` (syncing global `BodyLimit` into `http.Config.max_body`) and accept IPv4 (`"0.0.0.0:8080"`, `":8080"`) or IPv6 (`"[::]:8080"`) bind addresses:

```blood
// Native TLS 1.3 from PEM files (provide `tls.Unaudited` or `tls.awslc.Live` at `main`)
let tls_srv = pulse.tls_server_from_files("/etc/ssl/cert.pem", "/etc/ssl/key.pem")?
app.start_tls("[::]:8443", move tls_srv)?

// Unix domain socket with startup/shutdown callbacks
app.start_unix("/run/pulse.sock", http.ServeOptions {}, pulse.ServerLifecycle {
    on_startup: .Some(on_ready),
    on_shutdown: .Some(on_stopped),
})?

// One-call multi-core shared-nothing sharded server (`SO_REUSEPORT`)
pulse.start_sharded_until(
    pulse.ShardedConfig { addr: "0.0.0.0:8080", shards: 8u64, idle_poll_ms: 25u64 },
    stop_flag,
    |_shard_id| { build_app().into_handler() },
)?
```

See [`examples/rest_api.blood`](../examples/rest_api.blood) for a complete runnable server example.
