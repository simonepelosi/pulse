# Blood v0.0.23 Toolchain Notes & Phase 0 Probe Findings

Recorded during Phase 0 discovery for **pulse** (`v0.1.0`).

## 1. Local Toolchain & Project Manifest

- **Compiler:** `blood 0.0.23 (#d1b78d0b, store vintage #ce5d0f30)` (`macos-arm64`)
- **Install path:** `/Users/pelpsi/.blood/bin/blood` (toolchain root `/Users/pelpsi/.blood/toolchains/v0.0.23`)
- **Bundled reference docs:** `share/skill/SKILL.md`, `share/skill/references/{language,errors,traps}.md`, `share/skill/std.sig`, `share/skill/pkg.sig`, and `blood guide <topic>`
- **Scaffold (`blood new pulse --lib`):**
  Creates root `package.blood`, `lib.blood`, `AGENTS.md`, `.gitignore`, `.gitattributes` (no `src/` directory required; internal folders inherit parent namespace unless a nested `package.blood` is added; tests live in sibling `*_tests.blood` files).
- **Dependencies (`package.blood` + `package.lock`):**
  Attached `http` (commit `f3fc22cb`, tag `v0.0.23`) with 5 verified dependencies (`http`, `html`, `schedule`, `tls`, `tls.io`).
  - Direct caps for `http`: `[.Clock, .Fs, .Net, .Process, .Random, .Scheduler]`
  - Transitive grants: `schedule` (`[.Clock]`), `tls` (`[.Fs]`), `tls.io` (`[.Fs, .Net]`)
  - **Zero `allow_ffi` / zero `std.Unsafe`** required anywhere in `pulse` or consumer packages.

## 2. Verified `pkg/http` & `std` Surfaces

### `pkg/http` Core Types & Transport
- **`http.App` (service):**
  ```blood
  pub service App {
      fn routes(mut b: RouterBuilder) fails { RouteConflict }
      fn handle(mut req: Request) -> Response
  }
  ```
  `http.dispatch(router, mut req)` **always** invokes `App.handle(mut req)` even when `http.RouterBuilder` has zero routes (setting `req.match_status = 404`), allowing `pulse` to run its own compact radix tree router and middleware pipeline directly over `pkg/http` with zero double-routing overhead.
- **`http.Request`:** Holds `head: RequestHead`, `body_span: std.bytes.Span`, `trailers`, `rx: std.bytes.Bytes` (reused across keep-alive requests). Zero-alloc view accessors: `req.path() -> [u8]`, `req.query() -> [u8]`, `req.body_bytes() -> [u8]`, `req.header(name) -> Option<str>`, `req.bearer() -> Option<str>`, `req.method() -> http.Method`, `req.head() -> http.RequestHead`, `req.wire() -> http.WireRequest`.
- **`http.Response` & `http.Body`:** `Response { status: u16, content_type: str, headers: str, body: Body }` where `Body` is `Empty | Text(str) | Bytes(Vec<u8>) | SizedEmpty(u64)`. Builders: `Response.ok`, `Response.text`, `Response.bytes`, `Response.json<T: std.Json>`, `Response.empty`, `Response.no_content`, `Response.status`, `.with_header`, `.with_added_header`, `.with_content_type`, `.with_headers`.
- **`http.Method`:** `@derive(Eq, Show, Name, Variants, Copy)` enum: `Get`, `Head`, `Post`, `Put`, `Delete`, `Patch`, `Options`, `Connect`, `Trace`, `Query`.
- **`http.Status` (trait):** `fn status(e: Self) -> u16` (already implemented for `std.Malformed`, `std.NotFound`, `std.Overflow`, `std.sys.IoError`, `http.InvalidHeader`, `http.ParamError`, `http.QueryError`).
- **Headers, Cookies & Forms:** `http.HeaderBuf`, `http.Cookie.{get, format, sign, verify}`, `http.CookieOptions`, `http.SameSite`, `http.Form.{parse, get_view, get_cloned}`, `http.is_valid_header`, `http.parse_query_pairs`, `http.Query` / `http.ParamValue`.
- **Server & Graceful Shutdown:** `http.ServeOptions { addr, config, max_conns, tick_ms, drain_ms }`, `http.Config { max_body, max_chunked_wire, idle_ms, read_progress_ms, write_ms, linger_ms, ... }`, `http.TickAction { Continue, Stop }`, `http.listen_on(addr, port)`, `http.serve`, `http.serve_with`, `http.serve_on_signals(listener, signals, options, on_tick)`.
- **In-Memory Testing:**
  - `http.Call` service + `pub layer http.Call.Loopback: Call needs { App }` executing `http.ClientRequest` -> `http.ClientResponse` through real HTTP/1.1 `Conn` framing with zero sockets and deterministic clock.
  - `http.TestReq` / `http.TestRes` / `http.call_req` testkit.
