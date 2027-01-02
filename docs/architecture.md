# `pulse` Architecture Deep-Dive

This document details the internal data structures, ownership invariants, hot-path optimizations, and concurrency architecture of `pulse`.

---

## 1. Layered System Overview

`pulse` is intentionally thin over Blood's official `pkg/http`. Transport framing, HTTP/1.1 keep-alive state machines, kqueue/epoll reactors, TLS, cookies, SSE wire encoding, and WebSocket framing are all delegated directly to `pkg/http`:

```text
Incoming TCP / Loopback Request (pkg/http)
        │
        ▼
┌──────────────────────────────────────────────────────────┐
│  1. Pre Middleware (PreMiddleware)                       │
│     RemoveTrailingSlash · AddTrailingSlash · Rewrite     │
└───────────────────────────┬──────────────────────────────┘
                            │ (original or rewritten [u8] path)
                            ▼
┌──────────────────────────────────────────────────────────┐
│  2. Per-Method Flat Radix Router (src/routing/router.blood) │
│     • 0 heap allocs / 0 buffer copies (`lookup_into`)    │
│     • Static > :param > * with bounded backtracking      │
│     • Shadow `any_root` allow-mask for single-walk 405   │
└───────────────────────────┬──────────────────────────────┘
                            │ route_id + inline ParamSpan[16]
                            ▼
┌──────────────────────────────────────────────────────────┐
│  3. Pre-Composed Middleware Pipeline (src/middleware/pipeline.blood) │
│     • Flat per-route `compiled_chains[route_id]: [u32]`  │
│     • Global Use -> Group Use -> Route Use               │
│     • Stack-allocated `ExecutedStep[16]` LIFO unwind     │
│     • Side-table atomic state (`req_id_counters`,        │
│       `rate_tables`) keeping `Middleware` configs pure   │
└───────────────────────────┬──────────────────────────────┘
                            │ Context (0..2 inline param names)
                            ▼
┌──────────────────────────────────────────────────────────┐
│  4. Handler Dispatch (`HandlerSlot`)                     │
│     • Mode A: `pulse.Dispatch` (`needs { ... }` DI)      │
│     • Mode B: Pure `fn(move Context) -> Result<...>`     │
│     • StaticAsset: O(1) pre-cached OpenAPI JSON / Docs   │
└───────────────────────────┬──────────────────────────────┘
                            │ Result<Response, HttpError>
                            ▼
┌──────────────────────────────────────────────────────────┐
│  5. Global ErrorHandler + LIFO Middleware Unwind         │
│     • Domain errors mapped via `IntoHttpError`           │
│     • Debug-gated `internal` field                       │
│     • RequestID, CORS, Secure, RateLimit, Logger run on  │
│       BOTH success and error responses                   │
└──────────────────────────────────────────────────────────┘
```

---

## 2. Compact Flat-Array Radix Tree Router (`src/routing/router.blood`)

Instead of pointer-chasing heap-allocated trees or allocating intermediate path-segment vectors/maps on every lookup, `pulse.Router` stores all radix nodes in three flat arenas:

- **`nodes: Vec<RadixNode>`** — indexed by compact `u32` node IDs (`NO_NODE = 0xFFFF_FFFF`). `RadixNode` is `@derive(Copy)` POD with zero nested heap vectors.
- **`edge_pool: Vec<StaticEdge>`** — flat contiguous pool of static child edges (referenced via `edges_off: u32`, `edges_len: u32`) keeping `RadixNode` cache-dense.
- **`prefix_pool: Vec<u8>`** — contiguous byte pool holding every static edge label (`prefix_off: u32`, `prefix_len: u32`) and suffix-param labels (`/files/:name.json`).
- **`roots: [u32; 10]`** — one dedicated radix root per HTTP method (`GET`, `HEAD`, `POST`, `PUT`, `DELETE`, `OPTIONS`, `PATCH`, `CONNECT`, `TRACE`, plus wildcard/custom).

