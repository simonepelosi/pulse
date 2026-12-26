#!/usr/bin/env bash
# Strict static security & policy audit for pulse Blood source code and manifest.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

FAILURES=0

fail_rule() {
    echo "SECURITY GATE FAILED: $1" >&2
    FAILURES=$((FAILURES + 1))
}

# Build list of .blood files excluding build cache (Bash 3.2 compatible for macOS)
BLOOD_FILES=()
while IFS= read -r f; do
    BLOOD_FILES+=("${f}")
done < <(find . -path './.blood' -prune -o -name '*.blood' -print | sort)

if [[ ${#BLOOD_FILES[@]} -eq 0 ]]; then
    fail_rule "no .blood source files found"
fi

# 1. Zero std.Unsafe, raw pointer / FFI escapes, or extern C blocks in pulse
if grep -rnE '\b(std\.Unsafe|allow_ffi|extern[[:space:]]+service|@export|abi\.C)\b' "${BLOOD_FILES[@]}"; then
    fail_rule "forbidden Unsafe / FFI construct found in .blood sources"
fi

# 2. Zero panic/trap primitives in non-test production code
PROD_FILES=()
for f in "${BLOOD_FILES[@]}"; do
    case "${f}" in
        *_tests.blood|*_test.blood|./examples/*) ;;
        *) PROD_FILES+=("${f}") ;;
    esac
done

if grep -rnE '\b(panic|todo|unimplemented|unreachable)\s*\(' "${PROD_FILES[@]}"; then
    fail_rule "forbidden panic/todo/unimplemented trap in production code"
fi

# 3. Forbid non-constant-time secret comparison hints or unchecked proxy-trust defaults
if grep -rnE 'trust_proxy[[:space:]]*:[[:space:]]*true' "${PROD_FILES[@]}"; then
    fail_rule "trust_proxy must default to false in production code"
fi

# 4. Verify package.blood has no allow_ffi and package.lock exists and pins commit+blake3 hashes
if [[ ! -f package.blood ]]; then
    fail_rule "package.blood missing"
fi
if grep -rnE 'allow_ffi' package.blood package.lock; then
    fail_rule "allow_ffi is forbidden in package.blood / package.lock"
fi
if [[ ! -f package.lock ]]; then
    fail_rule "package.lock missing (reproducible builds require locked dependencies)"
fi
if ! grep -q 'hash: "blake3:' package.lock; then
    fail_rule "package.lock missing blake3 integrity hashes"
fi

# 5. Forbid leftover debug/trace statements (dbg!) in production sources
if grep -rnE '\bdbg\s*\(' "${PROD_FILES[@]}"; then
    fail_rule "dbg() debug statement left in production code"
fi

# 6. Check for unpinned GitHub Actions (every `uses:` must pin a 40-char commit SHA)
if [[ -d .github/workflows ]]; then
    while IFS= read -r line; do
        # Allow local `./` actions; require @<40-hex-sha> for remote actions
        if [[ "${line}" =~ uses:[[:space:]]*[\'\"]?([^[:space:]\'\"#]+) ]]; then
            ref="${BASH_REMATCH[1]}"
            if [[ "${ref}" != ./* && ! "${ref}" =~ @[0-9a-f]{40}$ ]]; then
                echo "  unpinned action: ${line}" >&2
                fail_rule "GitHub Action not pinned to full 40-char commit SHA: ${ref}"
            fi
        fi
    done < <(grep -rnE '^[[:space:]]*-?[[:space:]]*uses:' .github/workflows || true)
fi

if [[ ${FAILURES} -gt 0 ]]; then
    echo "Security audit failed with ${FAILURES} violation(s)." >&2
    exit 1
fi

echo "ok: security audit passed (${#PROD_FILES[@]} production .blood files checked)"
