"""P76-04 (D-386): one page script, the same from `bespoke page` and from the site builders."""

from pathlib import Path
import re
import subprocess
import tempfile
import unittest

from tools import page_script

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "zig-out" / "bin" / "bespoke"
PAGE = '<body><p>Words</p>\n<script data-bespoke="tide.wasm"></script>\n</body>\n'


def documented(heading: str) -> str:
    text = (ROOT / "docs" / "API.md").read_text(encoding="utf-8")
    return text.split("## The page script", 1)[1].split("\n## ", 1)[0].split(heading, 1)[1]


class PageScriptTests(unittest.TestCase):
    def test_the_tag_takes_the_script_and_the_module_name(self):
        page = page_script.build(PAGE)
        self.assertEqual(page.count(page_script.loader("tide.wasm")), 1)
        self.assertNotIn("{{", page)
        self.assertTrue(page.endswith("})();\n</script>\n</body>\n"))

    def test_a_page_needs_one_empty_tag(self):
        for html in ("<body></body>", PAGE + PAGE, page_script.build(PAGE), PAGE.replace("tide.wasm", "../tide.wasm")):
            with self.assertRaises(ValueError):
                page_script.build(html)

    @unittest.skipUnless(CLI.is_file(), "needs `zig build`")
    def test_the_command_line_builds_the_same_page(self):
        with tempfile.TemporaryDirectory() as tmp:
            source, built = Path(tmp) / "index.html", Path(tmp) / "built.html"
            source.write_text(PAGE, encoding="utf-8")
            subprocess.run([CLI, "page", source, "-o", built], check=True, capture_output=True)
            self.assertEqual(built.read_text(encoding="utf-8"), page_script.build(PAGE))
            source.write_text("<body></body>", encoding="utf-8")
            refused = subprocess.run([CLI, "page", source, "-o", built], capture_output=True, text=True)
            self.assertEqual(refused.returncode, 1)
            self.assertIn("data-bespoke", refused.stdout)

    def test_every_part_and_touch_the_script_knows_is_documented(self):
        script = page_script.SCRIPT_PATH.read_text(encoding="utf-8")
        ids = set(re.findall(r"\bel\('([a-z-]+)'\)", script))
        touches = set(re.findall(r"\bown\.([a-z]+)\b", script))
        self.assertGreater(len(ids), 10)
        self.assertEqual(ids, set(re.findall(r"^\| `#([a-z-]+)`", documented("### Parts"), re.M)))
        self.assertEqual(touches, set(re.findall(r"^\| `([a-z]+)\(", documented("### Touches"), re.M)))


if __name__ == "__main__":
    unittest.main()
