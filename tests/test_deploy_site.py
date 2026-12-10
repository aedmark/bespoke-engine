import importlib.util
import re
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("deploy_site", ROOT / "tools" / "deploy_site.py")
deploy = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(deploy)

PAGE = """<!DOCTYPE html>
<html><head>
  <title>Stage &amp; Spine</title>
  <meta name="description" content="A test page with &quot;quotes&quot;.">
</head>
<body><p>hi</p>
</body></html>
"""


class ExportTests(unittest.TestCase):
    def export(self, site_url=None):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        page = Path(tmp.name) / "index.html"
        page.write_text(PAGE, encoding="utf-8")
        out = Path(tmp.name) / "out"
        deploy.export(out, site_url, page_path=page, check_current=False)
        return (out / "index.html").read_text(encoding="utf-8"), (out / "sw.js").read_text(encoding="utf-8")

    def test_metadata_comes_from_the_page_and_is_escaped(self):
        index, _ = self.export()
        self.assertIn('<meta property="og:title" content="Stage &amp; Spine">', index)
        self.assertIn('content="A test page with &quot;quotes&quot;."', index)
        self.assertNotIn("og:url", index)
        self.assertNotIn("canonical", index)

    def test_site_url_adds_canonical_and_og_url_with_a_trailing_slash(self):
        index, _ = self.export("https://example.neocities.org")
        self.assertIn('<link rel="canonical" href="https://example.neocities.org/">', index)
        self.assertIn('<meta property="og:url" content="https://example.neocities.org/">', index)
        with self.assertRaises(deploy.DeployError):
            self.export("http://example.neocities.org/")

    def test_service_worker_is_registered_only_over_http_and_named_by_content(self):
        index, worker = self.export()
        self.assertIn("location.protocol.startsWith('http')", index)
        self.assertLess(index.index(deploy.BODY_MARKER), index.index("</body>"))
        digest = __import__("hashlib").sha256(index.encode()).hexdigest()[:16]
        self.assertIn(f"const CACHE = 'bespoke-site-{digest}';", worker)
        # A different page gets a different cache, so a deploy replaces the old one.
        _, other = self.export("https://example.neocities.org/")
        self.assertNotEqual(worker, other)

    def test_a_page_already_exported_is_refused(self):
        with self.assertRaises(deploy.DeployError):
            deploy.render_export(PAGE.replace("</head>", deploy.HEAD_MARKER + "</head>"), None)

    def test_changed_harbour_invalidates_the_offline_homepage_cache(self):
        _, first = deploy.render_export(PAGE, None, "first watch")
        _, second = deploy.render_export(PAGE, None, "second watch")
        self.assertIn("const PRECACHE = ['./', 'index.html', 'harbour.html'];", first)
        self.assertNotEqual(first, second)

    def test_the_repository_page_is_current_and_exports(self):
        # Guards the real page: export refuses a stale one, as build_site.py --check does.
        if not all((ROOT / "zig-out" / artifact).exists() for artifact in ("bin/bespoke", "bin/bespoke-proofs.wasm", "harbour/index.html", "lantern-watch/index.html", "sunken-vault/index.html", "signal-47/index.html", "paper-kingdom/index.html", "bin/bespoke-studio.wasm", "bin/bespoke-play.wasm")):
            self.skipTest("build the showcase artifacts first (see docs/TESTING.md)")
        with tempfile.TemporaryDirectory() as tmp:
            written = deploy.export(Path(tmp), None)
            self.assertEqual(
                (ROOT / "site" / "lantern-watch.html").read_bytes(),
                (Path(tmp) / "lantern-watch.html").read_bytes(),
            )
            music_links = set(re.findall(r'href="([^"#:]+\.html)"', (Path(tmp) / "music.html").read_text(encoding="utf-8")))
        self.assertEqual(
            [
                "index.html", "sw.js", "harbour.html", "lantern-watch.html", "sunken-vault.html", "signal-47.html",
                "paper-kingdom.html",
                "tavern.html", "pips.html", "beard.html", "village.html", "donkey.html", "tides.html",
                "grog.html", "barbs.html", "saltmarket.html", "weathercock.html", "bell-tower.html",
                "fire-escape.html", "observatory.html", "valerius.html", "lamplighter.html",
                "long-gallery.html", "word-foundry.html", "cinder-table.html", "tide-beacon.html",
                "fm-concert.html", "sid-concert.html", "custom-synth.html", "studio.html",
                "paper-kingdom.webp", "signal-47.webp", "music.html", "manual.html", "state.html",
            ],
            [p.name for p in written],
        )
        # Every relative link on the homepage must land on a file the export wrote.
        hrefs = set(re.findall(r'href="([^"#:]+\.html)"', deploy.SITE_HTML.read_text(encoding="utf-8")))
        self.assertTrue({"docs/manual.html", "docs/state.html"} <= hrefs)
        exported = {p.relative_to(tmp).as_posix() for p in written}
        self.assertEqual(set(), hrefs - exported)
        self.assertEqual({"index.html", "fm-concert.html", "sid-concert.html", "custom-synth.html"}, music_links)
        self.assertTrue(music_links <= exported)
        # The state page sits in docs/ and links back up to the games.
        state = (ROOT / "docs" / "state.html").read_text(encoding="utf-8")
        state_hrefs = {"docs/" + h if not h.startswith("../") else h[3:] for h in re.findall(r'href="([^"#:]+\.html)"', state)}
        self.assertEqual(set(), state_hrefs - exported)


class ExportOnlyTests(unittest.TestCase):
    def test_the_tool_has_no_upload_command(self):
        # Uploading is done by hand (D-074); the tool must not grow a network path back.
        with self.assertRaises(SystemExit):
            deploy.main(["upload"])
        self.assertFalse(hasattr(deploy, "upload"))


if __name__ == "__main__":
    unittest.main()
