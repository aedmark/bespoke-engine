"""Build the engine's page script into a page, as `bespoke page` does (P76-04, D-386).

The site and Studio builders need built pages without a compiled engine, so the one replacement
lives here too; `tests/test_page_script.py` holds the two to the same bytes.
"""

from pathlib import Path
import re

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "src" / "page.js"
# The Studio builds its page shells before a game has a name, so `{{name}}` may stand in for one.
TAG = re.compile(r'<script data-bespoke="((?:\{\{name\}\}|[A-Za-z0-9_-][A-Za-z0-9_.-]*)\.wasm)"></script>')
MODULE = "{{module}}"


def loader(module: str) -> str:
    """The call in a built page that fetches its module; a packer replaces it with the module."""
    return f"WebAssembly.instantiateStreaming(fetch('{module}'), {{}})"


def build(html: str) -> str:
    tags = list(TAG.finditer(html))
    if len(tags) != 1:
        raise ValueError('a page needs exactly one empty <script data-bespoke="<name>.wasm"></script> tag')
    tag = tags[0]
    script = SCRIPT_PATH.read_text(encoding="utf-8").replace(MODULE, tag[1])
    return f'{html[:tag.start()]}<script data-bespoke="{tag[1]}">\n{script}</script>{html[tag.end():]}'
