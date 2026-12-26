"""Unit tests for the shared Hugging Face cache (HF_HOME under ~/.unienv/cache/hf)."""

import importlib.util
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).parents[2]

spec_u = importlib.util.spec_from_file_location("unienv", ROOT / "src" / "unienv.py")
u = importlib.util.module_from_spec(spec_u)
spec_u.loader.exec_module(u)

spec_m = importlib.util.spec_from_file_location("unienv_mcp", ROOT / "src" / "unienv_mcp.py")
m = importlib.util.module_from_spec(spec_m)
spec_m.loader.exec_module(m)


def _state(*batteries):
    return {"batteries": list(batteries), "extras": {"node": []}, "options": {}}


class HfCacheTests(unittest.TestCase):
    def test_env_sh_exports_hf_home_for_hf_battery_or_existing_cache(self):
        with tempfile.TemporaryDirectory() as tmp:
            ue_home = Path(tmp) / ".unienv"
            ue_home.mkdir()
            env_sh = ue_home / "env.sh"
            with (
                patch.object(u, "UNIENV_HOME", ue_home),
                patch.object(u, "ENV_SH", env_sh),
                patch.object(u, "brew_prefix", return_value=None),
            ):
                u.write_env_sh(_state("office"))
                self.assertNotIn("HF_HOME", env_sh.read_text())
                u.write_env_sh(_state("speech"))
                self.assertIn('export HF_HOME="${HF_HOME:-$UNIENV_HOME/cache/hf}"', env_sh.read_text())
                (ue_home / "cache" / "hf").mkdir(parents=True)
                u.write_env_sh(_state("office"))
                self.assertIn("HF_HOME", env_sh.read_text())

    def test_ensure_hf_cache_creates_hub_and_adopts_old_download_root_models(self):
        with tempfile.TemporaryDirectory() as tmp:
            ue_home = Path(tmp)
            hf = ue_home / "cache" / "hf"
            with patch.object(u, "UNIENV_HOME", ue_home):
                u.ensure_hf_cache(_state("office"))
                self.assertFalse(hf.exists())

                (hf / "models--Systran--faster-whisper-small" / "blobs").mkdir(parents=True)
                (hf / "models--kept" / "blobs").mkdir(parents=True)
                (hf / "hub" / "models--kept").mkdir(parents=True)
                u.ensure_hf_cache(_state("speech"))

            self.assertTrue((hf / "hub" / "models--Systran--faster-whisper-small" / "blobs").is_dir())
            self.assertFalse((hf / "models--Systran--faster-whisper-small").exists())
            # never overwrite a model already in hub/
            self.assertTrue((hf / "models--kept").is_dir())

    def test_mcp_tool_env_propagates_hf_home(self):
        with tempfile.TemporaryDirectory() as tmp:
            ue_home = Path(tmp) / ".unienv"
            hf = ue_home / "cache" / "hf"
            with patch.object(m, "UNIENV_HOME", ue_home), patch.dict(os.environ, {}, clear=True):
                self.assertNotIn("HF_HOME", m.tool_env())
                hf.mkdir(parents=True)
                self.assertEqual(m.tool_env().get("HF_HOME"), str(hf))
            with patch.object(m, "UNIENV_HOME", ue_home), patch.dict(os.environ, {"HF_HOME": "/mine"}, clear=True):
                self.assertEqual(m.tool_env().get("HF_HOME"), "/mine")

    @unittest.skipIf(os.name == "nt" or not shutil.which("sh"), "POSIX shim")
    def test_posix_ue_py_shim_sets_hf_home_only_when_cache_exists_and_unset(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            py = home / "py" / ".venv" / "bin" / "python"
            py.parent.mkdir(parents=True)
            py.write_text('#!/bin/sh\necho "HF=${HF_HOME:-unset}"\n')
            py.chmod(0o755)
            shim = home / "ue-py"
            shim.write_text((ROOT / "shims" / "ue-py").read_text().replace("@UNIENV_HOME@", str(home)))
            shim.chmod(0o755)
            env = {k: v for k, v in os.environ.items() if k != "HF_HOME"}

            def run(extra=None):
                return subprocess.run([str(shim)], env={**env, **(extra or {})}, capture_output=True, text=True).stdout

            self.assertEqual(run().strip(), "HF=unset")
            (home / "cache" / "hf").mkdir(parents=True)
            self.assertEqual(run().strip(), f"HF={home}/cache/hf")
            self.assertEqual(run({"HF_HOME": "/mine"}).strip(), "HF=/mine")


if __name__ == "__main__":
    unittest.main()