### Hot-Path Optimizations
1. **Inline First-Edge Dispatch (`edge0_byte` / `edge0_node`):** Most radix nodes in real REST APIs have 0 or 1 static child. Storing the first child directly inside `RadixNode` avoids touching the `children` side vector on the common path.
2. **SIMD Byte & Slice Matching:** Prefix matching uses `std.slice.eq` and segment scanning uses `std.bytes.find_byte(path, pos, len, '/')`.
3. **Deterministic Fast Path Before Backtrack Stack Init:** `lookup_into` walks the tree without initializing any backtrack frame unless a node actually offers a `:param` or `*` fallback alongside a static branch.
4. **Zero-Alloc Parameter Extraction:** Extracted parameter byte ranges `(off: u32, len: u32)` are written directly into a caller-owned stack buffer `mut spans: [ParamSpan; 16]`. Neither `lookup_into` nor `Context.param_raw` allocates on the heap.
5. **Single-Walk `404` vs `405` + `Allow`:** A shadow method-agnostic tree (`any_root`) merges all registered routes and stores a `u16` bitmask of allowed methods on every terminal node. On a method miss, a single walk of `any_root` immediately distinguishes `404 Not Found` (`mask == 0`) from `405 Method Not Allowed` (`mask != 0`) and formats the exact `Allow` header without probing 9 separate method trees.
6. **Total Hostile-Input Safety:** `MAX_BACKTRACK_FRAMES` bounds backtracking work, segment depth cannot overflow the call stack (purely iterative traversal), and `percent_decode_path_bytes` handles truncated `%`, invalid hex, and invalid UTF-8 sequences without trapping.

---

## 3. Zero-Alloc `Context` & `pkg/http` Buffer Contract (`src/core/context.blood`, `src/app.blood`)

### Inline Parameter Names
In `app_handle_owned_request_with_log`, routes with `0`, `1`, or `2` path parameters store their parameter names directly in `Context.inline_p0` / `Context.inline_p1` (leveraging Blood's 23-byte inline SSO strings) and leave `Context.param_names` as an empty `Vec<str>` — eliminating heap allocation for the vast majority of REST endpoints (e.g., `/api/v1/users/:id`, `/orgs/:org/repos/:repo`). Routes with 3+ parameters fall back seamlessly to `param_names: Vec<str>`.

### Preserving `pkg/http` HTTP/1.1 Keep-Alive
Inside `pkg/http`'s `Reactor`, `received_dispatch_mode` passes `mut req: http.Request` (owning the connection's `c.rx` receive buffer) to `http.App.handle(mut req)`, and afterwards verifies:

```blood
c.rx = app_req.into_rx()
let rx_mutated: bool = c.rx.len() != rx_len_before
```

If `rx_mutated` is `true`, `pkg/http` closes the TCP connection for safety. `pulse` preserves `req.rx` and `req.head` untouched in `App.handle_request_with_log` and `App.handle_request_with_tasks` (and executes directly on owned `WireRequest` bytes in `PulseHandler.handle` without double-copying), guaranteeing full HTTP/1.1 persistent keep-alive across bare routes, middleware stacks, and error paths.

---

## 4. Pre-Composed Middleware Pipeline (`src/middleware/pipeline.blood`)

### Registration-Time Flattening
Every middleware added via `app.use_*`, `group.use_mw`, or `app.use_route_mw` receives a compact `u32` ID in `App.middlewares`. Whenever routes or global middleware change, `App.compile_chains()` flattens the exact execution order into:

```text
compiled_chains[route_id] = [ global_mw_ids..., group_mw_ids..., route_mw_ids... ]
```

