#!/usr/bin/env python3
"""Reproducible Diggy save/reload consistency check.

Step 1: start a headless multiplayer server on the scenario copy, trigger
        maps.diggy.reload_check.start_prepare() through server stdin, build a
        stateful Diggy snapshot (opened/covers/rooms/jobs/stress/victory/lava/
        demolisher home) and call game.server_save("diggy-m7-reload").
Step 2: run Factorio --test-save on that save with --test-arg diggy_reload_check.
        The Lua module compares semantic snapshots immediately in on_load and
        then verifies pending dig/collapse/lava/victory completions once.

Factorio test scenarios are single-player and game.server_save() is a no-op
there (verified on 2.1.25), hence the headless server preparation step.
"""
from __future__ import annotations

import argparse
import configparser
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

SAVE_NAME = "diggy-m7-reload"


def parse_config(path: Path) -> dict[str, str]:
    parser = configparser.ConfigParser()
    parser.read(path, encoding="utf-8")
    if "path" not in parser:
        raise SystemExit(f"config.ini missing [path]: {path}")
    return {key: parser["path"][key] for key in parser["path"]}


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except FileNotFoundError:
        return ""


def wait_for(path: Path, needles: list[str], timeout: float, proc: subprocess.Popen, failures: list[str]) -> None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        text = read_text(path)
        for failure in failures:
            if failure in text:
                raise RuntimeError(f"prepare failed marker found: {failure}")
        if all(needle in text for needle in needles):
            return
        if proc.poll() is not None:
            raise RuntimeError(f"server exited early with code {proc.returncode}")
        time.sleep(0.1)
    raise TimeoutError(f"timeout waiting for log markers {needles} in {path}")


def start_prepare(args: argparse.Namespace, prepare_log: Path, save_path: Path) -> None:
    paths = parse_config(Path(args.config))
    read_data = Path(paths["read-data"])
    example = read_data / "server-settings.example.json"
    settings = json.loads(example.read_text(encoding="utf-8"))
    settings["auto_pause"] = False
    settings["visibility"] = {"public": False, "lan": False}
    settings["require_user_verification"] = False
    settings["allow_commands"] = "true"
    tmp_settings = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8")
    try:
        json.dump(settings, tmp_settings)
        tmp_settings.close()
        cmd = [
            args.factorio, "--start-server-load-scenario", args.scenario,
            "--port", str(args.port), "--server-settings", tmp_settings.name,
            "-c", args.config,
        ]
        prepare_log.parent.mkdir(parents=True, exist_ok=True)
        with prepare_log.open("w", encoding="utf-8") as out:
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=out, stderr=subprocess.STDOUT, text=True)
            try:
                if save_path.exists():
                    save_path.unlink()
                wait_for(prepare_log, ["Hosting game at"], 20.0, proc, [])
                time.sleep(0.25)
                command = ("/c local m=package.loaded['maps.diggy.reload_check'] or "
                           "package.loaded['__level__/maps/diggy/reload_check.lua']; "
                           "log('[reload-prep] trigger='..tostring(m~=nil)); "
                           "if m then local ok2,e=pcall(m.start_prepare); "
                           "log('[reload-prep] start='..tostring(ok2)..' e='..tostring(e)) end")
                assert proc.stdin is not None
                proc.stdin.write(command + "\n")
                proc.stdin.flush()
                wait_for(prepare_log, ["[diggy-reload] saved save="], 45.0, proc,
                         ["[diggy-reload] prepare failed", "[reload-prep] trigger=false", "[reload-prep] start=false"])
                deadline = time.time() + 10.0
                while time.time() < deadline:
                    if save_path.exists() and zipfile.is_zipfile(save_path):
                        try:
                            with zipfile.ZipFile(save_path) as archive:
                                if archive.testzip() is None:
                                    break
                        except (OSError, zipfile.BadZipFile):
                            pass
                    time.sleep(0.1)
                else:
                    raise TimeoutError(f"save not complete: {save_path}")
                try:
                    proc.stdin.write("/quit\n")
                    proc.stdin.flush()
                except (BrokenPipeError, OSError):
                    pass
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
    finally:
        try:
            os.unlink(tmp_settings.name)
        except OSError:
            pass


def run_reload(args: argparse.Namespace, save_path: Path, reload_log: Path) -> int:
    cmd = [
        args.factorio, "--test-save", str(save_path), "--test-arg", "diggy_reload_check",
        "--test-ticks", str(args.reload_ticks), "-c", args.config,
    ]
    with reload_log.open("w", encoding="utf-8") as out:
        result = subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT, text=True)
    text = read_text(reload_log)
    ok = result.returncode == 0 and "[diggy-reload] 全部通过" in text and "Test passed" in text
    print(f"[reload-verify] test-save exit={result.returncode} log={reload_log}")
    for line in text.splitlines():
        if "[diggy-reload]" in line or "Test passed" in line or "Test failed" in line:
            print(line.strip())
    return 0 if ok else 1


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--factorio", required=True)
    parser.add_argument("--config", required=True)
    parser.add_argument("--scenario", default="world151clean")
    parser.add_argument("--runtime", required=True, help="write-data directory containing saves/")
    parser.add_argument("--logs", required=True, help="directory for prepare/reload logs")
    parser.add_argument("--port", type=int, default=34197)
    parser.add_argument("--reload-ticks", type=int, default=3600)
    args = parser.parse_args(argv[1:])

    logs = Path(args.logs)
    logs.mkdir(parents=True, exist_ok=True)
    prepare_log = logs / "diggy-reload-prepare.log"
    reload_log = logs / "diggy-reload-check.log"
    save_path = Path(args.runtime) / "saves" / f"{SAVE_NAME}.zip"
    save_path.parent.mkdir(parents=True, exist_ok=True)

    try:
        start_prepare(args, prepare_log, save_path)
        print(f"[reload-verify] prepared save={save_path} log={prepare_log}")
    except Exception as exc:
        print(f"[reload-verify] prepare FAILED: {exc}", file=sys.stderr)
        tail = read_text(prepare_log).splitlines()[-30:]
        if tail:
            print("\n".join(tail), file=sys.stderr)
        return 1
    code = run_reload(args, save_path, reload_log)
    if code == 0:
        print("[reload-verify] OK")
    return code


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
