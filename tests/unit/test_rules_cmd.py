"""Unit tests for `unienv rules [--copy]` (#4: Cursor has no global rules file)."""

import argparse
import contextlib
import importlib.util
import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).parents[2]
spec = importlib.util.spec_from_file_location("unienv", ROOT / "src" / "unienv.py")
u = importlib.util.module_from_spec(spec)
spec.loader.exec_module(u)

RULES = "## UniEnv AI\n\n- use `ue-py` → not a temp venv\n"


class RulesCommandTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.copy = Path(self.tmp.name) / "AGENTS.md"
        self.copy.write_text(RULES, encoding="utf-8")
        patcher = patch.object(u, "AGENTS_COPY", self.copy)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.tmp.cleanup)

    def _run(self, copy=False):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = u.cmd_rules(argparse.Namespace(copy=copy))
        return rc, out.getvalue()

    def test_prints_the_rules_verbatim(self):
        self.assertEqual(self._run(), (0, RULES))

    def test_missing_copy_says_to_sync(self):
        self.copy.unlink()
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()) as err:
            self._run()
        self.assertIn("unienv sync", err.getvalue())

    def test_copy_sends_utf8_rules_to_the_clipboard_tool(self):
        ok = subprocess.CompletedProcess(["clip"], 0, b"", b"")
        with (
            patch.object(u, "_clipboard_cmd", return_value=["clip"]),
            patch.object(u.subprocess, "run", return_value=ok) as run,
        ):
            rc, out = self._run(copy=True)
        self.assertEqual(rc, 0)
        self.assertNotIn("ue-py", out)  # copied, not printed
        self.assertEqual(run.call_args.kwargs["input"], RULES.encode("utf-8"))

    def test_copy_without_clipboard_tool_prints_and_fails(self):
        with patch.object(u, "_clipboard_cmd", return_value=None), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self._run(copy=True), (1, RULES))

    def test_copy_failure_is_reported(self):
        bad = subprocess.CompletedProcess(["clip"], 1, b"", b"")
        with (
            patch.object(u, "_clipboard_cmd", return_value=["clip"]),
            patch.object(u.subprocess, "run", return_value=bad),
            self.assertRaises(SystemExit),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            self._run(copy=True)

    def test_clipboard_cmd_per_platform(self):
        have = lambda *names: lambda n: f"/bin/{n}" if n in names else None  # noqa: E731
        with (
            patch.object(u, "IS_MAC", True),
            patch.object(u, "IS_WIN", False),
            patch.object(u, "which", have("pbcopy")),
        ):
            self.assertEqual(u._clipboard_cmd(), ["pbcopy"])
        with tempfile.TemporaryDirectory() as root:
            system_ps = Path(root, "System32/WindowsPowerShell/v1.0/powershell.exe")
            with (
                patch.object(u, "IS_MAC", False),
                patch.object(u, "IS_WIN", True),
                patch.dict(u.os.environ, {"SystemRoot": root}),
                patch.object(u, "which", have("powershell", "pwsh")),
            ):
                self.assertEqual(u._clipboard_cmd()[0], "/bin/pwsh")  # never a PATH "powershell"
                system_ps.parent.mkdir(parents=True)
                system_ps.write_text("")
                cmd = u._clipboard_cmd()
                self.assertEqual(cmd[0], str(system_ps))
                self.assertIn("Set-Clipboard", cmd[-1])
        with (
            patch.object(u, "IS_MAC", False),
            patch.object(u, "IS_WIN", False),
            patch.dict(u.os.environ, {"WAYLAND_DISPLAY": "wayland-0"}),
            patch.object(u, "which", have("wl-copy", "xclip")),
        ):
            self.assertEqual(u._clipboard_cmd(), ["wl-copy"])
        with (
            patch.object(u, "IS_MAC", False),
            patch.object(u, "IS_WIN", False),
            patch.dict(u.os.environ, {}, clear=True),
            patch.object(u, "which", have("xsel")),
        ):
            self.assertEqual(u._clipboard_cmd(), ["xsel", "--clipboard", "--input"])
        with patch.object(u, "IS_MAC", False), patch.object(u, "IS_WIN", False), patch.object(u, "which", have()):
            self.assertIsNone(u._clipboard_cmd())


if __name__ == "__main__":
    unittest.main()
