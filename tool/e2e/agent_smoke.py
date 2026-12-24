#!/usr/bin/env python3
"""End-to-end smoke test for the Arrmate local Agent API (Linux debug build).

Workflow:
1. Builds `flutter build linux --debug -t lib/main_agent.dart --dart-define=ARRMATE_AGENT_API=true`
   (unless `--skip-build` is passed).
2. Creates isolated temporary `HOME` and `XDG_*` directories and removes any
   stale `ARRMATE_AGENT_INFO_FILE`.
3. Starts a fresh `tool/e2e/mock/server.py` instance (separate from `check_api.py`).
4. Launches the compiled Linux debug binary under `xvfb-run` with
   `ARRMATE_AGENT_INFO_FILE` and `ARRMATE_AGENT_LOCALE=en`.
5. Polls for the connection file and `GET /v1/health` (`ready == true`).
6. Exercises authentication guards, `instances.add` (all 4 lab services),
   navigation across all 5 tabs, Settings redaction, library/activity reads,
   Activity subtabs, `torrents.pause` / `torrents.resume` with settle, and
   2-step `torrents.delete` with `confirmToken`.
7. Restarts the app binary with the EXACT SAME temporary `HOME` and `XDG_*`
   to verify post-PR #72 Linux `chmod 600` credential vault persistence.

Uses only the Python standard library.
"""

from __future__ import annotations

import argparse
import http.client
import json
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_BINARY = (
    REPO_ROOT / "build" / "linux" / "x64" / "debug" / "bundle" / "arrmate"
)
MOCK_SERVER = REPO_ROOT / "tool" / "e2e" / "mock" / "server.py"
SENTINEL = "arrmate-agent-v1"

LAB_PORTS = {
    "radarr": 7878,
    "sonarr": 8989,
    "prowlarr": 9696,
    "qbit": 8080,
    "jellyfin": 8096,
}

FORBIDDEN_SECRET_SNIPPETS = (
    "arrmate-radarr",
    "arrmate-sonarr",
    "arrmate-jellyfin",
    "adminarr",
    "magnet:?",
)


class SmokeFailure(RuntimeError):
    """Raised when a smoke step fails."""


class AgentClient:
    """Bounded HTTP client for the local Arrmate agent server."""

    def __init__(self, port: int, token: str) -> None:
        self.port = port
        self.token = token

    def raw_request(
        self,
        method: str,
        path: str,
        *,
        body: Any = None,
        headers: dict[str, str] | None = None,
        auth: bool = True,
        host: str | None = None,
    ) -> tuple[int, dict[str, str], Any]:
        outgoing: dict[str, str] = {
            "Host": host or f"127.0.0.1:{self.port}",
        }
        if auth:
            outgoing["Authorization"] = f"Bearer {self.token}"
        payload: bytes | None = None
        if body is not None:
            payload = json.dumps(body).encode("utf-8")
            outgoing["Content-Type"] = "application/json"
        if headers:
            outgoing.update(headers)

        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        try:
            conn.request(method, path, body=payload, headers=outgoing)
            resp = conn.getresponse()
            raw = resp.read()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            decoded = json.loads(raw.decode("utf-8")) if raw else None
            return resp.status, resp_headers, decoded
        finally:
            conn.close()

    def get(self, path: str) -> dict[str, Any]:
        status, headers, data = self.raw_request("GET", path)
        if headers.get("x-arrmate-agent") != SENTINEL:
            raise SmokeFailure(
                f"GET {path} missing {SENTINEL} header: {headers}"
            )
        if status != 200 or not isinstance(data, dict):
            raise SmokeFailure(f"GET {path} returned HTTP {status}: {data}")
        return data

    def action(
        self,
        name: str,
        params: dict[str, Any] | None = None,
        *,
        expected_status: int = 200,
    ) -> dict[str, Any]:
        status, headers, data = self.raw_request(
            "POST",
            f"/v1/actions/{name}",
            body=params or {},
        )
        if headers.get("x-arrmate-agent") != SENTINEL:
            raise SmokeFailure(
                f"POST /v1/actions/{name} missing {SENTINEL} header: {headers}"
            )
        if status != expected_status or not isinstance(data, dict):
            raise SmokeFailure(
                f"POST /v1/actions/{name} expected HTTP {expected_status}, "
                f"got {status}: {data}"
            )
        return data


