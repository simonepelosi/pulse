# `pulse` Developer Guide (`v0.1.0-alpha.1`)

A complete, practical manual covering every API and idiom in `pulse`. All code snippets are verified against **Blood `v0.0.23`**.

---

## Table of Contents

1. [Installation & Project Setup](#1-installation--project-setup)
2. [Routing, Parameters & Reverse URLs](#2-routing-parameters--reverse-urls)
3. [Nestable Route Groups](#3-nestable-route-groups)
4. [Context & Value-Returning Responses](#4-context--value-returning-responses)
5. [Domain Errors & `IntoHttpError`](#5-domain-errors--intohttperror)
6. [`needs`-Based Dependency Injection (`pulse.Dispatch`)](#6-needs-based-dependency-injection-pulsedispatch)
7. [Unified Binder & `Validate`](#7-unified-binder--validate)
8. [Middleware Pipeline & Built-In Suite (All 9 Modules)](#8-middleware-pipeline--built-in-suite-all-9-modules)
9. [OpenAPI 3.1, `@derive(pulse.ToSchema)` & Swagger UI / Scalar](#9-openapi-31-derivepulsetoschema--swagger-ui--scalar)
10. [SSE & WebSocket Escape Hatches](#10-sse--websocket-escape-hatches)
11. [First-Class In-Memory Testing (`http.Call.Loopback`)](#11-first-class-in-memory-testing-httpcallloopback)
12. [Production Serving & Multi-Core / Multi-Process Scaling](#12-production-serving--multi-core--multi-process-scaling)

---

## 1. Installation & Project Setup

Add `pulse` (and `http`) to your Blood package using `blood pkg`:

```bash
blood new my_api
cd my_api
blood pkg add http
blood pkg add --url https://github.com/simonepelosi/pulse --tag v0.1.0-alpha.1 pulse
blood pkg lock
```

`pulse` requires **zero `allow_ffi`** and uses **zero `std.Unsafe`**.

---

## 2. Routing, Parameters & Reverse URLs

`App` supports `get`, `post`, `put`, `patch`, `delete`, `head`, `options`, `any`, and `match_methods` (plus `*_id` variants for `needs` DI routes):

```blood
let app = pulse.new()

let _ = app.get("/health", health_handler)?
let show_id = app.get("/users/:id", show_user)?
let _ = app.get("/users/me", current_user)?        // Static beats :id regardless of registration order
let _ = app.get("/files/*", serve_file)?           // Wildcard matches remaining path

// Named routes & reverse URL generation
app.name_route(show_id, "users.show")?
let url = app.reverse("users.show", [("id", "42")])? // "/users/42"

// Route introspection
for info in app.routes() {
    // info.method, info.pattern, info.name, info.param_names, info.tags, info.security
}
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

## 4. Context & Value-Returning Responses

Handlers explicitly return a `pulse.Response` (either `Result<Response, HttpError>` in Mode B or `Response fails { DomainError }` in Mode A):

```blood
priv fn show_user(move c: pulse.Context) -> Result<pulse.Response, pulse.HttpError> {
    let id = c.param("id") ?? "0"
    let verbose = c.query("verbose") ?? "false"
    let ua = c.header("User-Agent") ?? "unknown"
    let session = c.cookie("sid") ?? ""
    let ip = c.real_ip()

    .Ok(
        c.json(200u16, UserOut { id, verbose, ua, session, ip })
            .with_header("X-Custom", "value")
            .with_cookie("seen", "1", http.CookieOptions { path: "/", http_only: true }),
    )
}
```

### Response Builders
- `c.json(status, value)` / `Response.json(status, value)` (`T: std.Json`)
- `c.text(status, s)` / `c.html(status, markup)`
- `c.blob(status, content_type, move bytes)`
- `c.no_content()` (defaults to `204`)
- `c.redirect(302u16, "/login")`
- `c.stream(200u16, "application/octet-stream", chunks)`
- `Response.from_raw(move hresp)` / `resp.into_raw()` — zero-lock-in escape hatch to `pkg/http`'s `http.Response`

### Per-Request Metadata Store
Use `c.set(key, val)` / `c.get(key)` strictly for lightweight HTTP request metadata (`request_id`, authenticated subject, trace IDs) — never for application services or database handles.

---

## 5. Domain Errors & `IntoHttpError`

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

### Error Envelope & Debug Mode
The default `ErrorHandler` returns:

```json
{"error":{"code":"user_not_found","message":"user not found","request_id":"req-..."}}
```

`internal` is **never serialized** unless `app.set_debug(true)` is explicitly enabled. Replace the handler globally via `app.set_error_handler(my_handler)`.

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

## 7. Unified Binder & `Validate`

| Method | Source | Failure Status |
| :--- | :--- | :---: |
| `c.bind_json<T>()` (`T: std.Json`) | JSON request body | `400 Bad Request` |
| `c.bind_query<T>()` (`T: http.Query`) | URL query string | `400 Bad Request` |
| `c.bind_form<T>()` (`T: http.Query`) | `application/x-www-form-urlencoded` body | `400 Bad Request` |
| `c.bind_params<T>()` (`T: http.Query`) | Matched path parameters | `400 Bad Request` |
| `c.bind_headers<T>()` (`T: http.Query`) | Request headers (lowercased) | `400 Bad Request` |
| `c.bind<T>()` (`T: std.Json + http.Query`) | Dispatches on `Content-Type` (JSON, form, or query on GET/HEAD/DELETE) | `400` / `415` |
| `c.bind_*_and_validate<T>()` | Binds then runs `Validate.validate(v)?` | `400` / `415` / `422` |

Implement `pulse.Validate`:

```blood
impl pulse.Validate for CreateTaskRequest {
    fn validate(v: CreateTaskRequest) fails { pulse.ValidationError } {
        let errs = pulse.ValidationError.new("invalid task payload")
        if v.title.trim().len() < 3u64 {
            errs.add("title", "invalid_length", "title must be at least 3 characters")
        }
        errs.finish()?
    }
}
```

---

## 8. Middleware Pipeline & Built-In Suite (All 9 Modules)

Execution order: **`Pre` → Radix Router → `Global Use` → `Group Use` → `Route Use` → Handler → `ErrorHandler` → LIFO `after` Unwind**.

Every built-in middleware supports `Config.default()` and `skipper: Option<fn(Context) -> bool>`:

1. **Pre-Routing Rewrite & Trailing Slash ([`middleware/rewrite.blood`](../middleware/rewrite.blood)):**
   - `app.pre_remove_trailing_slash(TrailingSlashConfig { redirect_code: .Some(301u16), ..TrailingSlashConfig.default() })`
   - `app.pre_add_trailing_slash()`
   - `app.pre_rewrite(RewriteConfig { rules: [RewriteRule { pattern: "/old/*", target: "/api/v1/$1" }], ..RewriteConfig.default() })`
2. **RequestID ([`middleware/request_id.blood`](../middleware/request_id.blood)):**
   - `app.use_request_id()` — validates and propagates incoming `X-Request-ID` (rejecting control chars / CRLF injection) or generates a lock-free atomic sequence ID, stores it in `Context`, and echoes it on the response.
3. **Structured Logger ([`middleware/logger.blood`](../middleware/logger.blood)):**
   - `app.use_logger()` — emits structured `std.Log` records (`method`, `path`, `status`, `latency_ns`, `request_id`, `remote_ip`, `error_code`) and supports a custom `on_log: Option<fn(LogEntry) -> ()>` callback.
4. **CORS ([`middleware/cors.blood`](../middleware/cors.blood)):**
   - `app.use_cors(CorsConfig { allow_origins: ["https://app.example.com", "https://*.example.com"], allow_credentials: true, ..CorsConfig.default() })` — handles exact, wildcard, subdomain, and predicate origins, automatic `OPTIONS` preflight, `Vary: Origin`, and refuses unsafe `*` + `allow_credentials: true` reflection.
5. **BodyLimit ([`middleware/body_limit.blood`](../middleware/body_limit.blood)):**
   - `app.use_body_limit(BodyLimitConfig { max_bytes: 1_048_576u64 })` — rejects oversized payloads with `413 Payload Too Large`. Pass `app.serve_options()` to `app.start_with(...)` so `pkg/http` enforces the limit on the wire before full buffering.
6. **RateLimiter ([`middleware/rate_limit.blood`](../middleware/rate_limit.blood)):**
   - `app.use_rate_limit(RateLimitConfig.new(100u64, 200u64))` — lock-free SipHash-1-3 atomic token bucket with pluggable `key_extractor` (defaults to `c.real_ip()`), returning `429 Too Many Requests` + `Retry-After` + `X-RateLimit-Limit` / `X-RateLimit-Remaining`.
7. **Timeout ([`middleware/timeout.blood`](../middleware/timeout.blood)):**
   - `app.use_timeout(TimeoutConfig { timeout_ms: 5000, ..TimeoutConfig.default() })` — enforces deadlines returning `504 Gateway Timeout` (preemptive via `std.tasks.with_timeout` under `handle_request_with_tasks` / `TestApp.send_full`, cooperative fallback otherwise).
8. **Secure Headers ([`middleware/secure.blood`](../middleware/secure.blood)):**
   - `app.use_secure()` — sets `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, `Referrer-Policy`, optional `Content-Security-Policy`, and `Strict-Transport-Security`.
9. **BasicAuth & KeyAuth ([`middleware/auth.blood`](../middleware/auth.blood)):**
   - `app.use_basic_auth(BasicAuthConfig.with_credentials("admin", "secret"))`
   - `app.use_key_auth(KeyAuthConfig.with_key("my-api-key", KeyLookup.Header { name: "X-API-Key" }))` — also supports `KeyLookup.Query` and `KeyLookup.Cookie`, constant-time `std.crypto.ct_eq`, and RFC-compliant `401` + `WWW-Authenticate`.

### Custom Middleware
- Pure wrapping middleware: `app.use_fn(my_mw)` where `fn my_mw(move c: Context, move next: Next) -> Result<Response, HttpError>`.
- Before/after hook middleware (compatible with both pure and `needs { Dispatch }` routes): `app.use_hook(before_fn, after_fn)`.

---

## 9. OpenAPI 3.1, `@derive(pulse.ToSchema)` & Swagger UI / Scalar

Annotate DTOs with `@derive(pulse.ToSchema)` — Blood's compile-time `@deriver` automatically handles nested structs, `Option<T>`, `Vec<T>`, `std.Map<str, T>`, unit enums (`"enum"`), payload enums (`"oneOf"`), defaults, `priv` field exclusion, and `///` doc comments:

```blood
/// User profile returned by the API.
@derive(std.Json, pulse.ToSchema)
pub struct UserDto {
    /// Numeric user ID
    pub id: u64
    /// Display name
    pub name: str
    pub bio: Option<str> = .None
}
```

For custom constraints or external types, compose manual `Schema` builders (`Schema.string().format("email").min_length(5u64)`, `Schema.integer().minimum(1).maximum(100)`, `Schema.object_builder()`).

Attach docs off the hot path and mount in one call:

```blood
app.doc(
    show_rid,
    pulse.RouteDoc.new()
        .summary("Get user by ID")
        .path_param("id", "Numeric user ID", pulse.Schema.integer().minimum(1))
        .response<UserDto>(200u16, "User found"),
)

app.mount_openapi(pulse.OpenApiConfig {
    title: "My API",
    version: "1.0.0",
    spec_path: "/openapi.json",
    docs_path: "/docs",
    ui: pulse.DocsUi.Swagger, // or pulse.DocsUi.Scalar, or pulse.DocsUi.None
    security_schemes: [
        ("BearerAuth", pulse.SecurityScheme.Bearer { bearer_format: "JWT" }),
        ("ApiKeyAuth", pulse.SecurityScheme.ApiKey { name: "X-API-Key" }),
    ],
})?
```

Path parameters (`:id`, `*`) are automatically converted to OpenAPI `{id}` / `{wildcard}` parameters with `in: "path"` and `required: true`.

---

## 10. SSE & WebSocket Escape Hatches

`pulse` delegates directly to `pkg/http` without wrapping you out of low-level protocol control:

- **SSE:** `Response.sse([SseMessage { event: .Some("tick"), id: .Some("1"), data: "hello" }])` (sets `text/event-stream` and `Cache-Control: no-cache`, formatted via `http.SseWriter`).
- **WebSocket:** `c.is_websocket_upgrade()`, `c.websocket_upgrade_head(subprotocol)` (RFC 6455 key derivation via `pkg/http`), `pulse.ws_encode_text(msg)`, `pulse.ws_decode(bytes)`.

---

## 11. First-Class In-Memory Testing (`http.Call.Loopback`)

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

## 12. Production Serving & Multi-Core / Multi-Process Scaling

### Single-Reactor with Graceful Shutdown
`App.start`, `App.start_with`, `App.start_with_log`, and `App.start_reuseport` automatically apply `app.serve_options()` (syncing global `BodyLimit` into `http.Config.max_body`):

```blood
// Enable proxy-header trust ONLY when running behind a trusted reverse proxy
// app.set_trust_proxy(true)

// Basic startup (uses std.Log.Null)
app.start("0.0.0.0:8080")?

// Or forward Logger middleware events to your std.Log layer
app.start_with_log("0.0.0.0:8080")?
```

### Multi-Process Horizontal Scaling (`SO_REUSEPORT`)
Use `app.start_reuseport("0.0.0.0:8080")` and launch `N` worker processes (e.g., via systemd, Kubernetes, or a supervisor) bound to the same port — works seamlessly with Mode A `needs { Dispatch }` services.

### Multi-Core Single-Process Shared-Nothing Sharding (`PulseHandler`)
For maximum throughput per megabyte of RAM on pure HTTP workloads, run `N` independent `http.Reactor` shards in one process:

```blood
let ls = http.listen_shards(http.ANY_ADDR, 8080u16, 8u64)?
let borrowed = ls.borrowed()
let stop = std.sync.Atomic.new<bool>(false)
http.serve_sharded_until<pulse.PulseHandler>(
    borrowed.view_of(),
    stop,
    25u64,
    |_shard_id| { build_app().into_handler() },
    |move _h| {},
)?
http.ListenerShards.close(move ls)
```

See [`examples/rest_api.blood`](../examples/rest_api.blood) for a complete runnable server example.
