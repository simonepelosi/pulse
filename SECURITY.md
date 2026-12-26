# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `pulse` (for example in CORS handling, request routing, authentication middleware, header/body parsing, or OpenAPI HTML rendering), **do not open a public GitHub issue**.

Please report it privately via GitHub Security Advisories:
- https://github.com/simonepelosi/pulse/security/advisories/new

Include:
- Affected file(s) and function(s)
- Minimal reproduction or proof-of-concept request
- Impact assessment and any suggested mitigation

## Security Design Invariants

`pulse` enforces the following invariants continuously via CI and pre-commit gates:
- **Zero `std.Unsafe` / FFI** in library code (`scripts/security-audit.sh`)
- **Zero trap/panic primitives** (`panic`, `todo`, `unimplemented`, `unreachable`) in production modules
- **Safe proxy defaults**: `trust_proxy` defaults to `false`; `X-Forwarded-For` / `X-Real-IP` are ignored unless explicitly enabled via `app.set_trust_proxy(true)`
- **Constant-time auth comparisons** via `std.crypto.ct_eq`
- **Sanitizer verification**: every commit and PR runs the full test suite under `--asan`, `--ubsan`, `--tsan`, `--guard`, and `--guard=underflow`
- **Supply-chain hardening**: locked `blake3` hashes in `package.lock`, SHA-256 verified CI tool downloads, and 40-char commit-SHA pinned GitHub Actions audited with `zizmor` and OpenSSF Scorecard