def assert_no_secrets(payload: Any, context: str) -> None:
    serialized = json.dumps(payload)
    for snippet in FORBIDDEN_SECRET_SNIPPETS:
        if snippet in serialized:
            raise SmokeFailure(
                f"Secret/prohibited value ({snippet!r}) leaked in {context}"
            )


def wait_for_lab(timeout: float = 30.0) -> None:
    deadline = time.monotonic() + timeout
    while True:
        try:
            for role, port in LAB_PORTS.items():
                path = (
                    "/api/v2/app/version"
                    if role == "qbit"
                    else "/System/Info/Public"
                    if role == "jellyfin"
                    else "/ping"
                )
                headers = (
                    {"Authorization": "Bearer arrmate-qbit"}
                    if role == "qbit"
                    else {}
                )
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                try:
                    conn.request("GET", path, headers=headers)
                    resp = conn.getresponse()
                    resp.read()
                    if resp.status != 200:
                        raise RuntimeError(f"{role} returned {resp.status}")
                finally:
                    conn.close()
            return
        except Exception:
            if time.monotonic() >= deadline:
                raise SmokeFailure("Media lab mock did not become ready in time")
            time.sleep(0.5)


def wait_for_info_file(
    info_file: Path,
    app_proc: subprocess.Popen[bytes],
    timeout: float = 45.0,
) -> tuple[int, str]:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if app_proc.poll() is not None:
            raise SmokeFailure(
                f"Arrmate exited prematurely with code {app_proc.returncode}"
            )
        if info_file.exists():
            try:
                content = json.loads(info_file.read_text(encoding="utf-8"))
                port = int(content["port"])
                token = str(content["token"])
                if port > 0 and len(token) >= 32:
                    return port, token
            except (ValueError, KeyError, OSError):
                pass
        time.sleep(0.25)
    raise SmokeFailure(
        f"Timed out waiting for agent info file at {info_file}"
    )


def wait_for_health_ready(
    client: AgentClient,
    timeout: float = 30.0,
) -> dict[str, Any]:
    deadline = time.monotonic() + timeout
    last: dict[str, Any] | None = None
    while time.monotonic() < deadline:
        try:
            last = client.get("/v1/health")
            if last.get("ok") is True and last.get("ready") is True:
                return last
        except Exception:
            pass
        time.sleep(0.25)
    raise SmokeFailure(f"Agent /v1/health did not become ready: {last}")


def launch_app(
    binary: Path,
    env: dict[str, str],
    log_handle: Any,
    *,
    use_xvfb: bool,
) -> subprocess.Popen[bytes]:
    cmd: list[str] = []
    if use_xvfb:
        xvfb = shutil.which("xvfb-run")
        if not xvfb:
            raise SmokeFailure("xvfb-run is required when DISPLAY is not set")
        cmd.extend([xvfb, "-a", "--server-args=-screen 0 1280x800x24"])
    cmd.append(str(binary))
    return subprocess.Popen(
        cmd,
        cwd=str(REPO_ROOT),
        env=env,
        stdout=log_handle,
        stderr=subprocess.STDOUT,
    )


def stop_process(proc: subprocess.Popen[bytes] | None, timeout: float = 15.0) -> None:
    if proc is None or proc.poll() is not None:
        return
    try:
        proc.send_signal(signal.SIGTERM)
        proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait(timeout=5)


def build_linux_debug() -> Path:
    cmd = [
        "flutter",
        "build",
        "linux",
        "--debug",
        "-t",
        "lib/main_agent.dart",
        "--dart-define=ARRMATE_AGENT_API=true",
    ]
    print(f"==> Running: {' '.join(cmd)}", flush=True)
    subprocess.run(cmd, cwd=str(REPO_ROOT), check=True)
    if not DEFAULT_BINARY.is_file():
        raise SmokeFailure(f"Expected binary not found at {DEFAULT_BINARY}")
    return DEFAULT_BINARY