- **SSE & WebSocket:**
  - SSE: `http.SseWriter` (linear token), `http.format_sse_event`, `http.write_sse_event`, `http.SseEvent`, `http.SseParser`, `http.Outcome.Sse` / `http.Exchange`.
  - WebSocket: `http.websocket_accept_key`, `http.write_websocket_upgrade`, `http.ws_decode_frame`, `http.ws_encode_frame`, `http.ws_encode_frame_into`, `http.WsFrame`, `http.WsDecoded`, `http.Outcome.Upgrade` / `http.DetachedConn`.

### `std` Capabilities Verified for `pulse`
- **JSON:** `@derive(std.Json)`, `std.json.encode<T>`, `std.json.decode<T>`, `std.json.decode_bytes<T>`, `std.json.Cursor` (zero-alloc RFC 8259 streaming parser), `std.json.Value`.
- **Security & Hashing:** `std.crypto.ct_eq(a: [u8], b: [u8]) -> bool` (constant-time equality), `std.enc.base64_decode_vec` / `std.enc.base64_str`, `std.SecureMap<K, V>` (SipHash-1-3 HashDoS-safe map for untrusted keys like rate-limiter buckets or user headers).
- **Concurrency, Time & Signals:** `std.tasks.Tasks` (`PoolTasks`, `Tasks.Deterministic`), built-in `with_timeout(std.time.millis(ms)) { ... }` failing `std.tasks.Timeout`, `std.sys.Clock` (`Live`, `Fixed`, `Test`), `std.sys.Random` (`Live`, `Fixed`), `std.sys.Signals` (`Live`, `Test`), `std.Log` (`Null`), `std.sync.{Shared, Mutex, Atomic}`.
- **Benchmarking & Perf:** `blood bench` (`pub fn bench_*(mut b: std.perf.Bencher) -> u64`, no `needs`/`fails`), `std.perf.now_ns()` (no `.Clock` capability required), `std.perf.heap_allocs()`, `std.perf.heap_bytes()`, `std.perf.buffer_copies()`.
- **Compile-Time Metaprogramming:** `std.meta` (`@deriver`, `std.meta.Schema`, `std.meta.Builder`, `std.meta.DefShape`, `std.meta.Field`, `std.meta.TyNode`, `std.meta.DerivePlan`, `std.meta.trait_call_typed`).

---

## 3. Mandatory Compiler Probes (Probes 1–4)

All 4 probes were implemented as real `.blood` test files and executed with `blood check` and `blood test`.

