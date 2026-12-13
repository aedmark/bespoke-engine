import importlib.util
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("rebuild_site", ROOT / "tools" / "rebuild_site.py")
rebuild_site = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(rebuild_site)


class RebuildSiteTests(unittest.TestCase):
    def test_build_steps_order_and_check_flag(self):
        steps = rebuild_site.build_steps(check=False)
        self.assertEqual(steps[0], ["zig", "build", "wasm", "wasm-proofs", "studio", "harbour"])
        self.assertEqual([cmd[1] for cmd in steps[1:]], [
            "tools/build_lantern_watch.py",
            "tools/build_sunken_vault.py",
            "tools/build_signal_47.py",
            "tools/build_paper_kingdom.py",
            "tools/build_site.py",
            "tools/build_studio.py",
        ])
        self.assertEqual(steps[-2][2:], [])
        self.assertEqual(steps[-1][2:], [])

        check_steps = rebuild_site.build_steps(check=True)
        self.assertEqual(check_steps[-2][2:], ["--check"])
        self.assertEqual(check_steps[-1][2:], ["--check"])

    def test_run_build_stops_on_failure(self):
        seen = []

        def fake_runner(cmd, cwd=None):
            seen.append((cmd, cwd))
            code = 3 if "build_signal_47.py" in cmd[1] else 0
            return subprocess.CompletedProcess(cmd, code)

        rc = rebuild_site.run_build(runner=fake_runner, cwd=ROOT)
        self.assertEqual(rc, 3)
        # The four game pages run together, so all four run; the pages after them do not.
        self.assertEqual(len(seen), 5)
        self.assertTrue(all(cwd == ROOT for _, cwd in seen))
        ran = [cmd[1] for cmd, _ in seen[1:]]
        self.assertIn("tools/build_signal_47.py", ran)
        self.assertNotIn("tools/build_site.py", ran)

    def test_run_build_completes_all_steps(self):
        seen = []

        def fake_runner(cmd, cwd=None):
            seen.append(cmd)
            return subprocess.CompletedProcess(cmd, 0)

        rc = rebuild_site.run_build(check=True, runner=fake_runner, cwd=ROOT)
        self.assertEqual(rc, 0)
        self.assertEqual(len(seen), 7)
        self.assertIn("--check", seen[-2])
        self.assertIn("--check", seen[-1])
