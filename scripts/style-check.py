#!/usr/bin/env python3
"""Style & hygiene checker for .blood files (compensates for Blood not shipping `blood fmt` yet).

Enforces:
  - Valid UTF-8 with LF line endings (no CRLF)
  - Trailing newline at EOF
  - No trailing whitespace on any line
  - No raw tab characters in indentation
  - Every `pub fn` / `pub struct` / `pub enum` / `pub trait` / `pub service` / `pub layer`
    in library files carries a `///` doc comment immediately above it (or above its `@` attributes).
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

PUB_DECL_RE = re.compile(r"^pub\s+(fn|struct|enum|trait|service|layer|type)\b")


def is_library_file(path: Path) -> bool:
    name = path.name
    if name in ("package.blood", "workspace.blood"):
        return False
    if name.endswith(("_tests.blood", "_test.blood", "_spec.blood")):
        return False
    return "examples" not in path.parts


def check_file(path: Path) -> list[str]:
    errors: list[str] = []
    raw = path.read_bytes()

    if b"\r\n" in raw:
        errors.append(f"{path}: contains CRLF line endings (use LF)")

    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        errors.append(f"{path}: invalid UTF-8: {exc}")
        return errors

    if text and not text.endswith("\n"):
        errors.append(f"{path}: missing trailing newline at EOF")

    lines = text.splitlines()
    check_docs = is_library_file(path)

    for idx, line in enumerate(lines):
        lineno = idx + 1
        if line.endswith((" ", "\t")):
            errors.append(f"{path}:{lineno}: trailing whitespace")
        if "\t" in line[: len(line) - len(line.lstrip())]:
            errors.append(f"{path}:{lineno}: tab indentation (use 4 spaces)")

        if check_docs and PUB_DECL_RE.match(line):
            # Walk upwards past single-line or multi-line `@attr(...)` annotations
            j = idx - 1
            paren_depth = 0
            while j >= 0:
                prev = lines[j].strip()
                if paren_depth > 0:
                    paren_depth += prev.count(")") - prev.count("(")
                    j -= 1
                    continue
                if prev.startswith("@"):
                    j -= 1
                    continue
                if prev.endswith(")"):
                    paren_depth = prev.count(")") - prev.count("(")
                    j -= 1
                    continue
                break
            if j < 0 or not lines[j].strip().startswith("///"):
                errors.append(
                    f"{path}:{lineno}: public declaration missing `///` doc comment: {line.strip()}"
                )

    return errors


def main(argv: list[str]) -> int:
    if argv:
        files = [Path(p) for p in argv if p.endswith(".blood") and Path(p).is_file()]
    else:
        files = sorted(p for p in Path(".").rglob("*.blood") if ".blood" not in p.parts)

    all_errors: list[str] = []
    for path in files:
        all_errors.extend(check_file(path))

    if all_errors:
        for err in all_errors:
            sys.stderr.write(f"style: {err}\n")
        sys.stderr.write(f"style check failed with {len(all_errors)} issue(s)\n")
        return 1

    print(f"ok: style check passed ({len(files)} .blood files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
