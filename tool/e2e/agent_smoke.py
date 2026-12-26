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
   navigation across all 5 tabs, navigation route guards and back navigation,
   Settings redaction, library/activity reads, Activity subtabs,
   `torrents.pause` / `torrents.resume` with settle, single-torrent and bulk
   two-step removals with `confirmToken` (including mismatch/reuse rejections),
   queue removal, and qBittorrent authentication lock / `torrents.retryAuth`.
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


def set_mock_qbit_auth(
    reject: bool,
    *,
    reset_attempts: bool = True,
) -> dict[str, Any]:
    """Toggle qBittorrent authentication rejection in the lab mock.

    Returns the mock's observed auth state, including how many login POSTs it
    saw since the last reset. Used to prove the cached auth lock avoids login
    retries until `torrents.retryAuth` clears it.
    """
    payload = json.dumps(
        {"rejectAuth": reject, "resetAttempts": reset_attempts}
    ).encode("utf-8")
    conn = http.client.HTTPConnection(
        "127.0.0.1", LAB_PORTS["qbit"], timeout=5
    )
    try:
        conn.request(
            "POST",
            "/__lab/qbit-auth",
            body=payload,
            headers={"Content-Type": "application/json"},
        )
        resp = conn.getresponse()
        raw = resp.read()
        if resp.status != 200:
            raise SmokeFailure(
                f"Mock qBittorrent auth control returned HTTP {resp.status}: "
                f"{raw!r}"
            )
        return json.loads(raw.decode("utf-8"))
    finally:
        conn.close()


def get_mock_qbit_auth() -> dict[str, Any]:
    """Read qBittorrent auth rejection state and login attempt count."""
    conn = http.client.HTTPConnection(
        "127.0.0.1", LAB_PORTS["qbit"], timeout=5
    )
    try:
        conn.request("GET", "/__lab/qbit-auth")
        resp = conn.getresponse()
        raw = resp.read()
        if resp.status != 200:
            raise SmokeFailure(
                f"Mock qBittorrent auth state returned HTTP {resp.status}: "
                f"{raw!r}"
            )
        return json.loads(raw.decode("utf-8"))
    finally:
        conn.close()


