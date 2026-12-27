# Contributing to `pulse`

Thank you for your interest in contributing to `pulse`! Because Blood is a rapidly evolving pre-alpha language (`v0.0.25`), strict toolchain discipline and adherence to RFC-001 keep the framework fast, sound, and maintainable.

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
- **Blood `v0.0.25`** (`blood --version` should report `blood 0.0.25`; or install deterministically via `bash scripts/install-blood.sh`).
- **`pre-commit`** (`brew install pre-commit` or `pipx install pre-commit`).

### Local Git Hooks (Required)

Install both `pre-commit` and `pre-push` hooks before committing:

```bash
pre-commit install --install-hooks --hook-type pre-commit --hook-type pre-push
```

- **`pre-commit`** runs hygiene checks, Gitleaks secret scanning, `actionlint`, `zizmor --persona=pedantic`, `shellcheck`, `ruff`, `yamllint`, `scripts/style-check.py` (LF, whitespace, `///` doc comments on all `pub` items), `scripts/security-audit.sh`, `blood check`, `blood lint`, and `scripts/coverage-gate.py` (0 dead private defs, >=80% symbol reachability).
- **`pre-push`** runs the full uncached `blood test` suite plus `--asan` and `--ubsan`.

Run the entire hook suite on demand:

```bash
pre-commit run --all-files
pre-commit run --all-files --hook-stage pre-push
```

### Verification Gate

Every PR and push to `main` must pass all GitHub Actions gates (`.github/workflows/ci.yml`, `security.yml`, `scorecard.yml`):

```bash
# 1. Static security policy & style checks
bash scripts/security-audit.sh
python3 scripts/style-check.py

# 2. Fetch & verify locked deps, typecheck, soundness lint & reachability coverage gate (>= 80%, 0 dead priv)
blood pkg fetch && blood pkg fetch --frozen
blood check
blood lint
python3 scripts/coverage-gate.py --min-symbol-coverage 80.0

# 3. Full uncached tests across dev, release, guard pages & sanitizers
BLOOD_NO_VERDICT_CACHE=1 blood test
BLOOD_NO_VERDICT_CACHE=1 blood test --release
BLOOD_NO_VERDICT_CACHE=1 blood test --guard
BLOOD_NO_VERDICT_CACHE=1 blood test --asan
BLOOD_NO_VERDICT_CACHE=1 blood test --ubsan
BLOOD_NO_VERDICT_CACHE=1 blood test --tsan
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
