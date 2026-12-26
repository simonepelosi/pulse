#!/usr/bin/env python3
"""Strict symbol coverage & dead-code gate using `blood lint --dead --json`.

Enforces three invariants:
  1. Zero lint findings (`count == 0`, `warnings == 0`, `advice == 0`).
  2. Zero unreachable private (`priv`) definitions in production code.
  3. Exercised-symbol coverage (`test_only_count / total_symbols`) >= threshold.

Optionally writes a Markdown summary table to `$GITHUB_STEP_SUMMARY` and/or
a JSON report to `--report <path>`.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path


def resolve_blood_bin() -> str:
    env_bin = os.environ.get("BLOOD_BIN")
    if env_bin:
        return env_bin
    for candidate in (
        Path.home() / ".blood" / "bin" / "blood",
        Path("/usr/local/bin/blood"),
    ):
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return "blood"


def first_declaration_line(file_path: Path, start_line: int) -> str:
    if not file_path.is_file():
        return ""
    lines = file_path.read_text(encoding="utf-8").splitlines()
    idx = max(0, start_line - 1)
    for line in lines[idx : min(len(lines), idx + 20)]:
        stripped = line.strip()
        if not stripped or stripped.startswith(("//", "@")):
            continue
        return stripped
    return ""


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Pulse symbol coverage & dead-code gate"
    )
    parser.add_argument(
        "--min-symbol-coverage",
        type=float,
        default=80.0,
        help="Minimum percentage of definitions exercised by tests (default: 80.0)",
    )
    parser.add_argument(
        "--max-dead-private",
        type=int,
        default=0,
        help="Maximum allowed unreachable private definitions (default: 0)",
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=None,
        help="Optional path to write JSON coverage report",
    )
    args = parser.parse_args()

    blood = resolve_blood_bin()
    proc = subprocess.run(
        [blood, "lint", "--dead", "--json"],
        capture_output=True,
        text=True,
        check=False,
    )
    if not proc.stdout.strip():
        sys.stderr.write(
            f"error: `{blood} lint --dead --json` produced no stdout\n{proc.stderr}\n"
        )
        return 2

    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        sys.stderr.write(f"error: failed to parse JSON from blood lint: {exc}\n")
        return 2

    lint_count = int(data.get("count", 0))
    lint_warnings = int(data.get("warnings", 0))
    lint_advice = int(data.get("advice", 0))
    dead_section = data.get("dead") or {}
    dead_items = dead_section.get("dead") or []
    exercised_count = int(dead_section.get("test_only_count", 0))
    exercised_lines = int(dead_section.get("test_only_lines", 0))
    unexercised_lines = int(dead_section.get("dead_lines", 0))

    dead_private: list[dict[str, object]] = []
    unexercised_public: list[dict[str, object]] = []

    for item in dead_items:
        file_rel = str(item.get("file", ""))
        line_no = int(item.get("line", 1))
        decl = first_declaration_line(Path(file_rel), line_no)
        entry = {
            "name": item.get("name", ""),
            "file": file_rel,
            "line": line_no,
            "lines": int(item.get("lines", 0)),
            "decl": decl,
        }
        if decl.startswith("pub "):
            unexercised_public.append(entry)
        else:
            dead_private.append(entry)

    total_symbols = exercised_count + len(dead_items)
    total_lines = exercised_lines + unexercised_lines
    symbol_cov = (
        (100.0 * exercised_count / total_symbols) if total_symbols > 0 else 100.0
    )
    line_cov = (100.0 * exercised_lines / total_lines) if total_lines > 0 else 100.0

    report = {
        "lint_count": lint_count,
        "lint_warnings": lint_warnings,
        "lint_advice": lint_advice,
        "exercised_symbols": exercised_count,
        "total_symbols": total_symbols,
        "symbol_coverage_pct": round(symbol_cov, 2),
        "exercised_lines": exercised_lines,
        "total_lines": total_lines,
        "line_coverage_pct": round(line_cov, 2),
        "dead_private_count": len(dead_private),
        "unexercised_public_count": len(unexercised_public),
        "dead_private": dead_private,
        "unexercised_public": unexercised_public,
        "min_symbol_coverage_pct": args.min_symbol_coverage,
    }

    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    summary_lines = [
        "### Pulse Lint & Reachability Coverage Gate",
        "",
        "| Metric | Value | Threshold | Status |",
        "| :--- | ---: | ---: | :---: |",
        f"| Lint findings | {lint_count} ({lint_warnings}W / {lint_advice}A) | 0 | {'PASS' if lint_count == 0 else 'FAIL'} |",
        f"| Unreachable private defs | {len(dead_private)} | <= {args.max_dead_private} | {'PASS' if len(dead_private) <= args.max_dead_private else 'FAIL'} |",
        f"| Exercised symbols | {exercised_count}/{total_symbols} ({symbol_cov:.1f}%) | >= {args.min_symbol_coverage:.1f}% | {'PASS' if symbol_cov >= args.min_symbol_coverage else 'FAIL'} |",
        f"| Exercised definition lines | {exercised_lines}/{total_lines} ({line_cov:.1f}%) | info | - |",
    ]
    summary_md = "\n".join(summary_lines) + "\n"

    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with Path(step_summary).open("a", encoding="utf-8") as fh:
            fh.write(summary_md)

    print(
        f"lint={lint_count} dead_private={len(dead_private)} "
        f"symbols={exercised_count}/{total_symbols} ({symbol_cov:.1f}%, min={args.min_symbol_coverage:.1f}%) "
        f"lines={exercised_lines}/{total_lines} ({line_cov:.1f}%)"
    )

    failures = 0
    if lint_count > 0:
        sys.stderr.write(f"FAIL: blood lint reported {lint_count} finding(s)\n")
        failures += 1
    if len(dead_private) > args.max_dead_private:
        sys.stderr.write(
            f"FAIL: found {len(dead_private)} unreachable private definition(s):\n"
        )
        for item in dead_private:
            sys.stderr.write(f"  - {item['name']} ({item['file']}:{item['line']})\n")
        failures += 1
    if symbol_cov < args.min_symbol_coverage:
        sys.stderr.write(
            f"FAIL: exercised symbol coverage {symbol_cov:.2f}% is below threshold {args.min_symbol_coverage:.2f}%\n"
        )
        failures += 1

    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