At request time:
- **0-middleware routes** skip the pipeline engine completely via an O(1) `chain_slice.len() == 0` fast path.
- **Built-in middleware** execute directly by compact enum tag without allocating per-request closures.
- **LIFO Unwind on Stack:** Executed post-handler steps (`RequestID`, `CORS`, `RateLimit` headers, `Secure`, `Hook.after`, `Logger`) are recorded in a stack-allocated `[ExecutedStep; 16]` array and unwound in reverse order via a view slice `executed[0..executed_len]` — ensuring response headers and structured logs apply consistently on both `2xx` responses and `4xx`/`5xx` errors.
- **Lazy Request Inspection:** `req_path` and `req_remote_ip` are extracted only when `Logger` runs; `req_origin` is extracted only when `CORS` runs.
- **Zero-Copy `MwSlot` / `MwStore` Pools:** Middleware configurations live in typed flat side-tables (`MwStore`) referenced by 8-byte `@derive(Copy)` `MwSlot` indices, eliminating per-request `Vec`/`str` copies in `before`/`after` loops.
- **Single-Pass Header Prescan & LIFO Header Fusion:** Routes with >= 2 header-reading middlewares scan request headers once (`prescan_mw_headers`, `RF_PRESCAN_HDRS`). On response unwind, collision-free routes (`RF_DUP_HDR_MW == 0`) fuse pre-baked CRLF header blocks (`CORS`, `Secure`, `RequestID`, `RateLimit`) directly into `raw.headers` with zero O(H) rescans.
- **Side-Table Affine State:** Mutable concurrent state (`req_id_counters`, `rate_tables`, `concurrency_counters`, `metrics_registries`, atomic circular-slab `cache_tables`, `health_states`) lives in side tables on `App` using `std.sync.Atomic` primitives, keeping `App` 100% affine and thread-safe.

### Lock-Free `RateLimiter`, Atomic Circular-Slab `ResponseCache` & Per-Route `Metrics`
Each `RateLimitTable` uses power-of-2 capacity open-addressed hash slots keyed with **SipHash-1-3** (`std.crypto.SipKey`) and lock-free 64-bit CAS updates (`X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset`), alongside a pluggable `RateLimitStore` service. `ResponseCacheTable` packs cached responses into a fixed-size 8-byte-aligned atomic circular slab (`slab_bytes`) with O(1) FIFO ring wrap eviction and zero unbounded heap growth. `MetricsRegistry` tracks global histograms and bounded lock-free per-route `(method, route_pattern)` series (`max_routes = 128`, `<unmatched>` 404 cap).

---

## 5. Pure-Blood Post-Quantum Cryptography (`src/crypto/mlkem.blood`, `src/crypto/mldsa.blood`)

`pulse` defaults to **Post-Quantum Cryptography (`CryptoPolicy.PostQuantum`)** implemented 100% in safe Blood over `std.crypto` (Keccak `SHA3-256`/`SHA3-512`/`SHAKE128`/`SHAKE256`, `X25519`, `AES-256-GCM`, `HMAC-SHA-512`) with zero FFI and zero `std.Unsafe`:
- **NIST FIPS 203 `ML-KEM-768` + Hybrid `X25519-MLKEM768`:** NTT/InvNTT modulo `q = 3329`, constant-time implicit rejection on decapsulation, strict 12-bit modulus checking, IETF hybrid wire layout (`1216`-byte `ek`, `1120`-byte `ct`), and `pq_seal_envelope` / `pq_open_envelope` (`AES-256-GCM`).
- **NIST FIPS 204 `ML-DSA-65`:** NTT/InvNTT modulo `q = 8380417`, FIPS 204 context framing, canonical hint/norm verification, and default JWT algorithm (`JwtAlg.MLDSA65`, JWKS `kty: "AKP"`).
- **256-bit Grover-Safe Symmetric Defaults:** `HS512` default HMAC JWT, 32-byte `AES-256-GCM` enforced for encrypted cookies/sessions, `HMAC-SHA-512` cookie MACs, and 256-bit CSPRNG session IDs / SHA3-256 CSRF tokens.

---

## 5. Dual-Mode `needs` Dependency Injection

Blood `v0.0.30` separates pure stored `fn(...)` pointers from capability-bearing `service` + `layer` definitions (see [`limitations.md`](limitations.md)). `pulse` embraces this cleanly with two interoperable handler modes inside one `App`:

