import re
import stat
import tempfile
import unittest
import zipfile
from pathlib import Path

from tools.package_preview import ENGINE, EXECUTABLES, KIT, ROOT, fill, stamp, write_zip

VALUES = {"version": "2.0.0-preview.9", "commit": "a" * 40, "short": "a" * 7, "needs": "Requires a desktop."}


class PackagePreviewTest(unittest.TestCase):
    def test_kit_pages_fill_every_placeholder_and_name_the_build(self):
        for name in ("START_HERE.html", "REPORT.txt"):
            text = fill((KIT / name).read_text(encoding="utf-8"), VALUES, name).decode()
            self.assertIn("2.0.0-preview.9", text)
            self.assertIn("aaaaaaa", text)
        with self.assertRaises(SystemExit):
            fill("{{unknown}}", VALUES, "page")

    def test_start_page_links_lead_to_files_the_tester_has(self):
        text = (KIT / "START_HERE.html").read_text(encoding="utf-8")
        for target in re.findall(r'href="([^"]+)"', text):
            online = re.fullmatch(r"https://github\.com/aedmark/bespoke-engine/blob/\{\{commit\}\}/(.+)", target)
            if online:
                # The page also says each guide is in engine/docs.
                self.assertIn(online[1], ENGINE)
                self.assertTrue((ROOT / online[1]).is_file(), target)
            elif not target.startswith("https://ziglang.org/"):
                self.assertIn(target, ("REPORT.txt", "studio.html", "LICENSE"))

    def test_stamp_gives_the_copy_its_version_and_pins_ci_to_the_commit(self):
        with tempfile.TemporaryDirectory() as temp:
            tree = Path(temp)
            (tree / "src" / "scaffold").mkdir(parents=True)
            for name in ("build.zig", "build.zig.zon", "src/scaffold/workflow.yml.tmpl"):
                (tree / name).write_bytes((ROOT / name).read_bytes())
            stamp(tree, VALUES["version"], VALUES["commit"])
            self.assertIn('.version = "2.0.0-preview.9"', (tree / "build.zig.zon").read_text())
            self.assertIn('const VERSION = "2.0.0-preview.9";', (tree / "build.zig").read_text())
            self.assertIn(f"BESPOKE_ENGINE_REF: {'a' * 40}\n", (tree / "src/scaffold/workflow.yml.tmpl").read_text())

    def test_zip_keeps_the_commands_runnable_and_repeats_exactly(self):
        files = {name: b"x" for name in EXECUTABLES} | {"LICENSE": b"words"}
        with tempfile.TemporaryDirectory() as temp:
            first, second = Path(temp) / "a.zip", Path(temp) / "b.zip"
            write_zip(first, "kit", files)
            write_zip(second, "kit", files)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            with zipfile.ZipFile(first) as archive:
                modes = {i.filename: stat.S_IMODE(i.external_attr >> 16) for i in archive.infolist()}
        self.assertEqual(modes["kit/linux/bespoke"], 0o755)
        self.assertEqual(modes["kit/LICENSE"], 0o644)
        self.assertIn("kit/SHA256SUMS", modes)


if __name__ == "__main__":
    unittest.main()
