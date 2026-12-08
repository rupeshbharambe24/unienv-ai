"""Regression tests for bench/demo/record.sh timing accuracy and CODEX_HOME isolation."""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RECORD_SH = ROOT / "bench" / "demo" / "record.sh"


class DemoRecordScriptTests(unittest.TestCase):
    def test_script_uses_env_i_and_isolates_codex_home_for_all_setup_and_recording_calls(self):
        src = RECORD_SH.read_text(encoding="utf-8")
        # No bare `env \` calls that could inherit host CODEX_HOME
        self.assertIsNone(re.search(r"^\s*env\s+\\$", src, re.MULTILINE))
        self.assertIn("run_isolated_setup()", src)
        self.assertIn('CODEX_HOME="$DEMO_HOME/.codex"', src)
        # Both setup (run_isolated_setup) and asciinema recording must isolate CODEX_HOME with env -i
        self.assertGreaterEqual(src.count("env -i"), 2)
        self.assertGreaterEqual(src.count('CODEX_HOME="$DEMO_HOME/.codex"'), 2)

    def test_pip3_is_checked_before_recording_and_asciinema_is_resolved_early(self):
        src = RECORD_SH.read_text(encoding="utf-8")
        # pip3 must belong to the validated python3 and refuse installs before the real run
        check = src.index('"$BASE_PIP" install --dry-run python-docx')
        self.assertIn("*externally-managed-environment*", src[check : check + 200])
        self.assertLess(check, src.index("run_isolated_setup \\"))
        self.assertIn("-m pip --version", src)
        self.assertIn('PIP_CONFIG_FILE="/dev/null"', src)
        # asciinema is resolved with the caller's PATH, then run by absolute path
        self.assertIn('ASCIINEMA="$(command -v asciinema)"', src)
        self.assertIn('"$ASCIINEMA" rec', src)
        self.assertIsNone(re.search(r"^\s*asciinema rec", src, re.MULTILINE))

    def test_timers_start_after_type_cmd_and_exclude_pauses(self):
        src = RECORD_SH.read_text(encoding="utf-8")
        self.assertIn("time.monotonic()", src)
        self.assertNotIn("time.time()", src)

        # Verify every timed block captures t_start immediately after type_cmd
        # and captures t_end before any sleep or verify_docx call.
        lines = [line.strip() for line in src.splitlines()]
        t_start_indices = [i for i, line in enumerate(lines) if line == 't_start="$(mono_now)"']
        self.assertEqual(len(t_start_indices), 4, "Expected 4 timed commands (3 without + 1 with UniEnv)")
        for idx in t_start_indices:
            self.assertTrue(
                lines[idx - 1].startswith("type_cmd "),
                f"Expected type_cmd immediately before t_start at line {idx + 1}, got: {lines[idx - 1]!r}",
            )
            end_idx = next(j for j in range(idx + 1, len(lines)) if lines[j] == 't_end="$(mono_now)"')
            between = lines[idx + 1 : end_idx]
            self.assertTrue(between, "Timed block must execute at least one command")
            for stmt in between:
                self.assertFalse(stmt.startswith("sleep "), f"Pause inside timed block: {stmt!r}")
                self.assertFalse(stmt.startswith("type_cmd "), f"Typing inside timed block: {stmt!r}")
                self.assertNotIn("verify_docx", stmt, f"Verification inside timed block: {stmt!r}")

    def test_timing_helpers_exclude_typing_and_pauses_and_measure_real_command(self):
        src = RECORD_SH.read_text(encoding="utf-8")
        # Extract type_cmd, mono_now, add_elapsed, fmt_elapsed directly from record.sh
        match = re.search(
            r"(type_cmd\(\) \{.*?fmt_elapsed\(\) \{.*?\n\})",
            src,
            re.DOTALL,
        )
        self.assertIsNotNone(match, "Could not locate timing helpers in bench/demo/record.sh")
        helpers = match.group(1)

        script = f"""
set -euo pipefail
GREEN=""
RESET=""
{helpers}

# 1. Long simulated typing (~0.7s) + pauses (0.4s) around a near-instant command
elapsed="0"
type_cmd "echo this-is-a-long-simulated-command-that-takes-time-to-type" >/dev/null
sleep 0.2
t_start="$(mono_now)"
true
t_end="$(mono_now)"
sleep 0.2
elapsed="$(add_elapsed "$elapsed" "$t_start" "$t_end")"
echo "FAST=$elapsed"

# 2. Real command sleeping 0.20s must be measured accurately
t_start="$(mono_now)"
python3 -c 'import time; time.sleep(0.20)'
t_end="$(mono_now)"
slow="$(add_elapsed "0" "$t_start" "$t_end")"
echo "SLOW=$slow"
"""
        res = subprocess.run(["bash", "-c", script], capture_output=True, text=True, check=True)
        vals = dict(line.split("=", 1) for line in res.stdout.strip().splitlines() if "=" in line)
        fast_s = float(vals["FAST"])
        slow_s = float(vals["SLOW"])
        self.assertLess(fast_s, 0.15, f"Typing or pauses leaked into fast command timing: {fast_s:.3f}s")
        self.assertGreaterEqual(slow_s, 0.18, f"Real command execution time not captured: {slow_s:.3f}s")
        self.assertLess(slow_s, 1.0, f"Unexpectedly high timing for 0.20s sleep: {slow_s:.3f}s")

    def test_isolated_setup_env_never_modifies_host_codex_home(self):
        src = RECORD_SH.read_text(encoding="utf-8")
        match = re.search(r"(run_isolated_setup\(\) \{.*?\n\})", src, re.DOTALL)
        self.assertIsNotNone(match, "Could not locate run_isolated_setup in bench/demo/record.sh")
        fn_def = match.group(1)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            host_codex = root / "host_codex"
            host_codex.mkdir()
            sentinel = host_codex / "AGENTS.md"
            sentinel_text = "# HOST CODEX SENTINEL\nDo not overwrite.\n"
            sentinel.write_text(sentinel_text, encoding="utf-8")

            demo_home = root / "demo_home"
            demo_unienv = demo_home / ".unienv"
            demo_codex = demo_home / ".codex"
            demo_unienv.mkdir(parents=True)
            demo_codex.mkdir(parents=True)

            # Run real unienv.sync_agents() through record.sh's exact run_isolated_setup()
            # while the caller exports a host CODEX_HOME pointing at the sentinel dir.
            probe = f"""
set -euo pipefail
DEMO_HOME={str(demo_home)!r}
DEMO_UNIENV_HOME={str(demo_unienv)!r}
HOST_UV_CACHE={str(root / "uv-cache")!r}
HOST_UV_PYTHON={str(root / "uv-python")!r}
SETUP_PATH="$PATH"
{fn_def}

run_isolated_setup python3 - {str(ROOT / "src" / "unienv.py")!r} <<'PY'
import importlib.util, os, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("unienv", sys.argv[1])
u = importlib.util.module_from_spec(spec)
spec.loader.exec_module(u)
manifest = {{"batteries": ["core"], "bins": {{}}, "python": {{"packages": {{}}}}, "node": {{"packages": {{}}}}}}
done = u.sync_agents(manifest, [])
print("SYNCED=" + ",".join(done))
print("CODEX_ENV=" + os.environ.get("CODEX_HOME", ""))
PY
"""
            env = dict(os.environ)
            env["CODEX_HOME"] = str(host_codex)
            res = subprocess.run(["bash", "-c", probe], env=env, capture_output=True, text=True, check=True)

            # Host CODEX_HOME sentinel must remain byte-for-byte untouched
            self.assertEqual(sentinel.read_text(encoding="utf-8"), sentinel_text)
            # Codex instructions must have been written inside the temporary demo workspace only
            self.assertIn(f"CODEX_ENV={demo_codex}", res.stdout)
            self.assertTrue((demo_codex / "AGENTS.md").exists())
            self.assertIn(
                "<!-- >>> unienv (managed block, do not edit) >>> -->",
                (demo_codex / "AGENTS.md").read_text(encoding="utf-8"),
            )


if __name__ == "__main__":
    unittest.main()
