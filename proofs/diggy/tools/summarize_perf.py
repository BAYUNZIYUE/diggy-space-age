#!/usr/bin/env python3
"""Summarize [diggy-perf] queue/timestamp measurements from a Factorio log.

Factorio's Lua sandbox has no wall clock, so per-tick wall time is derived from
the monotonic timestamps Factorio writes at the start of each log line.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

TS_RE = re.compile(r"^\s*([0-9]+\.[0-9]+)\s+Script\b.*\[diggy-perf")
TICK_RE = re.compile(
    r"\[diggy-perf\] tick game_tick=(\d+) queue_before=(\d+) processed=(\d+) queue_after=(\d+) stress_queue=(\d+)"
)
BUILD_RE = re.compile(r"\[diggy-perf\] build tiles=(\d+) chunks=(\d+) queue=(\d+) tick=(\d+)")


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: summarize_perf.py <diggy-perf.log>", file=sys.stderr)
        return 2
    path = Path(argv[1])
    if not path.is_file():
        print(f"missing log: {path}", file=sys.stderr)
        return 2
    ticks = []
    build = None
    phase_ts: dict[str, float] = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        ts_match = TS_RE.match(line)
        if not ts_match:
            continue
        ts = float(ts_match.group(1))
        for name in ("boundary-start", "boundary-done", "build-start"):
            if f"[diggy-perf] phase {name}" in line:
                phase_ts[name] = ts
        m = BUILD_RE.search(line)
        if m:
            build = (ts, *map(int, m.groups()))
        m = TICK_RE.search(line)
        if m:
            game_tick, qb, proc, qa, stress_q = map(int, m.groups())
            ticks.append((ts, game_tick, qb, proc, qa, stress_q))
    if not ticks:
        print("no [diggy-perf] tick lines found", file=sys.stderr)
        return 1
    print("game_tick  log_ts_s  queue_before  processed  queue_after  stress_queue  tick_wall_ms")
    prev_ts = build[0] if build else ticks[0][0]
    total_wall = 0.0
    for ts, game_tick, qb, proc, qa, stress_q in ticks:
        delta_ms = max(0.0, (ts - prev_ts) * 1000.0)
        total_wall += delta_ms
        prev_ts = ts
        print(f"{game_tick:9d}  {ts:8.3f}  {qb:12d}  {proc:9d}  {qa:11d}  {stress_q:12d}  {delta_ms:11.3f}")
    print(f"ticks={len(ticks)} processed={sum(t[3] for t in ticks)} total_drain_wall_ms={total_wall:.3f}")
    if "build-start" in phase_ts and build:
        print(f"build_wall_ms={(build[0] - phase_ts['build-start']) * 1000.0:.3f}")
    if "boundary-start" in phase_ts and "boundary-done" in phase_ts:
        print(f"boundary_wall_ms={(phase_ts['boundary-done'] - phase_ts['boundary-start']) * 1000.0:.3f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
