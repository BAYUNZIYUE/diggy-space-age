#!/usr/bin/env python3
"""Compare Lua [diggy-vector] log lines against Lean vectors.jsonl, line by line.

Usage:
  python3 proofs/diggy/tools/compare_vectors.py <diggy_check.log> [vectors.jsonl]

Exit code 0 only when the log contains exactly the same canonical JSON lines in
the same order as proofs/diggy/vectors/vectors.jsonl.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

DEFAULT_VECTORS = Path(__file__).resolve().parents[1] / "vectors" / "vectors.jsonl"
LINE_RE = re.compile(r"\[diggy-vector\]\s+(\{.*\})\s*$")


def read_expected(path: Path) -> list[str]:
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines:
        raise SystemExit(f"expected vectors file is empty: {path}")
    for index, line in enumerate(lines, 1):
        try:
            json.loads(line)
        except json.JSONDecodeError as exc:
            raise SystemExit(f"invalid JSON in {path}:{index}: {exc}")
    return lines


def read_actual(path: Path) -> list[str]:
    lines: list[str] = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = LINE_RE.search(line)
        if match:
            lines.append(match.group(1).strip())
    return lines


def main(argv: list[str]) -> int:
    if len(argv) not in (2, 3):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    log_path = Path(argv[1])
    vectors_path = Path(argv[2]) if len(argv) == 3 else DEFAULT_VECTORS
    if not log_path.is_file():
        print(f"[diggy-vector-compare] missing log: {log_path}", file=sys.stderr)
        return 2
    if not vectors_path.is_file():
        print(f"[diggy-vector-compare] missing vectors: {vectors_path}", file=sys.stderr)
        return 2

    expected = read_expected(vectors_path)
    actual = read_actual(log_path)
    limit = min(len(expected), len(actual))
    mismatches = 0
    for index in range(limit):
        if actual[index] != expected[index]:
            mismatches += 1
            if mismatches <= 5:
                print(f"line {index + 1} mismatch:")
                print(f"  expected: {expected[index]}")
                print(f"  actual:   {actual[index]}")
                try:
                    exp_obj = json.loads(expected[index])
                    act_obj = json.loads(actual[index])
                    if exp_obj != act_obj:
                        print("  note: parsed JSON values differ")
                except json.JSONDecodeError:
                    print("  note: actual line is not valid JSON")
    if len(actual) != len(expected):
        mismatches += 1
        print(f"line count mismatch: expected {len(expected)}, actual {len(actual)}")
    if mismatches:
        print(f"[diggy-vector-compare] FAIL ({len(actual)}/{len(expected)} lines, {mismatches} mismatches)")
        return 1
    print(f"[diggy-vector-compare] OK: {len(actual)} lines match {vectors_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
