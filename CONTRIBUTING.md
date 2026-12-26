# Contributing to `pulse`

Thank you for your interest in contributing to `pulse`! Because Blood is a rapidly evolving pre-alpha language (`v0.0.23`), strict toolchain discipline and adherence to RFC-001 keep the framework fast, sound, and maintainable.

---

## Non-Negotiable Principles (RFC-001)

Every contribution must honor all five pillars documented in [`docs/rfc-001.md`](docs/rfc-001.md):

1. **Minimal core, maximum performance:** Keep the router and dispatch hot path free of unnecessary heap allocations, string copies, and per-request closures. Non-core features must stay opt-in.
2. **Value-returning handlers:** Handlers accept `Context` and return `Response` (or fail via typed errors). Never introduce mutable writer callbacks that allow double-writes or forgotten responses.
3. **Typed domain errors via `IntoHttpError`:** Business errors map cleanly to `HttpError { status, code, message, internal }`. Never expose `internal` to clients unless `app.is_debug()` is true.
4. **Simple middleware + `needs` DI:** Middleware focuses strictly on HTTP concerns with `Config.default()` and an optional `skipper`. Application dependencies flow through Blood `needs { ... }` effects rather than untyped context maps.
5. **Thin & total over `pkg/http` — zero `std.Unsafe`, zero FFI:**
   - Never add `std.Unsafe` or `allow_ffi` to `pulse`.
   - Never add fake trap-recovery middleware. Every parser, decoder, router walk, and middleware must be total and trap-free against malformed or hostile network input.

---

## Local Development Setup

### Prerequisites
- **Blood `v0.0.23`** (`blood --version` should report `blood 0.0.23`).
- Optional (for Echo v5 comparison benchmarks): **Go `1.23+`** with `GOTOOLCHAIN=auto` (automatically fetches Go `1.27.5` and Echo `v5.5.0`).

### Verification Gate

Run the full quality gate before opening a pull request — all four checks must pass cleanly:

```bash
# 1. Typecheck & ownership verification
blood check

# 2. Full test suite (unit, integration, loopback, OpenAPI, example app)
blood test

# 3. Soundness, performance & style linter (must report 0 lint findings)
blood lint

# 4. Verify zero Unsafe / FFI in core
! grep -rn "std\.Unsafe\|allow_ffi" --include="*.blood" .
```

If you touch the benchmark suite or Go comparison code:

```bash
# Run Blood microbenchmarks (-O3)
blood bench pulse.bench.bench_router_static pulse.bench.bench_pipe_pulse_bare_json

# Run Go Echo v5 sanity tests
(cd benchmarks/echo_compare && GOTOOLCHAIN=auto go test ./...)

# Run full HTTP/1.1 load benchmark suite (single-core, sharded, multi-process)
./benchmarks/run_benchmarks.sh
```

---

## Coding Conventions

- **No syntax guessing:** Verify stdlib and `pkg/http` APIs via `blood map` and `blood show` before writing code.
- **Explicit ownership & zero-copy discipline:**
  - Prefer read borrows by default; use `move` only when ownership transfers.
  - Annotate small copyable structs/enums with `@derive(Copy)` (and avoid `Copy` on structs `> 64` bytes to prevent hidden stack copies).
  - Verify zero hot-path regressions with `std.perf.buffer_copies()` tests and `blood bench`.
- **Hostile-input tests required:** Every new parser, router feature, binder, or middleware must include tests covering empty inputs, oversized payloads, invalid UTF-8 / malformed percent-encoding, and security edge cases.
- **Keep `docs/limitations.md` current:** If you encounter a genuine Blood pre-alpha compiler or stdlib limitation, document the exact diagnostic and workaround in [`docs/limitations.md`](docs/limitations.md).

---

## Commit Style

Use [Conventional Commits](https://www.conventionalcommits.org/):

- `feat(router): ...` — new capability in a specific subsystem (`router`, `core`, `binder`, `middleware`, `openapi`, `app`, `testing`, `examples`)
- `fix(core): ...` — bug fix (always accompanied by a regression test)
- `perf(router): ...` — measured optimization with before/after numbers
- `docs: ...` — documentation, guides, RFC updates, changelog
- `test: ...` — additional tests or fuzz/edge-case coverage
- `chore: ...` — manifest, lockfile, tooling, release housekeeping
