---
name: pulse
description: Build, test, and deploy ultra-fast, Post-Quantum-by-default HTTP services using the `pulse` web framework in Blood (`v0.0.28`). Use whenever creating or editing Blood web apps, REST APIs, middleware, OpenAPI 3.1 specs, JWT/cookie auth, or `TestApp` tests that depend on `pulse`.
---

# `pulse` Skill (Blood `v0.0.28` / `pulse v0.3.0`)

`pulse` is a minimal, ultra-low-overhead, **Post-Quantum-by-default** HTTP framework for Blood over official `pkg/http`. Everything lives in the single namespace `pulse` with **zero `std.Unsafe`** and **zero FFI**.

## 1. Setup & `package.blood`

Add `http` and `pulse` via CLI:

```bash
blood new my_api && cd my_api
blood pkg add http
blood pkg add github:simonepelosi/pulse@v0.3.0
blood pkg lock
```

Exact `package.blood` manifest:

```blood
Package {
    name: "my_api"
    entry: "my_api.main"
    deps: [
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep {
            name: "pulse"
            source: .Git { url: "https://github.com/simonepelosi/pulse.git", tag: "v0.3.0" }
            caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler]
        }
    ]
    grants: [
        Grant { source: .Blood, via: ["http", "schedule"], caps: [.Clock] }
        Grant { source: .Blood, via: ["http", "tls"], caps: [.Fs] }
        Grant { source: .Blood, via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
```

## 2. Critical Blood `v0.0.28` Laws (Avoid Hallucinations)

1. **No `mut` or `move` in variable declarations** — `let x = ...` is already reassignable; `mut` and `move` belong at **function signatures and call sites** (`f(mut x)`, `g(move y)`).
2. **Default parameter convention is read borrow (`view`)** — do NOT write `move` at a call site when the callee borrows a value.
3. **Pattern checks use `is`** — `if opt is .Some(v) { ... }`, `if req.method() is http.Method.Get { ... }`.
4. **Checked error propagation** — use `?` inside `fails { E }` functions, or `try expr` to convert a failing call into `Result<T, E>` (use `pulse.adapt(try ...)` or `match try ...` inside Mode B handlers).
5. **Typed integer literals** — HTTP statuses are `u16` (`200u16`, `201u16`, `404u16`), lengths/indices are `u64` (`0u64`).
6. **Never use `std.Unsafe` or `allow_ffi`** — `pulse` and its Post-Quantum crypto (`ML-DSA-65`, `ML-KEM-768`, `X25519-MLKEM768`) are 100% pure safe Blood.
7. Run `blood guide` or `blood guide std` if unsure about any Blood stdlib signature.

## 3. Handler Modes

### Mode B — Pure Value-Returning Handlers (Default for Stateless Routes)

```blood
priv fn show_user(move c: pulse.Context) -> Result<pulse.Response, pulse.HttpError> {
    let id = match try c.param_as<u64>("id") {
        .Ok(v) => v,
        .Err(e) => return .Err(move e),
    }
    .Ok(c.json(200u16, UserOut { id, name: "alice" }))
}
```

Register with `app.get("/users/:id", show_user)?` (also `post`, `put`, `patch`, `delete`, `head`, `options`, `any`, `match_methods`).

### Mode A — `needs` Dependency Injection (`pulse.Dispatch`)

Use Mode A when handlers depend on Blood services (`UserRepo`, `std.sys.Clock`, `SessionStore`, etc.):

```blood
priv const ROUTE_SHOW_USER: u32 = 1u32

pub shareable service UserRepo {
    fn find(id: u64) -> User fails { UserError }
}

// Implement `pulse.IntoHttpError` on `UserError` for automatic status/JSON mapping.

pub layer AppDispatch: pulse.Dispatch needs { UserRepo } {
    fn handle(handler_id: u32, mut c: pulse.Context) -> pulse.Response fails { pulse.HttpError } {
        if handler_id == ROUTE_SHOW_USER {
            let id = c.param_as<u64>("id")?
            let user = pulse.map_err(try UserRepo.find(id))?
            return c.json(200u16, user)
        }
        fail pulse.HttpError.not_found("unknown handler")
    }
}
```

Register with `app.get_id("/users/:id", ROUTE_SHOW_USER)?` and wrap server/tests with `provide { AppDispatch, MyUserRepo } { ... }`.

## 4. Validation, Binding & OpenAPI 3.1

Derive `std.Json`, `pulse.Validate`, and `pulse.ToSchema` on DTO structs:

```blood
@derive(std.Json, pulse.Validate, pulse.ToSchema)
pub struct CreateTask {
    @pulse.Validate(non_empty, min_len: 3, max_len: 120)
    @pulse.ToSchema(min_len: 3, max_len: 120, example: "Ship v1")
    pub title: str
    @pulse.Validate(min: 1, max: 5)
    @pulse.ToSchema(min: 1, max: 5)
    pub priority: u8 = 3u8
}
```

Bind & validate in one call:
- JSON body: `c.bind_json_and_validate<CreateTask>()`
- Query params: `c.bind_query<ListQuery>()`
- Form body: `c.bind_form<FormInput>()`
- Path params / headers: `c.param("id")`, `c.param_as<u64>("id")`, `c.query("q")`, `c.header("X-Foo")`

Mount OpenAPI 3.1 + Swagger UI / Scalar (pre-serialized once, zero API hot-path cost):

```blood
app.mount_openapi(pulse.OpenApiConfig {
    title: "My API",
    version: "1.0.0",
    spec_path: "/openapi.json",
    docs_path: "/docs",
    ui: pulse.DocsUi.Swagger, // or pulse.DocsUi.Scalar
})?
```

## 5. Groups & Built-In Middleware

Attach global middleware on `app` (`use_request_id`, `use_trace`, `use_logger`, `use_metrics`, `use_secure`, `use_cors`, `use_body_limit`, `use_rate_limit`, `use_jwt`, `use_csrf`, `use_compress`, `use_etag`, `use_response_cache`, `use_timeout`, `use_concurrency_limit`).

Attach scoped middleware inline inside `app.group(...)`:

```blood
let _ = app.group("/api/v1") { mut api =>
    api.use_cors()
    api.use_jwt(pulse.JwtConfig.mldsa65(pq_pk))
    api.tag("Tasks")
    let _ = api.post("/tasks", create_task)
    api.name_last("tasks.create")
}?
```

Always mount health probes for containerized deployments:

```blood
let _ = app.mount_health("/healthz", "/readyz")?
app.mount_metrics("/metrics")?
```

## 6. Post-Quantum Cryptography Defaults

- **JWT (Default FIPS 204 `ML-DSA-65`)**:
  - Keygen: `pulse.mldsa65_keygen()` (or deterministic `pulse.mldsa65_keygen_deterministic(seed)` for tests).
  - Sign: `pulse.jwt_sign_pq(sk.view_of(), "{\"sub\":\"alice\"}")?`.
  - Verify middleware: `pulse.JwtConfig.mldsa65(pk.view_of())`.
  - Symmetric Grover-safe fallback: `pulse.JwtConfig.hs512(secret)` + `pulse.jwt_sign_hs512(...)`.
- **Encrypted Cookies (AES-256-GCM, 32-byte key required)**:
  - `resp.with_encrypted_cookie("sid", val, key32, opts)` / `c.encrypted_cookie("sid", key32)`.
- **PQ Sealed Cookies & Envelopes (Hybrid `X25519-MLKEM768`)**:
  - `resp.with_pq_sealed_cookie(...)` / `c.pq_sealed_cookie(...)` and `pulse.pq_seal_envelope` / `pulse.pq_open_envelope`.
- **Audit active posture**: `pulse.pulse_pq_status()`.

## 7. In-Memory Testing (`TestApp` & `TestSession`)

Test routes without opening sockets:

```blood
test "creates task" {
    let client = pulse.test_app(build_app()?)
    let res = client.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .bearer(token)
            .json(CreateTask { title: "Ship v1", priority: 5u8 }),
    )?
    assert res.status() == 201u16
    assert res.json<TaskOut>()?.title == "Ship v1"
}
```

Use `pulse.test_session(app)` when testing cookies, sessions, or CSRF double-submit flows (automatic cookie jar across requests).

## 8. Production Serving & Verification

- Single-reactor TCP with graceful `SIGINT`/`SIGTERM` drain: `app.start("0.0.0.0:8080")?`
- TLS 1.3 (provide `tls.Unaudited` or `tls.awslc.Live` for `tls.Tls`): `app.start_tls("0.0.0.0:8443", move tls_server)?`
- Unix domain socket: `app.start_unix("/run/app.sock")?`
- Multi-process `SO_REUSEPORT`: `app.start_reuseport("0.0.0.0:8080")?`
- Multi-core shared-nothing shards (uses `PulseHandler` single-lookup wire fast path): `pulse.start_sharded_until(cfg, stop_flag, |_shard| build_app().into_handler())?`

After every edit, verify with:

```bash
blood check && blood test && blood lint
```