- **Mode A (`needs` DI — `pub shareable service pulse.Dispatch`):** Routes register against `u32` handler IDs (`app.get_id`, `group.post_id`). The application provides a `layer` for `pulse.Dispatch` whose `handle(handler_id, mut c)` calls domain handlers declaring narrow `needs { UserRepo, Clock, ... }` and `fails { DomainError }`, bridging errors via `pulse.map_err(try handler(c))?`. Because `Dispatch.handle` declares `from {}`, zero buffer copies cross the dispatch boundary.
- **Mode B (Direct Pure Handlers):** Stateless handlers (`fn(move Context) -> Result<Response, HttpError>`) register directly via `app.get("/health", health)` with zero boilerplate and verified zero buffer copies.

---

## 6. Off-Hot-Path OpenAPI 3.1, Compile-Time `@derive(pulse.Validate)` & Zero-Syscall Assets

- **Zero router bloat:** `RadixNode` holds zero OpenAPI fields. Documentation metadata lives exclusively in `App.route_docs: Vec<Option<RouteDoc>>`, never read during request dispatch.
- **Compile-time `@deriver`s:**
  - `@derive(pulse.ToSchema)` runs `derive_to_schema` at compile time (`std.meta`), emitting OpenAPI 3.1 JSON Schema with nested types, `Option<T>`, `Vec<T>`, `Map<str, T>`, unit/payload enums, `priv` exclusion, and `///` doc comments. Supports reusable `components.schemas` + `$ref` deduplication and opt-in `auto_error_responses` (`401`/`422`).
  - `@derive(pulse.Validate)` runs `derive_validate` at compile time with `@pulse.Validate(...)` field attributes (`non_empty`, `min_len`, `max_len`, `min`, `max`, `email`, `url`, `ascii`, `one_of`, `skip`), validating attribute/type compatibility during compilation and emitting flat zero-reflection checks plus recursive nested struct / `Option<T>` / `Vec<T>` validation with dotted field paths (`address.city`, `tags[1].label`).
- **Pre-baked `http.PreparedReply` & `StaticAssetBundle`:** `PulseHandler` pre-bakes `/openapi.json` and `/docs` into `http.PreparedReply` buffers for zero-copy static serving, and `StaticAssetBundle` pre-compresses static assets (`zstd` + `gzip` + BLAKE2s ETag) once at startup for zero-syscall serving.

---

## 7. Scaling Modes: Single-Reactor, TLS 1.3, Live Streaming, Multi-Core Sharded & Multi-Process

`pulse` supports four production deployment models on top of `pkg/http`:

1. **Single-Reactor (`App.start` / `App.start_with_lifecycle` / `App.start_unix`):** Single event-loop thread via `http.serve_on_signals` over IPv4, IPv6, or Unix domain sockets with graceful signal drain and startup/shutdown lifecycle hooks.
2. **TLS 1.3 & Live Streaming (`App.start_tls` / `App.start_exchange` + `PulseExchange` / `LiveStream`):** Native TLS 1.3 (`tls.Server` via explicit `needs { tls.Tls }`: `tls.Unaudited` pure-Blood or `tls.awslc.Live`) and effect-polymorphic live streaming (`Outcome.Pull`, `Outcome.Sse`, `Outcome.Upgrade`, `Outcome.Pipe`) bridging `pulse.App` onto `pkg/http`'s `http.Exchange` reactor.
3. **Multi-Core Shared-Nothing Shards (`pulse.start_sharded_until` + `PulseHandler`):** Spawns `N` independent `http.Reactor` threads bound to the same port with `SO_REUSEPORT`. Each shard owns its own `PulseHandler` (zero shared mutable state, zero lock contention, zero GC pauses), sustaining **~203k req/s** in **~3–4 MiB RSS**.
4. **Multi-Process Horizontal Scaling (`App.start_reuseport`):** Launches `N` independent OS processes bound to the same TCP port with `SO_REUSEPORT` for Mode A `needs { Dispatch }` services with OS-level isolation.