def find_vault_key_file(search_root: Path) -> Path | None:
    for candidate in search_root.rglob("credential_vault.key"):
        if candidate.is_file():
            return candidate
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--skip-build",
        action="store_true",
        help="Skip `flutter build linux --debug` and use an existing binary.",
    )
    parser.add_argument(
        "--binary",
        type=Path,
        default=DEFAULT_BINARY,
        help="Path to the compiled Linux debug binary.",
    )
    parser.add_argument(
        "--no-xvfb",
        action="store_true",
        help="Run directly against the active DISPLAY instead of xvfb-run.",
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=None,
        help="Optional path to write a step-by-step JSON evidence report.",
    )
    parser.add_argument(
        "--app-log",
        type=Path,
        default=None,
        help="Optional path to save Arrmate stdout/stderr logs.",
    )
    parser.add_argument(
        "--mock-log",
        type=Path,
        default=None,
        help="Optional path to save mock media lab logs.",
    )
    args = parser.parse_args()

    steps: list[dict[str, Any]] = []

    def record(name: str, details: dict[str, Any]) -> None:
        steps.append({"step": name, "status": "PASS", "details": details})
        print(f"[PASS] {name}", flush=True)

    binary = args.binary if args.skip_build else build_linux_debug()
    if not binary.is_file():
        raise SmokeFailure(f"Binary not found: {binary}")

    temp_root = Path(tempfile.mkdtemp(prefix="arrmate-agent-smoke-"))
    mock_proc: subprocess.Popen[bytes] | None = None
    app_proc: subprocess.Popen[bytes] | None = None
    app_log_path = args.app_log or (temp_root / "app.log")
    mock_log_path = args.mock_log or (temp_root / "mock.log")
    info_file = temp_root / "agent" / "info.json"

    home_dir = temp_root / "home"
    xdg_config = temp_root / "xdg_config"
    xdg_data = temp_root / "xdg_data"
    xdg_cache = temp_root / "xdg_cache"
    xdg_state = temp_root / "xdg_state"
    for directory in (home_dir, xdg_config, xdg_data, xdg_cache, xdg_state):
        directory.mkdir(parents=True, exist_ok=True)

    app_env = os.environ.copy()
    app_env.pop("DBUS_SESSION_BUS_ADDRESS", None)
    app_env.update(
        {
            "HOME": str(home_dir),
            "XDG_CONFIG_HOME": str(xdg_config),
            "XDG_DATA_HOME": str(xdg_data),
            "XDG_CACHE_HOME": str(xdg_cache),
            "XDG_STATE_HOME": str(xdg_state),
            "ARRMATE_AGENT_INFO_FILE": str(info_file),
            "ARRMATE_AGENT_LOCALE": "en",
        }
    )

    use_xvfb = not args.no_xvfb and not os.environ.get("DISPLAY")

    try:
        # Remove stale info file if present.
        if info_file.exists():
            info_file.unlink()

        # Start fresh mock media lab.
        with mock_log_path.open("wb") as mock_log:
            mock_proc = subprocess.Popen(
                [sys.executable, str(MOCK_SERVER)],
                cwd=str(REPO_ROOT),
                stdout=mock_log,
                stderr=subprocess.STDOUT,
            )
            wait_for_lab()
            record("start_mock_lab", {"ports": LAB_PORTS})

            # Launch Arrmate (Run #1).
            with app_log_path.open("ab") as app_log:
                app_proc = launch_app(binary, app_env, app_log, use_xvfb=use_xvfb)
                port, token_1 = wait_for_info_file(info_file, app_proc)
                info_mode = stat.S_IMODE(info_file.stat().st_mode)
                if info_mode != 0o600:
                    raise SmokeFailure(
                        f"Expected info file mode 0600, got {oct(info_mode)}"
                    )
                client = AgentClient(port, token_1)
                health = wait_for_health_ready(client)
                record("boot_and_health", {"port": port, "health": health})

                # Security checks: unauthenticated -> 401; Origin -> 403.
                status_unauth, _, _ = client.raw_request(
                    "GET", "/v1/state", auth=False
                )
                if status_unauth != 401:
                    raise SmokeFailure(
                        f"Expected 401 without auth, got {status_unauth}"
                    )
                status_origin, _, _ = client.raw_request(
                    "GET",
                    "/v1/state",
                    headers={"Origin": "https://evil.example"},
                )
                if status_origin != 403:
                    raise SmokeFailure(
                        f"Expected 403 with Origin header, got {status_origin}"
                    )
                record(
                    "security_guards",
                    {"unauthStatus": status_unauth, "originStatus": status_origin},
                )

                # Action catalog.
                catalog = client.get("/v1/actions")
                action_names = [a["name"] for a in catalog.get("actions", [])]
                if "torrents.delete" not in action_names:
                    raise SmokeFailure("Catalog missing torrents.delete")
                record("actions_catalog", {"count": len(action_names)})

                # Add all 4 lab instances via instances.add.
                instances_to_add = [
                    {
                        "type": "radarr",
                        "label": "Lab Radarr",
                        "url": "http://127.0.0.1:7878",
                        "apiKey": "arrmate-radarr",
                    },
                    {
                        "type": "sonarr",
                        "label": "Lab Sonarr",
                        "url": "http://127.0.0.1:8989",
                        "apiKey": "arrmate-sonarr",
                    },
                    {
                        "type": "qbittorrent",
                        "label": "Lab qBittorrent",
                        "url": "http://127.0.0.1:8080",
                        "username": "admin",
                        "password": "adminarr",
                    },
                    {
                        "type": "jellyfin",
                        "label": "Lab Jellyfin",
                        "url": "http://127.0.0.1:8096",
                        "username": "arrmate",
                        "password": "arrmate-jellyfin",
                    },
                ]
                added_ids: dict[str, str] = {}
                for payload in instances_to_add:
                    resp = client.action("instances.add", payload)
                    assert_no_secrets(resp, f"instances.add({payload['type']})")
                    added_ids[payload["type"]] = resp["result"]["instance"]["id"]
                record("instances_add", {"addedTypes": sorted(added_ids.keys())})

                # Navigate all 5 tabs and verify Settings text redaction.
                for tab in ("movies", "series", "calendar", "activity", "settings"):
                    nav = client.action("navigate.tab", {"tab": tab})
                    if nav["state"]["tab"] != tab:
                        raise SmokeFailure(
                            f"Expected tab {tab}, got {nav['state']['tab']}"
                        )
                    if tab == "settings":
                        semantics = nav["state"]["semantics"]
                        if semantics["textAllowed"] is not False or semantics["nodes"]:
                            raise SmokeFailure(
                                f"Settings semantics leaked text: {semantics}"
                            )
                record("navigate_all_tabs", {"settingsTextAllowed": False})

                # Read actions across all services.
                movies = client.action("movies.list")["result"]
                series = client.action("series.list")["result"]
                calendar = client.action("calendar.list")["result"]
                queue = client.action("queue.list")["result"]
                watching = client.action("watching.list")["result"]
                history = client.action("history.list", {"page": 1, "pageSize": 10})[
                    "result"
                ]
                torrents = client.action("torrents.list")["result"]
                assert_no_secrets(torrents, "torrents.list")

                if movies["total"] < 4 or series["total"] < 2 or torrents["total"] < 1:
                    raise SmokeFailure(
                        f"Unexpected counts: movies={movies['total']} "
                        f"series={series['total']} torrents={torrents['total']}"
                    )
                record(
                    "read_actions",
                    {
                        "movies": movies["total"],
                        "series": series["total"],
                        "calendar": calendar["total"],
                        "queue": queue["total"],
                        "watchingContinue": len(watching["continueWatching"]),
                        "history": history["total"],
                        "torrents": torrents["total"],
                    },
                )

                # Switch Activity subtabs by name.
                for subtab in ("queue", "history", "torrents"):
                    sub = client.action("activity.subtab", {"subtab": subtab})
                    if sub["result"]["subtab"] != subtab:
                        raise SmokeFailure(f"Failed to switch to subtab {subtab}")
                if watching["continueWatching"] or watching["nextUp"]:
                    sub = client.action("activity.subtab", {"subtab": "watching"})
                    if sub["result"]["subtab"] != "watching":
                        raise SmokeFailure("Failed to switch to watching subtab")
                record("activity_subtabs", {"ok": True})

                # Pause and resume a downloading torrent with settle check.
                downloading = next(
                    (t for t in torrents["items"] if not t["isPaused"]),
                    torrents["items"][0],
                )
                target_hash = downloading["hash"]
                paused = client.action("torrents.pause", {"hashes": [target_hash]})[
                    "result"
                ]
                if not paused["settled"]:
                    raise SmokeFailure(f"torrents.pause did not settle: {paused}")
                resumed = client.action("torrents.resume", {"hashes": [target_hash]})[
                    "result"
                ]
                if not resumed["settled"]:
                    raise SmokeFailure(f"torrents.resume did not settle: {resumed}")
                record(
                    "torrents_pause_resume",
                    {
                        "hash": target_hash,
                        "pauseAttempts": paused["attempts"],
                        "resumeAttempts": resumed["attempts"],
                    },
                )

                # Two-step bulk delete with confirmToken.
                delete_target = torrents["items"][-1]["hash"]
                before_count = torrents["total"]
                step1 = client.action("torrents.delete", {"hashes": [delete_target]})[
                    "result"
                ]
                if not step1.get("requiresConfirmation") or not step1.get(
                    "confirmToken"
                ):
                    raise SmokeFailure(f"Step 1 did not issue confirmToken: {step1}")
                after_step1 = client.action("torrents.list")["result"]["total"]
                if after_step1 != before_count:
                    raise SmokeFailure(
                        "Step 1 mutated qBittorrent before confirmation!"
                    )

                step2 = client.action(
                    "torrents.delete",
                    {
                        "hashes": [delete_target],
                        "confirmToken": step1["confirmToken"],
                        "seedingAction": "deleteAll",
                    },
                )["result"]
                if delete_target not in [h.lower() for h in step2["deletedHashes"]]:
                    raise SmokeFailure(f"Step 2 did not delete torrent: {step2}")
                record(
                    "torrents_bulk_delete_two_step",
                    {"deletedHashes": step2["deletedHashes"]},
                )

                # Stop Run #1 cleanly and verify info file cleanup + vault key chmod 600.
                stop_process(app_proc)
                app_proc = None
                if info_file.exists():
                    raise SmokeFailure(
                        "Agent info file was not removed on graceful shutdown"
                    )

                key_file = find_vault_key_file(temp_root)
                if key_file is None:
                    raise SmokeFailure(
                        f"Linux credential_vault.key was not created under {temp_root}"
                    )
                key_mode = stat.S_IMODE(key_file.stat().st_mode)
                if key_mode != 0o600:
                    raise SmokeFailure(
                        f"Expected vault key mode 0600, got {oct(key_mode)}"
                    )
                record(
                    "vault_key_file_chmod_600",
                    {"mode": oct(key_mode), "fileName": key_file.name},
                )

                # Run #2: Restart binary with the EXACT SAME HOME / XDG_* and
                # verify persisted encrypted credentials still load and work.
                app_proc = launch_app(binary, app_env, app_log, use_xvfb=use_xvfb)
                port_2, token_2 = wait_for_info_file(info_file, app_proc)
                if token_2 == token_1:
                    raise SmokeFailure(
                        "Restart reused the same ephemeral bearer token!"
                    )
                client_2 = AgentClient(port_2, token_2)
                health_2 = wait_for_health_ready(client_2)
                state_2 = client_2.get("/v1/state")
                active = state_2["providers"]["instances"]["active"]
                for service_type in ("radarr", "sonarr", "qbittorrent", "jellyfin"):
                    entry = active.get(service_type)
                    if not entry or entry.get("credentialsUnreadable") is not False:
                        raise SmokeFailure(
                            f"Instance {service_type} unreadable after restart: {entry}"
                        )
                movies_after = client_2.action("movies.list")["result"]
                torrents_after = client_2.action("torrents.list")["result"]
                if movies_after["total"] < 4 or torrents_after["total"] != before_count - 1:
                    raise SmokeFailure(
                        "Post-restart reads did not match persisted state: "
                        f"movies={movies_after['total']} torrents={torrents_after['total']}"
                    )
                record(
                    "restart_vault_persistence",
                    {
                        "health": health_2,
                        "moviesAfterRestart": movies_after["total"],
                        "torrentsAfterRestart": torrents_after["total"],
                    },
                )

        if args.report:
            args.report.write_text(
                json.dumps({"ok": True, "steps": steps}, indent=2) + "\n",
                encoding="utf-8",
            )
        print("ALL AGENT SMOKE CHECKS PASSED.", flush=True)
        return 0
    except Exception as exc:
        print(f"[FAIL] {exc}", file=sys.stderr, flush=True)
        if args.report:
            args.report.write_text(
                json.dumps(
                    {"ok": False, "error": str(exc), "steps": steps},
                    indent=2,
                )
                + "\n",
                encoding="utf-8",
            )
        return 1
    finally:
        stop_process(app_proc)
        stop_process(mock_proc)
        shutil.rmtree(temp_root, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
