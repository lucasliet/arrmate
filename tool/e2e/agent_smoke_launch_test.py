#!/usr/bin/env python3
"""Isolated tests for Xvfb cleanup when agent smoke launch fails."""

from __future__ import annotations

import io
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import agent_smoke


class LaunchAppCleanupTest(unittest.TestCase):
    def test_stops_xvfb_when_display_startup_fails(self) -> None:
        xvfb_proc = Mock()
        xvfb_proc.poll.return_value = None

        with (
            patch.object(agent_smoke.shutil, "which", return_value="/usr/bin/Xvfb"),
            patch.object(agent_smoke, "_free_display_number", return_value=99),
            patch.object(agent_smoke.subprocess, "Popen", return_value=xvfb_proc),
            patch.object(
                agent_smoke,
                "_wait_for_xvfb",
                side_effect=agent_smoke.SmokeFailure(
                    "Xvfb display :99 did not become ready"
                ),
            ),
            patch.object(agent_smoke, "stop_process") as stop_process,
        ):
            with self.assertRaises(agent_smoke.SmokeFailure):
                agent_smoke.launch_app(
                    Path("/missing/arrmate"),
                    {},
                    io.BytesIO(),
                    use_xvfb=True,
                )

        stop_process.assert_called_once_with(xvfb_proc)

    def test_stops_xvfb_when_binary_launch_fails(self) -> None:
        xvfb_proc = Mock()
        xvfb_proc.poll.return_value = None

        def fake_popen(cmd, *args, **kwargs):
            if cmd and cmd[0] == "/usr/bin/Xvfb":
                return xvfb_proc
            raise OSError("binary failed to start")

        with (
            patch.object(agent_smoke.shutil, "which", return_value="/usr/bin/Xvfb"),
            patch.object(agent_smoke, "_free_display_number", return_value=99),
            patch.object(agent_smoke, "_wait_for_xvfb"),
            patch.object(agent_smoke.subprocess, "Popen", side_effect=fake_popen),
            patch.object(agent_smoke, "stop_process") as stop_process,
        ):
            with self.assertRaises(OSError):
                agent_smoke.launch_app(
                    Path("/missing/arrmate"),
                    {},
                    io.BytesIO(),
                    use_xvfb=True,
                )

        stop_process.assert_called_once_with(xvfb_proc)


if __name__ == "__main__":
    unittest.main()
