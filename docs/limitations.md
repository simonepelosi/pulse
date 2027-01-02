# Known Blood Pre-Alpha (`v0.0.30`) Limitations & Workarounds

This document tracks genuine compiler or standard library constraints observed while building `pulse` on Blood `v0.0.30`, along with the idiomatic workarounds adopted.

## 1. Stored Function Pointers (`fn(...)`) Cannot Capture, Declare `needs`/`fails`, or Carry `from {}`
- **Observed compiler diagnostics:**
  - `syntax_error` when writing `fails { E }`, `needs { S }`, or `from {}` on a stored `fn(...)` type.
  - `second_class_closure` when storing a capturing closure or a `fails`/`needs`-declaring named function into a `fn(...)` field.
  - `view_escapes` when calling a stored `fn(mut Ctx) -> Result<Response, HttpError>` read from a struct/`Vec` and returning its result without cloning.
- **Idiomatic workaround:**
  - Effectful handlers (`needs { ... }`) use Blood's native `service` + `layer` mechanism (`pulse.Dispatch` with explicit `from {}` and `fails { HttpError }`), achieving zero buffer copies and full effect polymorphism.
  - Stateless pure handlers and custom pure middleware take owned `move Context` (and `move Next`) and return `Result<Response, HttpError>`, verified at `0` buffer copies.
  - Built-in middlewares are stored as compact configuration enums pre-indexed per route, avoiding per-request closure allocation entirely.

## 2. Traits Are Strictly Pure (No `needs` in Trait Impls) & No `dyn Trait`
- **Observed compiler diagnostics:**
  - `old_syntax: impl method cannot declare 'needs'; traits are strictly pure — use a 'service' and 'layer' for capability-bearing operations`.
  - `unsupported_type` for `dyn Trait`.
- **Idiomatic workaround:**
  - Pure value-level abstractions (`IntoHttpError`, `Validate`, `ToSchema`, `FromParam`) use `trait`.
  - Capability-bearing dispatch and server hooks (`pulse.Dispatch`, `http.App`, `std.Log`, `std.sys.Clock`, `std.tasks.Tasks`) use Blood `service` + `layer`.

## 3. Open Callback Failure Rows (`fails E`) Cannot Be Caught Generically
- **Observed compiler diagnostic:**
  - `unhandled_failure: an open callback failure row (fails E) cannot be caught here: forward it with ?, or have the callback return Result<T, F> to handle the error as a value`.
- **Idiomatic workaround:**
  - Handlers declare concrete domain failure rows (`fails { UserError }`). Call sites convert to `Result<Response, E>` with Blood's built-in `try expr` and pass directly to `pulse.map_err<E: IntoHttpError>(try handler(c))?` or `pulse.adapt<E: IntoHttpError>(try handler(c))`.

## 4. No In-Process Trap Recovery
- **Language design:** Blood runtime traps (`bounds_check`, `integer_overflow`, `utf8_boundary`, etc.) cannot be caught in-process like Go panics.
- **Idiomatic workaround:**
  - No fake `Recover` middleware. All routing, percent-decoding, UTF-8 handling, header/query/form/JSON parsing, and middleware logic are written defensively to be total and trap-free against untrusted inputs.

## 5. Stored Function Pointers (`fn(...)`) Are Not Structurally `Portable`
- **Observed compiler diagnostic:**
  - `worker_violation` when spawning a worker task (e.g., via `std.tasks.with_timeout`) while a `layer` holding `App` (which stores `fn(...)` pointers for skippers/handlers/custom hooks) is active on the enclosing `provide` stack.
- **Idiomatic workaround:**
  - `pulse.Dispatch` is declared `pub shareable service Dispatch` so user repositories and dispatch layers stay `Portable + Shareable`.
  - Preemptive `Timeout` middleware (`App.handle_request_with_tasks`) executes directly without requiring a non-`Portable` `App`-holding layer on the `provide` stack; `TestApp.send_full` frames HTTP/1.1 directly through `pkg/http`'s wire parser/serializer so preemptive timeout tests run end-to-end under `std.tasks.PoolTasks`.
  - In production sharded servers (`pulse.start_sharded_until`), each shard worker constructs and owns its own `PulseHandler` inside its thread-local `http.Reactor` loop (avoiding `http.serve_sharded_until`'s `std.Storable` bound on `fn`-bearing handlers in Blood `v0.0.26+`), or runs multi-process `SO_REUSEPORT` listeners without shipping `fn`-bearing layers across task boundaries.

## 6. Upstream `pkg/http` `BoundServer.run*` BIR Lowering Failure (`uring_stream.blood:855`)
- **Observed compiler diagnostic:**
  - `[lower] unsupported ownership: BIR ownership rule UseUninit` at `pkg/http/server/uring_stream.blood:855:73` when compiling calls to `http.BoundServer.run`, `run_on_signals`, `run_unix`, or `run_unix_on_signals` on Blood `v0.0.23` (`#d1b78d0b`).
- **Idiomatic workaround:**
  - TLS 1.3 servers (`App.start_tls` / `App.start_tls_on_signals`) call `http.BoundServer.run_tls_on_signals` directly (`bound_server_tls_loop` does not hit `uring_stream.blood`).
  - Plain-TCP live streaming servers (`App.start_exchange` / `App.start_exchange_on_signals`) drive `PulseExchange` + `LiveStream` (`Outcome.Pull`, `Outcome.Sse`, `Outcome.Upgrade`, `Outcome.Pipe`) over `http.SignalCycle` + `http.ExchangeSession` + `http.Reactor.dispatch_exchange_sockets`.
  - Plain-TCP lifecycle servers (`App.start_with_lifecycle*`) and Unix domain socket servers (`App.start_unix*`) bind via `listen_addr` / `std.sys.Unix.listen` and run on `http.serve_on_signals`.

## 7. `http.Call` Is Not `shareable`
- **Observed compiler diagnostic:**
  - A `shareable service` (such as `pulse.Dispatch`) cannot have a layer declaring `needs { http.Call }` because `http.Call` is not marked `shareable` in `pkg/http` `v0.0.23`.
- **Idiomatic workaround:**
  - Invoke `ReverseProxy.forward` from an `http.App` / `http.Exchange` layer (or a non-shareable application service), or use `ReverseProxy.build_pipe_outcome` inside `LiveStream.resolve` to hand upstream streaming directly to `pkg/http`'s zero-copy `http.PipeLane` (`http.Outcome.Pipe`).