### Probe 1 — `pkg/http`, `Call.Loopback`, and Graceful `.Stop`
- **Verified:**
  1. Implementing `layer PulseHttp(move app: App): http.App` with an empty `routes(mut _b)` body routes 100% of requests (including 200, 201, 404, 405, JSON payloads, and headers) straight into `App.handle(mut req)` via both `http.Call.Loopback` (`http.Call.execute(ClientRequest)`) and `http.call_req(TestReq)`.
  2. A **stateful layer** taking `move app: App` and `provide { PulseHttp(move app), http.Call.Loopback } { ... }` works directly inside a **pure library function** (`pub fn` with zero `needs`), because `http.App` and `http.Call` are pure Blood services rather than host capability services. This enables a zero-ceremony `pulse.test_app(app)` testing API without requiring callers to write `provide` blocks for pure apps.
  3. `http.serve_on_signals` combined with `std.sys.Signals.open([.Int, .Term])`, `std.sys.Signals.Test`, and `http.TickAction.Stop` starts on an ephemeral loopback socket (`http.listen_on(http.LOOPBACK, 0u16)`) and drains/exits cleanly. Note: `SignalWatcher` closes via `defer std.sys.SignalWatcher.close(move watcher)?` (there is no `close_quiet`).
  4. `std.time.millis(...)` takes `i64` (not `u64`), and `with_timeout(std.time.millis(50))` works cleanly under `std.tasks.PoolTasks` on both fast completion and `std.tasks.Timeout` paths.

### Probe 2 — Heterogeneous `fails { E: IntoHttpError }` & Zero-Copy Stored Handlers
- **Compiler constraints discovered:**
  1. **Stored `fn(...)` pointers cannot declare `fails`:** `fn(u64) -> u64 fails { E }` is rejected at parse time with `syntax_error: expected comma, newline or }`.
  2. **Failing functions cannot coerce to `fn(...)`:** Storing a `fails`-declaring function into a `fn(...)` field is rejected with `second_class_closure`.
  3. **Open callback failure rows (`fails E`) cannot be caught generically:** Writing `fn wrap<E: IntoHttpError>(f: () -> R fails E)` and catching inside `try { f()? } catch { e => ... }` is rejected with:
     `unhandled_failure: an open callback failure row (fails E) cannot be caught here: forward it with ?, or have the callback return Result<T, F> to handle the error as a value`.
  4. **Borrow-contract trap on stored `fn(mut Ctx) -> R`:** Stored `fn(...)` types do not accept `from {}` annotations (`syntax_error`). Calling a stored `fn(mut Ctx, mut Next) -> Result<Response, HttpError>` read from a struct field or `Vec` conservatively assumes the returned `Result` borrows `Ctx`, triggering `view_escapes` on return unless cloned.
- **Verified zero-copy solution (`std.perf.buffer_copies() == 0`):**
  1. Business handlers remain pure Blood-native value-returning functions:
     `fn show_user(c: Context) -> Response fails { UserError }` (and optionally `needs { ... }`).
  2. Blood's built-in `try expr` turns any single-error call into `Result<Response, E>`, which feeds directly into our generic adapters:
     - `pulse.adapt<E: IntoHttpError>(move r: Result<Response, E>) -> Result<Response, HttpError>`
     - `pulse.map_err<E: IntoHttpError>(move r: Result<Response, E>) -> Response fails { HttpError }`
     Example: `pulse.adapt(try show_user(c))` or `pulse.map_err(try show_user(c))?`.
  3. For **stored pure handlers and custom middleware**, taking owned **`move Context`** (and **`move Next`**):
     - Handler: `fn(move Context) -> Result<Response, HttpError>`
     - Custom Middleware: `fn(move Context, move Next) -> Result<Response, HttpError>`
     Because no borrows are passed in, no view can escape, and `blood test` verified **`std.perf.buffer_copies() == 0`** across multi-layer middleware chains with 100% value-returning ergonomics!

### Probe 3 — `needs { ... }` Polymorphism in Stored Handlers
- **Compiler constraints discovered:**
  1. Stored `fn(...)` pointers cannot declare `needs { ... }` (`syntax_error` / `second_class_closure`).
  2. Trait `impl` methods cannot declare `needs`: rejected with `old_syntax: impl method cannot declare 'needs'; traits are strictly pure — use a 'service' and 'layer' for capability-bearing operations`.
  3. `dyn Trait` is rejected with `unsupported_type` (Blood v0.0.23 has no trait objects).
  4. **Positive finding:** Inline second-class closures (`f: (u32) -> Response`) **can** invoke functions carrying `needs { ... }` from the enclosing `provide` scope, AND `service` operations with an explicit `from {}` return contract (`fn handle(route_id: u32, mut ctx: Context) -> Response from {} fails { HttpError }`) are **zero-copy (`buffer_copies() == 0`)**, value-returning, `fails`-capable, and `needs`-polymorphic!