def write_report(path: Path, payload: dict[str, Any]) -> None:
    """Write a JSON evidence report, creating missing parent directories."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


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


def _free_display_number() -> int:
    for number in range(99, 200):
        if not Path(f"/tmp/.X{number}-lock").exists():
            return number
    raise SmokeFailure("No free Xvfb display number is available")


def _wait_for_xvfb(display: int, proc: subprocess.Popen[bytes], timeout: float = 10.0) -> None:
    lock = Path(f"/tmp/.X{display}-lock")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise SmokeFailure(f"Xvfb exited before display :{display} became ready")
        if lock.exists():
            return
        time.sleep(0.1)
    raise SmokeFailure(f"Xvfb display :{display} did not become ready")


def launch_app(
    binary: Path,
    env: dict[str, str],
    log_handle: Any,
    *,
    use_xvfb: bool,
) -> subprocess.Popen[bytes]:
    launch_env = dict(env)
    xvfb_proc: subprocess.Popen[bytes] | None = None
    try:
        if use_xvfb:
            xvfb = shutil.which("Xvfb")
            if not xvfb:
                raise SmokeFailure("Xvfb is required when DISPLAY is not set")
            display = _free_display_number()
            xvfb_proc = subprocess.Popen(
                [
                    xvfb,
                    f":{display}",
                    "-screen",
                    "0",
                    "1280x800x24",
                    "-nolisten",
                    "tcp",
                ],
                stdout=log_handle,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
            _wait_for_xvfb(display, xvfb_proc)
            launch_env["DISPLAY"] = f":{display}"
        proc = subprocess.Popen(
            [str(binary)],
            cwd=str(REPO_ROOT),
            env=launch_env,
            stdout=log_handle,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
    except Exception:
        stop_process(xvfb_proc)
        raise
    proc.xvfb_proc = xvfb_proc  # type: ignore[attr-defined]
    return proc


def stop_process(proc: subprocess.Popen[bytes] | None, timeout: float = 15.0) -> None:
    """Ask [proc] to exit with SIGTERM, then force-kill on timeout."""
    if proc is None or proc.poll() is not None:
        xvfb_proc = getattr(proc, "xvfb_proc", None) if proc is not None else None
        if xvfb_proc is not None:
            stop_process(xvfb_proc, timeout=timeout)
            proc.xvfb_proc = None  # type: ignore[attr-defined]
        return
    try:
        proc.send_signal(signal.SIGTERM)
        proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait(timeout=5)
    xvfb_proc = getattr(proc, "xvfb_proc", None)
    if xvfb_proc is not None:
        stop_process(xvfb_proc, timeout=timeout)
        proc.xvfb_proc = None  # type: ignore[attr-defined]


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
        binary = args.binary if args.skip_build else build_linux_debug()
        if not binary.is_file():
            raise SmokeFailure(f"Binary not found: {binary}")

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

                # navigate.route rejects /player with forbiddenRoute; allowed
                # routes navigate and navigate.back pops the pushed route.
                forbidden = client.action(
                    "navigate.route",
                    {"route": "/player"},
                    expected_status=400,
                )
                if forbidden.get("code") != "forbiddenRoute":
                    raise SmokeFailure(
                        "navigate.route(/player) did not return "
                        f"forbiddenRoute: {forbidden}"
                    )
                assert_no_secrets(forbidden, "navigate.route(/player)")
                direct = client.action(
                    "navigate.route",
                    {"route": "/movies"},
                )["result"]
                if direct.get("route") != "/movies":
                    raise SmokeFailure(
                        f"navigate.route(/movies) returned {direct}"
                    )
                pushed = client.action(
                    "navigate.route",
                    {"route": "/settings/system-management", "push": True},
                )["result"]
                if pushed.get("route") != "/settings/system-management":
                    raise SmokeFailure(
                        "navigate.route push did not reach nested route: "
                        f"{pushed}"
                    )
                popped = client.action("navigate.back")["result"]
                if (
                    popped.get("popped") is not True
                    or popped.get("route") != "/movies"
                ):
                    raise SmokeFailure(
                        f"navigate.back did not pop to /movies: {popped}"
                    )
                root_back = client.action("navigate.back")["result"]
                if (
                    root_back.get("popped") is not False
                    or root_back.get("route") != "/movies"
                ):
                    raise SmokeFailure(
                        "navigate.back at the root should not pop: "
                        f"{root_back}"
                    )
                record(
                    "navigation_guards",
                    {
                        "forbiddenRoute": forbidden.get("code"),
                        "pushedRoute": pushed.get("route"),
                        "popped": popped,
                        "rootBack": root_back,
                    },
                )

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

                # qBittorrent authentication lock: rejected credentials lock
                # the agent until torrents.retryAuth succeeds, and the cached
                # lock must not keep retrying logins in the meantime.
                set_mock_qbit_auth(True, reset_attempts=True)
                first_locked = client.action(
                    "torrents.list",
                    {"refresh": True},
                    expected_status=502,
                )
                if (
                    first_locked.get("code") != "upstreamUnauthorized"
                    or (first_locked.get("details") or {}).get("cachedAuthLock")
                    is not True
                ):
                    raise SmokeFailure(
                        "torrents.list did not report cached auth lock: "
                        f"{first_locked}"
                    )
                assert_no_secrets(first_locked, "torrents.list auth lock")
                set_mock_qbit_auth(True, reset_attempts=True)
                second_locked = client.action(
                    "torrents.list",
                    {"refresh": True},
                    expected_status=502,
                )
                if (
                    second_locked.get("code") != "upstreamUnauthorized"
                    or (second_locked.get("details") or {}).get("cachedAuthLock")
                    is not True
                ):
                    raise SmokeFailure(
                        "Cached auth lock did not persist: "
                        f"{second_locked}"
                    )
                while_locked = get_mock_qbit_auth()
                if while_locked["loginAttempts"] != 0:
                    raise SmokeFailure(
                        "Cached auth lock still attempted qBittorrent login: "
                        f"{while_locked}"
                    )
                set_mock_qbit_auth(False, reset_attempts=True)
                retried = client.action("torrents.retryAuth")["result"]
                if (
                    retried.get("retried") is not True
                    or retried.get("instanceId") != added_ids["qbittorrent"]
                    or retried.get("total") != len(retried.get("items") or [])
                ):
                    raise SmokeFailure(
                        f"torrents.retryAuth returned unexpected result: {retried}"
                    )
                after_retry = get_mock_qbit_auth()
                if after_retry["loginAttempts"] != 1:
                    raise SmokeFailure(
                        "torrents.retryAuth did not perform exactly one login: "
                        f"{after_retry}"
                    )
                post_retry = client.action("torrents.list")["result"]
                if post_retry["total"] != retried["total"]:
                    raise SmokeFailure(
                        "torrents.list still disagrees after retryAuth: "
                        f"{post_retry['total']} != {retried['total']}"
                    )
                after_retry_list = get_mock_qbit_auth()
                if after_retry_list["loginAttempts"] != 1:
                    raise SmokeFailure(
                        "Successful session kept logging in after retryAuth: "
                        f"{after_retry_list}"
                    )
                record(
                    "qbittorrent_auth_lock_retry",
                    {
                        "lockedCode": first_locked.get("code"),
                        "cachedLockLoginAttempts": while_locked["loginAttempts"],
                        "retryLoginAttempts": after_retry["loginAttempts"],
                        "torrentsAfterRetry": retried["total"],
                    },
                )

                # Two-step queue removal with confirmToken.
                queue_before = client.action("queue.list")["result"]
                queue_target = next(
                    (
                        item
                        for item in queue_before["items"]
                        if item.get("instanceId")
                    ),
                    None,
                )
                if queue_target is None:
                    raise SmokeFailure("queue.list returned no removable item")
                q_id = queue_target["id"]
                q_instance_id = queue_target["instanceId"]
                q_flags = {
                    "removeFromClient": True,
                    "blocklist": False,
                    "skipRedownload": False,
                }
                queue_step1 = client.action(
                    "queue.remove",
                    {
                        "id": q_id,
                        "instanceId": q_instance_id,
                        **q_flags,
                    },
                )["result"]
                queue_token = queue_step1.get("confirmToken")
                if not queue_step1.get("requiresConfirmation") or not queue_token:
                    raise SmokeFailure(
                        f"queue.remove step 1 did not issue token: {queue_step1}"
                    )
                queue_after_step1 = client.action("queue.list")["result"]
                if not any(
                    item["id"] == q_id and item.get("instanceId") == q_instance_id
                    for item in queue_after_step1["items"]
                ):
                    raise SmokeFailure(
                        "queue.remove step 1 mutated the queue before confirmation"
                    )
                queue_step2 = client.action(
                    "queue.remove",
                    {
                        "id": q_id,
                        "instanceId": q_instance_id,
                        "confirmToken": queue_token,
                        **q_flags,
                    },
                )["result"]
                if (
                    queue_step2.get("confirmed") is not True
                    or queue_step2.get("removedId") != q_id
                    or queue_step2.get("instanceId") != q_instance_id
                ):
                    raise SmokeFailure(
                        f"queue.remove step 2 did not remove item: {queue_step2}"
                    )
                queue_after = client.action("queue.list")["result"]
                if any(
                    item["id"] == q_id and item.get("instanceId") == q_instance_id
                    for item in queue_after["items"]
                ):
                    raise SmokeFailure(
                        "queue.remove left the target item in the queue"
                    )
                record(
                    "queue_remove_two_step",
                    {
                        "id": q_id,
                        "instanceId": q_instance_id,
                        "queueBefore": queue_before["total"],
                        "queueAfter": queue_after["total"],
                    },
                )

                # Two-step single torrent removal; diverging params burn the
                # token, and a consumed token cannot be replayed.
                single_before = client.action(
                    "torrents.list", {"refresh": True}
                )["result"]
                if single_before["total"] < 2:
                    raise SmokeFailure(
                        "Not enough torrents to verify single removal: "
                        f"{single_before['total']}"
                    )
                single_target = single_before["items"][-1]["hash"]
                single_step1 = client.action(
                    "torrents.remove",
                    {"hash": single_target, "deleteFiles": True},
                )["result"]
                single_token = single_step1.get("confirmToken")
                if not single_step1.get("requiresConfirmation") or not single_token:
                    raise SmokeFailure(
                        "torrents.remove step 1 did not issue token: "
                        f"{single_step1}"
                    )
                single_after_step1 = client.action("torrents.list")["result"]
                if single_after_step1["total"] != single_before["total"]:
                    raise SmokeFailure(
                        "torrents.remove step 1 mutated qBittorrent before "
                        "confirmation"
                    )
                single_mismatch = client.action(
                    "torrents.remove",
                    {
                        "hash": single_target,
                        "deleteFiles": False,
                        "confirmToken": single_token,
                    },
                    expected_status=409,
                )
                if single_mismatch.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "torrents.remove parameter mismatch did not return "
                        f"confirmTokenMismatch: {single_mismatch}"
                    )
                single_burned = client.action(
                    "torrents.remove",
                    {
                        "hash": single_target,
                        "deleteFiles": True,
                        "confirmToken": single_token,
                    },
                    expected_status=409,
                )
                if single_burned.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "Mismatched torrents.remove token was not burned: "
                        f"{single_burned}"
                    )
                single_step1b = client.action(
                    "torrents.remove",
                    {"hash": single_target, "deleteFiles": True},
                )["result"]
                single_token_b = single_step1b.get("confirmToken")
                if not single_token_b:
                    raise SmokeFailure(
                        "Second torrents.remove step 1 issued no token"
                    )
                single_step2 = client.action(
                    "torrents.remove",
                    {
                        "hash": single_target,
                        "deleteFiles": True,
                        "confirmToken": single_token_b,
                    },
                )["result"]
                if (
                    single_step2.get("confirmed") is not True
                    or single_step2.get("removedHash") != single_target.lower()
                ):
                    raise SmokeFailure(
                        f"torrents.remove step 2 failed: {single_step2}"
                    )
                single_replay = client.action(
                    "torrents.remove",
                    {
                        "hash": single_target,
                        "deleteFiles": True,
                        "confirmToken": single_token_b,
                    },
                    expected_status=409,
                )
                if single_replay.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "Consumed torrents.remove token was accepted on replay: "
                        f"{single_replay}"
                    )
                single_after = client.action("torrents.list")["result"]
                if (
                    single_after["total"] != single_before["total"] - 1
                    or single_target.lower()
                    in [item["hash"].lower() for item in single_after["items"]]
                ):
                    raise SmokeFailure(
                        "torrents.remove did not remove exactly the target: "
                        f"{single_after['total']} (was {single_before['total']})"
                    )
                record(
                    "torrents_remove_two_step",
                    {
                        "removedHash": single_target.lower(),
                        "totalBefore": single_before["total"],
                        "totalAfter": single_after["total"],
                        "mismatchCode": single_mismatch.get("code"),
                        "burnedTokenCode": single_burned.get("code"),
                        "replayCode": single_replay.get("code"),
                    },
                )

                # Two-step bulk delete with confirmToken; target mismatch
                # burns the token and replaying a consumed token is rejected.
                bulk_before = client.action("torrents.list")["result"]
                if bulk_before["total"] < 2:
                    raise SmokeFailure(
                        "Not enough torrents to verify bulk delete: "
                        f"{bulk_before['total']}"
                    )
                delete_target = bulk_before["items"][-1]["hash"]
                other_target = next(
                    item["hash"]
                    for item in bulk_before["items"]
                    if item["hash"].lower() != delete_target.lower()
                )
                step1 = client.action(
                    "torrents.delete", {"hashes": [delete_target]}
                )["result"]
                bulk_token = step1.get("confirmToken")
                if not step1.get("requiresConfirmation") or not bulk_token:
                    raise SmokeFailure(
                        f"Step 1 did not issue confirmToken: {step1}"
                    )
                after_step1 = client.action("torrents.list")["result"]["total"]
                if after_step1 != bulk_before["total"]:
                    raise SmokeFailure(
                        "Step 1 mutated qBittorrent before confirmation!"
                    )
                bulk_mismatch = client.action(
                    "torrents.delete",
                    {
                        "hashes": [other_target],
                        "confirmToken": bulk_token,
                        "seedingAction": "deleteAll",
                    },
                    expected_status=409,
                )
                if bulk_mismatch.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "torrents.delete target mismatch did not return "
                        f"confirmTokenMismatch: {bulk_mismatch}"
                    )
                bulk_burned = client.action(
                    "torrents.delete",
                    {
                        "hashes": [delete_target],
                        "confirmToken": bulk_token,
                        "seedingAction": "deleteAll",
                    },
                    expected_status=409,
                )
                if bulk_burned.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "Mismatched torrents.delete token was not burned: "
                        f"{bulk_burned}"
                    )
                step1b = client.action(
                    "torrents.delete", {"hashes": [delete_target]}
                )["result"]
                bulk_token_b = step1b.get("confirmToken")
                if not bulk_token_b:
                    raise SmokeFailure(
                        "Second torrents.delete step 1 issued no token"
                    )
                step2 = client.action(
                    "torrents.delete",
                    {
                        "hashes": [delete_target],
                        "confirmToken": bulk_token_b,
                        "seedingAction": "deleteAll",
                    },
                )["result"]
                if delete_target.lower() not in [
                    h.lower() for h in step2["deletedHashes"]
                ]:
                    raise SmokeFailure(f"Step 2 did not delete torrent: {step2}")
                bulk_replay = client.action(
                    "torrents.delete",
                    {
                        "hashes": [delete_target],
                        "confirmToken": bulk_token_b,
                        "seedingAction": "deleteAll",
                    },
                    expected_status=409,
                )
                if bulk_replay.get("code") != "confirmTokenMismatch":
                    raise SmokeFailure(
                        "Consumed torrents.delete token was accepted on replay: "
                        f"{bulk_replay}"
                    )
                bulk_after = client.action("torrents.list")["result"]
                if (
                    bulk_after["total"] != bulk_before["total"] - 1
                    or delete_target.lower()
                    in [item["hash"].lower() for item in bulk_after["items"]]
                ):
                    raise SmokeFailure(
                        "torrents.delete did not remove exactly the target: "
                        f"{bulk_after['total']} (was {bulk_before['total']})"
                    )
                record(
                    "torrents_bulk_delete_two_step",
                    {
                        "deletedHashes": [h.lower() for h in step2["deletedHashes"]],
                        "totalBefore": bulk_before["total"],
                        "totalAfter": bulk_after["total"],
                        "mismatchCode": bulk_mismatch.get("code"),
                        "burnedTokenCode": bulk_burned.get("code"),
                        "replayCode": bulk_replay.get("code"),
                    },
                )

                final_totals = {
                    "movies": client.action("movies.list")["result"]["total"],
                    "series": client.action("series.list")["result"]["total"],
                    "torrents": bulk_after["total"],
                    "queue": client.action("queue.list", {"refresh": True})[
                        "result"
                    ]["total"],
                }

                # Stop Run #1 cleanly and verify info file cleanup + vault key chmod 600.
                stop_process(app_proc)
                app_proc = None
                deadline = time.monotonic() + 5.0
                while info_file.exists() and time.monotonic() < deadline:
                    time.sleep(0.1)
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
                series_after = client_2.action("series.list")["result"]
                queue_after_restart = client_2.action(
                    "queue.list", {"refresh": True}
                )["result"]
                if (
                    movies_after["total"] != final_totals["movies"]
                    or series_after["total"] != final_totals["series"]
                    or torrents_after["total"] != final_totals["torrents"]
                    or queue_after_restart["total"] != final_totals["queue"]
                ):
                    raise SmokeFailure(
                        "Post-restart reads did not match persisted state: "
                        f"movies={movies_after['total']}/{final_totals['movies']} "
                        f"series={series_after['total']}/{final_totals['series']} "
                        f"torrents={torrents_after['total']}/{final_totals['torrents']} "
                        f"queue={queue_after_restart['total']}/{final_totals['queue']}"
                    )
                record(
                    "restart_vault_persistence",
                    {
                        "health": health_2,
                        "moviesAfterRestart": movies_after["total"],
                        "seriesAfterRestart": series_after["total"],
                        "torrentsAfterRestart": torrents_after["total"],
                        "queueAfterRestart": queue_after_restart["total"],
                    },
                )

        if args.report:
            write_report(args.report, {"ok": True, "steps": steps})
        print("ALL AGENT SMOKE CHECKS PASSED.", flush=True)
        return 0
    except Exception as exc:
        print(f"[FAIL] {exc}", file=sys.stderr, flush=True)
        if args.report:
            write_report(
                args.report,
                {"ok": False, "error": str(exc), "steps": steps},
            )
        return 1
    finally:
        stop_process(app_proc)
        stop_process(mock_proc)
        shutil.rmtree(temp_root, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