- **Adopted Blood-native dual-mode architecture:**
  1. **Mode A — Effect-Full `needs` DI (`pulse.Dispatch` service + `layer`, Profile 3A):**
     Routes register against typed/named route IDs on `App` (getting full radix routing, route groups, pre-composed middleware, OpenAPI docs, and reverse routing). The application supplies a `layer MyApi: pulse.Dispatch needs { UserRepo, AuditLog, std.sys.Clock }` dispatching `route_id` to individual handlers that each declare only their own narrow `needs { ... }` and `fails { DomainError }` (mapped via `pulse.map_err(try handler(c))?`). `pulse` bridges `App` + `pulse.Dispatch` directly into `http.App`, working seamlessly with `http.serve_with`, `http.serve_on_signals`, and `http.Call.Loopback`.
  2. **Mode B — Direct Pure Registration:**
     For stateless handlers without custom `needs`, `app.get("/health", health)` stores `fn(move Context) -> Result<Response, HttpError>` directly (zero boilerplate, zero buffer copies). Both Mode A and Mode B can coexist in the same `App`!
  3. **Middleware `needs`:**
     The 9 built-in middleware modules are represented as compact data-driven config variants in the pre-composed per-route pipeline (zero per-request closure allocation). Pure runtime hooks use `std.perf.now_ns()` (no `.Clock` needed) and explicit state/config, while effect-bearing built-ins (`Timeout` via `std.tasks.Tasks`, structured `Logger` via `std.Log`, cryptographic `RequestID` via `std.sys.Random`, deterministic `RateLimiter` via `std.sys.Clock`) are supported cleanly through capability-aware runners and service wrapping layers (`layer Wrap: http.App needs { ... }`).

### Probe 4 — OpenAPI 3.1 Schema Generation (`@derive(pulse.ToSchema)`)
- **Major positive discovery:** Blood v0.0.23 **fully supports user-defined compile-time `@deriver` traits** in regular user packages!
- **Verified:**
  1. Defining `@deriver(derive_to_schema, uses: [...]) pub trait ToSchema` in `pulse` compiles and executes `derive_to_schema(s: std.meta.Schema) -> std.meta.DerivePlan` at compile time.
  2. Key `std.meta` rules verified:
     - A trait cannot list itself in `@deriver(..., uses: [...])` (`unsupported_type`); use `s.trait_def` instead.
     - `std.meta.builder(s)` pre-clones `s.types`, so `f.ty` (`std.meta.Ty` with `.id: u64`) indexes `s.types` directly.
     - `std.meta.trait_call_typed(mut b, s.trait_def, "to_schema_json", [f.ty], [])` emits recursive trait calls for every field's type.
     - `std.meta.Convention` variants are `Read`, `Inout` (not `Mut`), and `Move`.
     - `Field.default` distinguishes required fields (`std.meta.Default.Required`) from defaulted fields, and checking `std.meta.TyNode.Named` (`Option`) automatically omits optional fields from OpenAPI `"required"`. `Field.doc` exposes `///` doc comments for OpenAPI `"description"`.
  3. Recursive `@derive(RichSchema)` test passed on nested structs (`Person` containing `Address`), `Vec<str>`, `Option<str>`, and defaulted `bool = true`, producing exact JSON Schema!
- **Adopted OpenAPI Strategy:**
  Ship **both** `@derive(pulse.ToSchema)` (compile-time zero-magic struct/enum derivation) **and** composable manual `Schema` builder helpers (`Schema.object`, `Schema.string`, `Schema.integer`, `Schema.array`, `Schema.one_of`, etc.) for custom formats, constraints, and external types. All OpenAPI metadata is stored strictly outside the radix router dispatch nodes and pre-serialized once on `mount_openapi(...)`.
