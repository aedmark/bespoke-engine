// BeSpoke Studio, the pixel editor (P47-02, D-196): the Art window lists the images the main
// script declares, makes new ones and imports PNGs (P47-10, D-197: one `image` line added to a
// chosen script after its last image, checked with the compiler before it is kept), and a
// Paint window edits one PNG-backed sheet with a pencil, eraser, fill,
// and colour picker, the frame grid from `frames WxH`, undo, and a preview of the script's own
// animations. Inline-row images open in the read-only script view at their rows.
//
// Pixels come from the Studio module, which decodes the PNG with the engine's own reader, so
// the editor shows what the compiler reads. After each stroke the sheet is encoded by the
// Studio module, read back through that same reader, and handed to the project as the file's
// new bytes (hooks.fileChanged): Check and Play then use the edit before it is saved, and Save
// writes only files whose bytes differ from what was opened.
'use strict';

// eslint-disable-next-line no-unused-vars
function createPaint(desk, screen, hooks) {
  const UNDO_DEPTH = 24;
  const ZOOMS = [1, 2, 3, 4, 6, 8, 12, 16, 24];
  // Deluxe Paint's brush sizes (P52-02): one square brush, chosen once and used by every
  // painting tool. Fill floods a region and Pick samples a pixel, so neither takes a footprint.
  const BRUSHES = [1, 2, 3, 5, 8];
  // The most of the sheet's own colours the panel lists when the script declares no palette (P52-06,
  // D-244). The strip wraps, so an unbounded list would fill the window on a photographic sheet; a
  // colour the author picks joins past the cap, because a pick is the author asking for it.
  const COLOURS_MAX = 64;
  // The rates a colour cycle runs at, in steps a second (P52-07).
  const CYCLE_RATES = [1, 2, 4, 8];
  const NOT_ON_SHEET = '--, --'; // what the coordinate readout says when the pointer is elsewhere
  // The shape tools (P52-04): dragged from one corner to the other, previewed while they drag,
  // and written in one step on release.
  const SHAPES = new Set(['line', 'curve', 'box', 'fbox', 'ellipse', 'fellipse']);
  const OUTLINE_OF = { fbox: 'box', fellipse: 'ellipse' }; // a filled shape previews as its outline
  // A loop's script words: `walk_up_left` reads `walk up-left` (D-281).
  const animLabel = (a) => a.anim.replace('_', ' ').replace(/_/g, '-') + (a.mirror ? ' (mirror)' : '');
  const svg = (paths) => `<svg viewBox="0 0 16 16" shape-rendering="crispEdges" fill="currentColor" aria-hidden="true">${paths}</svg>`;
  const ICONS = {
    pencil: svg('<path d="M11 1h2v1h1v1h1v2h-1v1h-1v1h-1v1h-1v1h-1v1H9v1H8v1H7v1H6v1H2v-4h1v-1h1V9h1V8h1V7h1V6h1V5h1V4h1V3h1V1zM3 12v1h1v1h1v-1H4v-1H3z"/>'),
    eraser: svg('<path d="M7 3h7v5h-1v1h-1v1h-1v1H9v1H8v1H2V9h1V8h1V7h1V6h1V5h1V3zM3 10v2h4v-1h1v-1H3z"/>'),
    line: svg('<path d="M2 13h2v-2h2V9h2V7h2V5h2V3h2v2h-2v2h-2v2H8v2H6v2H4v1H2v-1z"/>'),
    curve: svg('<path d="M2 12h1V9h1V7h1V5h2V4h4v1h2v2h1v4h-2V7h-1V6H7v1H6v2H5v3H2z"/>'),
    fill: svg('<path d="M7 2h2v2h2v2h1v2h-1v2H9v2H7v1H5v-1H4v-2H3V8h1V6h1V4h2V2zM5 8v2h5V8H5zm8 2h1v3h-1v-3z"/>'),
    pick: svg('<path d="M11 2h3v3h-1v1h-1v1h-2v1H9v1H8v1H7v1H6v1H4v1H2v-2h1v-1h1V9h1V8h1V7h1V5h2V4h1V3h1V2z"/>'),
    box: svg('<path d="M2 3h12v10H2V3zm2 2v6h8V5H4z"/>'),
    fbox: svg('<path d="M2 3h12v10H2V3z"/>'),
    ellipse: svg('<path d="M5 3h6v1h2v2h1v4h-1v2h-2v1H5v-1H3v-2H2V6h1V4h2V3zm0 2v1H4v4h1v1h6v-1h1V6h-1V5H5z"/>'),
    fellipse: svg('<path d="M5 3h6v1h2v2h1v4h-1v2h-2v1H5v-1H3v-2H2V6h1V4h2V3z"/>'),
    grab: svg('<path d="M2 2h3v2H4v1H2V2zm5 0h2v2H7V2zm4 0h3v3h-2V4h-1V2zM2 7h2v2H2V7zm10 0h2v2h-2V7zM2 11h2v1h1v2H2v-3zm5 1h2v2H7v-2zm5-1h2v3h-3v-2h1v-1z"/>'),
    select: svg('<path d="M2 2h3v1H3v2H2V2zm5 0h2v1H7V2zm4 0h3v3h-1V3h-2V2zM2 7h1v2H2V7zm11 0h1v2h-1V7zM2 11h1v2h2v1H2v-3zm5 2h2v1H7v-1zm6-2h1v3h-3v-1h2v-2z"/>'),
    text: svg('<path d="M2 2h12v3h-2V4H9v8h2v2H5v-2h2V4H4v1H2V2z"/>'),
    'flip-h': svg('<path d="M7 2h2v12H7V2zM2 8l4-4v8L2 8zm12 0l-4-4v8l4-4z"/>'),
    'flip-v': svg('<path d="M2 7h12v2H2V7zm6-5L4 6h8L8 2zm0 12l-4-4h8l-4 4z"/>'),
    grid: svg('<path d="M2 2h12v12H2V2zm1 1v3h3V3H3zm4 0v3h2V3H7zm3 0v3h3V3h-3zM3 7v2h3V7H3zm4 0v2h2V7H7zm3 0v2h3V7h-3zM3 10v3h3v-3H3zm4 0v3h2v-3H7zm3 0v3h3v-3h-3z"/>'),
    'sym-x': svg('<path d="M7 1h2v2H7V1zm0 4h2v2H7V5zm0 4h2v2H7V9zm0 4h2v2H7v-2zM2 4l4 4-4 4V4zm12 0v8l-4-4 4-4z"/>'),
    'sym-y': svg('<path d="M1 7h2v2H1V7zm4 0h2v2H5V7zm4 0h2v2H9V7zm4 0h2v2h-2V7zM4 2h8L8 6 4 2zm0 12l4-4 4 4H4z"/>'),
    'zoom-out': svg('<path d="M3 4h7v1h1v6h-1v1H3v-1H2V5h1V4zm1 3v2h5V7H4zm7 4h2v1h1v2h-2v-1h-1v-2z"/>'),
    'zoom-in': svg('<path d="M3 4h7v1h1v6h-1v1H3v-1H2V5h1V4zm3 1v2H4v2h2v2h2V9h2V7H8V5H6zm5 6h2v1h1v2h-2v-1h-1v-2z"/>'),
    undo: svg('<path d="M6 3v3h5v1h2v2h1v3h-2v-2h-1V9H6v3L2 7.5 6 3z"/>'),
    redo: svg('<path d="M10 3v3H5v1H3v2H2v3h2v-2h1V9h5v3l4-4.5L10 3z"/>'),
    'export-png': svg('<path d="M7 2h2v6h2l-3 3-3-3h2V2zM2 12h12v2H2v-2z"/>'),
    undock: svg('<path d="M2 4h6v2H4v6h6V8h2v6H2V4zm7-2h5v5h-2V5.4L8.7 8.7 7.3 7.3 10.6 4H9V2z"/>'),
    dock: svg('<path d="M2 4h6v2H4v6h6V8h2v6H2V4zm10.7-1.3L14 4l-3.3 3.3H12V9H7V4h1.7v1.3L12 2z"/>'),
    'brush:1': svg('<rect x="7" y="7" width="2" height="2"/>'),
    'brush:2': svg('<rect x="6" y="6" width="4" height="4"/>'),
    'brush:3': svg('<rect x="5" y="5" width="6" height="6"/>'),
    'brush:5': svg('<rect x="4" y="4" width="8" height="8"/>'),
    'brush:8': svg('<rect x="2" y="2" width="12" height="12"/>'),
    'brush-dotted': svg('<path d="M3 3h2v2H3V3zm4 0h2v2H7V3zm4 0h2v2h-2V3zM5 5h2v2H5V5zm4 0h2v2H9V5zM3 7h2v2H3V7zm4 0h2v2H7V7zm4 0h2v2h-2V7zM5 9h2v2H5V9zm4 0h2v2H9V9zM3 11h2v2H3v-2zm4 0h2v2H7v-2zm4 0h2v2h-2v-2z"/>'),
  };

  function iconBtn(win, id, iconKey, label, opts = {}) {
    const b = desk.button(win, id, '', { cls: `icon-gad${opts.wide ? ' wide' : ''}` });
    b.innerHTML = opts.text ? `${ICONS[iconKey]}<span>${opts.text}</span>` : ICONS[iconKey];
    b.title = label;
    b.setAttribute('aria-label', label);
    if (opts.selected) b.classList.add('selected');
    if (opts.pressed !== undefined) b.setAttribute('aria-pressed', String(opts.pressed));
    if (opts.disabled) b.disabled = true;
    return b;
  }

  let art = null; // the last listing from the Studio module
  let artWin = null;
  let copyBuffer = null; // shared clipboard across open Paint windows (P52-10)
  const editors = new Map(); // image name -> editor

  // Built-in 8x8 ASCII bitmap font (ASCII 32..126, 8 row bytes per glyph, bit 7 = leftmost pixel).
  const FONT8X8 = [
    [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], // ' '
    [0x18, 0x18, 0x18, 0x18, 0x18, 0x00, 0x18, 0x00], // '!'
    [0x6C, 0x6C, 0x24, 0x00, 0x00, 0x00, 0x00, 0x00], // '"'
    [0x24, 0x7E, 0x24, 0x24, 0x7E, 0x24, 0x00, 0x00], // '#'
    [0x18, 0x3E, 0x50, 0x3C, 0x1A, 0x7C, 0x18, 0x00], // '$'
    [0x62, 0x64, 0x08, 0x10, 0x26, 0x46, 0x00, 0x00], // '%'
    [0x30, 0x48, 0x48, 0x30, 0x4A, 0x44, 0x3A, 0x00], // '&'
    [0x18, 0x18, 0x30, 0x00, 0x00, 0x00, 0x00, 0x00], // '''
    [0x0C, 0x18, 0x30, 0x30, 0x30, 0x18, 0x0C, 0x00], // '('
    [0x30, 0x18, 0x0C, 0x0C, 0x0C, 0x18, 0x30, 0x00], // ')'
    [0x00, 0x66, 0x3C, 0xFF, 0x3C, 0x66, 0x00, 0x00], // '*'
    [0x00, 0x18, 0x18, 0x7E, 0x18, 0x18, 0x00, 0x00], // '+'
    [0x00, 0x00, 0x00, 0x00, 0x00, 0x18, 0x18, 0x30], // ','
    [0x00, 0x00, 0x00, 0x7E, 0x00, 0x00, 0x00, 0x00], // '-'
    [0x00, 0x00, 0x00, 0x00, 0x00, 0x18, 0x18, 0x00], // '.'
    [0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x00, 0x00], // '/'
    [0x3C, 0x66, 0x6E, 0x76, 0x66, 0x66, 0x3C, 0x00], // '0'
    [0x18, 0x38, 0x18, 0x18, 0x18, 0x18, 0x7E, 0x00], // '1'
    [0x3C, 0x66, 0x06, 0x1C, 0x30, 0x60, 0x7E, 0x00], // '2'
    [0x3C, 0x66, 0x06, 0x1C, 0x06, 0x66, 0x3C, 0x00], // '3'
    [0x0C, 0x1C, 0x3C, 0x6C, 0x7E, 0x0C, 0x0C, 0x00], // '4'
    [0x7E, 0x60, 0x7C, 0x06, 0x06, 0x66, 0x3C, 0x00], // '5'
    [0x3C, 0x60, 0x7C, 0x66, 0x66, 0x66, 0x3C, 0x00], // '6'
    [0x7E, 0x66, 0x0C, 0x18, 0x18, 0x18, 0x18, 0x00], // '7'
    [0x3C, 0x66, 0x66, 0x3C, 0x66, 0x66, 0x3C, 0x00], // '8'
    [0x3C, 0x66, 0x66, 0x3E, 0x06, 0x0C, 0x38, 0x00], // '9'
    [0x00, 0x18, 0x18, 0x00, 0x18, 0x18, 0x00, 0x00], // ':'
    [0x00, 0x18, 0x18, 0x00, 0x18, 0x18, 0x30, 0x00], // ';'
    [0x06, 0x0C, 0x18, 0x30, 0x18, 0x0C, 0x06, 0x00], // '<'
    [0x00, 0x00, 0x7E, 0x00, 0x7E, 0x00, 0x00, 0x00], // '='
    [0x60, 0x30, 0x18, 0x0C, 0x18, 0x30, 0x60, 0x00], // '>'
    [0x3C, 0x66, 0x06, 0x1C, 0x18, 0x00, 0x18, 0x00], // '?'
    [0x3C, 0x66, 0x6E, 0x6A, 0x6E, 0x60, 0x3C, 0x00], // '@'
    [0x18, 0x3C, 0x66, 0x66, 0x7E, 0x66, 0x66, 0x00], // 'A'
    [0x7C, 0x66, 0x66, 0x7C, 0x66, 0x66, 0x7C, 0x00], // 'B'
    [0x3C, 0x66, 0x60, 0x60, 0x60, 0x66, 0x3C, 0x00], // 'C'
    [0x78, 0x6C, 0x66, 0x66, 0x66, 0x6C, 0x78, 0x00], // 'D'
    [0x7E, 0x60, 0x60, 0x7C, 0x60, 0x60, 0x7E, 0x00], // 'E'
    [0x7E, 0x60, 0x60, 0x7C, 0x60, 0x60, 0x60, 0x00], // 'F'
    [0x3C, 0x66, 0x60, 0x6E, 0x66, 0x66, 0x3E, 0x00], // 'G'
    [0x66, 0x66, 0x66, 0x7E, 0x66, 0x66, 0x66, 0x00], // 'H'
    [0x3C, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00], // 'I'
    [0x1E, 0x0C, 0x0C, 0x0C, 0x6C, 0x6C, 0x38, 0x00], // 'J'
    [0x66, 0x6C, 0x78, 0x70, 0x78, 0x6C, 0x66, 0x00], // 'K'
    [0x60, 0x60, 0x60, 0x60, 0x60, 0x60, 0x7E, 0x00], // 'L'
    [0x63, 0x77, 0x7F, 0x6B, 0x63, 0x63, 0x63, 0x00], // 'M'
    [0x66, 0x76, 0x7E, 0x7E, 0x6E, 0x66, 0x66, 0x00], // 'N'
    [0x3C, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x00], // 'O'
    [0x7C, 0x66, 0x66, 0x7C, 0x60, 0x60, 0x60, 0x00], // 'P'
    [0x3C, 0x66, 0x66, 0x66, 0x6A, 0x6C, 0x36, 0x00], // 'Q'
    [0x7C, 0x66, 0x66, 0x7C, 0x6C, 0x66, 0x66, 0x00], // 'R'
    [0x3C, 0x66, 0x60, 0x3C, 0x06, 0x66, 0x3C, 0x00], // 'S'
    [0x7E, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18, 0x00], // 'T'
    [0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x00], // 'U'
    [0x66, 0x66, 0x66, 0x66, 0x66, 0x3C, 0x18, 0x00], // 'V'
    [0x63, 0x63, 0x63, 0x6B, 0x7F, 0x77, 0x63, 0x00], // 'W'
    [0x66, 0x66, 0x3C, 0x18, 0x3C, 0x66, 0x66, 0x00], // 'X'
    [0x66, 0x66, 0x66, 0x3C, 0x18, 0x18, 0x18, 0x00], // 'Y'
    [0x7E, 0x06, 0x0C, 0x18, 0x30, 0x60, 0x7E, 0x00], // 'Z'
    [0x3C, 0x30, 0x30, 0x30, 0x30, 0x30, 0x3C, 0x00], // '['
    [0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x00, 0x00], // '\'
    [0x3C, 0x0C, 0x0C, 0x0C, 0x0C, 0x0C, 0x3C, 0x00], // ']'
    [0x18, 0x3C, 0x66, 0x00, 0x00, 0x00, 0x00, 0x00], // '^'
    [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x7E, 0x00], // '_'
    [0x30, 0x18, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x00], // '`'
    [0x00, 0x00, 0x3C, 0x06, 0x3E, 0x66, 0x3E, 0x00], // 'a'
    [0x60, 0x60, 0x7C, 0x66, 0x66, 0x66, 0x7C, 0x00], // 'b'
    [0x00, 0x00, 0x3C, 0x60, 0x60, 0x60, 0x3C, 0x00], // 'c'
    [0x06, 0x06, 0x3E, 0x66, 0x66, 0x66, 0x3E, 0x00], // 'd'
    [0x00, 0x00, 0x3C, 0x66, 0x7E, 0x60, 0x3C, 0x00], // 'e'
    [0x1C, 0x30, 0x30, 0x7C, 0x30, 0x30, 0x30, 0x00], // 'f'
    [0x00, 0x00, 0x3E, 0x66, 0x66, 0x3E, 0x06, 0x3C], // 'g'
    [0x60, 0x60, 0x7C, 0x66, 0x66, 0x66, 0x66, 0x00], // 'h'
    [0x18, 0x00, 0x38, 0x18, 0x18, 0x18, 0x3C, 0x00], // 'i'
    [0x0C, 0x00, 0x1C, 0x0C, 0x0C, 0x6C, 0x38, 0x00], // 'j'
    [0x60, 0x60, 0x66, 0x6C, 0x78, 0x6C, 0x66, 0x00], // 'k'
    [0x38, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00], // 'l'
    [0x00, 0x00, 0x6C, 0x7E, 0x6B, 0x63, 0x63, 0x00], // 'm'
    [0x00, 0x00, 0x7C, 0x66, 0x66, 0x66, 0x66, 0x00], // 'n'
    [0x00, 0x00, 0x3C, 0x66, 0x66, 0x66, 0x3C, 0x00], // 'o'
    [0x00, 0x00, 0x7C, 0x66, 0x66, 0x7C, 0x60, 0x60], // 'p'
    [0x00, 0x00, 0x3E, 0x66, 0x66, 0x3E, 0x06, 0x06], // 'q'
    [0x00, 0x00, 0x7C, 0x66, 0x60, 0x60, 0x60, 0x00], // 'r'
    [0x00, 0x00, 0x3E, 0x60, 0x3C, 0x06, 0x7C, 0x00], // 's'
    [0x30, 0x30, 0x7C, 0x30, 0x30, 0x30, 0x1C, 0x00], // 't'
    [0x00, 0x00, 0x66, 0x66, 0x66, 0x66, 0x3E, 0x00], // 'u'
    [0x00, 0x00, 0x66, 0x66, 0x66, 0x3C, 0x18, 0x00], // 'v'
    [0x00, 0x00, 0x63, 0x63, 0x6B, 0x7F, 0x36, 0x00], // 'w'
    [0x00, 0x00, 0x66, 0x3C, 0x18, 0x3C, 0x66, 0x00], // 'x'
    [0x00, 0x00, 0x66, 0x66, 0x66, 0x3E, 0x06, 0x3C], // 'y'
    [0x00, 0x00, 0x7E, 0x0C, 0x18, 0x30, 0x7E, 0x00], // 'z'
    [0x0E, 0x18, 0x18, 0x70, 0x18, 0x18, 0x0E, 0x00], // '{'
    [0x18, 0x18, 0x18, 0x00, 0x18, 0x18, 0x18, 0x00], // '|'
    [0x70, 0x18, 0x18, 0x0E, 0x18, 0x18, 0x70, 0x00], // '}'
    [0x32, 0x4C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], // '~'
  ];

  function fontGlyph(kind, ch) {
    const cp = String(ch).codePointAt(0) || 32;
    if (kind === '8x8') {
      const idx = cp >= 32 && cp <= 126 ? cp - 32 : 31; // '?' fallback
      return { width: 8, height: 8, advance: 8, rows: FONT8X8[idx] };
    }
    const f = hooks.font || { width: 5, height: 7, placeholder: 63, glyphs: {} };
    const cols = f.glyphs[cp] || f.glyphs[f.placeholder] || [0, 0, 0, 0, 0];
    return { width: f.width, height: f.height, advance: f.width + 1, cols };
  }

  function renderTextBitmap(text, kind, scale, colour) {
    const lines = String(text).replace(/\r\n?/g, '\n').split('\n');
    const sc = scale === 2 ? 2 : 1;
    const sample = fontGlyph(kind, ' ');
    const gh = sample.height;
    const adv = sample.advance;
    const gw = sample.width;
    let maxChars = 0;
    for (const ln of lines) maxChars = Math.max(maxChars, [...ln].length);
    if (maxChars === 0) return null;
    const rawW = (maxChars - 1) * adv + gw;
    const rawH = lines.length * gh + Math.max(0, lines.length - 1);
    const w = rawW * sc;
    const h = rawH * sc;
    const px = new Uint8ClampedArray(w * h * 4);
    const paintBit = (rx, ry) => {
      for (let dy = 0; dy < sc; dy += 1) {
        for (let dx = 0; dx < sc; dx += 1) {
          const i = ((ry * sc + dy) * w + (rx * sc + dx)) * 4;
          px[i] = colour[0];
          px[i + 1] = colour[1];
          px[i + 2] = colour[2];
          px[i + 3] = 255;
        }
      }
    };
    lines.forEach((ln, li) => {
      const oy = li * (gh + 1);
      [...ln].forEach((ch, ci) => {
        const ox = ci * adv;
        const g = fontGlyph(kind, ch);
        if (g.rows) {
          for (let y = 0; y < g.height; y += 1) {
            const row = g.rows[y];
            for (let x = 0; x < g.width; x += 1) {
              if ((row >> (7 - x)) & 1) paintBit(ox + x, oy + y);
            }
          }
        } else if (g.cols) {
          for (let x = 0; x < g.width; x += 1) {
            const col = g.cols[x];
            for (let y = 0; y < g.height; y += 1) {
              if ((col >> y) & 1) paintBit(ox + x, oy + y);
            }
          }
        }
      });
    });
    return { w, h, px };
  }

  // Nearest-neighbour warp of a floating bitmap (P52-13): Scale -> Perspective -> Shear -> Rotate.
  // Inverse-maps every output pixel centre to an exact source pixel so declared palettes hold.
  function warpBitmap(orig, params) {
    const w = orig.w;
    const h = orig.h;
    const angle = Number(params.angle) || 0;
    const sx = Math.max(0.1, Math.min(8, Number(params.sx) || 1));
    const sy = Math.max(0.1, Math.min(8, Number(params.sy) || 1));
    const shx = Math.max(-3, Math.min(3, Number(params.shx) || 0));
    let shy = Math.max(-3, Math.min(3, Number(params.shy) || 0));
    if (Math.abs(1 - shx * shy) < 0.05) shy = 0;
    const persp = Math.max(-0.8, Math.min(0.8, Number(params.persp) || 0));
    const rad = angle * Math.PI / 180;
    const c = Math.cos(rad);
    const s = Math.sin(rad);
    const halfH = Math.max(0.5, (h * sy) / 2);
    const det = 1 - shx * shy;

    const fwd = (ox, oy) => {
      const x1 = ox * sx;
      const y1 = oy * sy;
      const den = Math.max(0.2, 1 + persp * (y1 / halfH));
      const x2 = x1 * den;
      const y2 = y1;
      const x3 = x2 + shx * y2;
      const y3 = shy * x2 + y2;
      return [x3 * c - y3 * s, x3 * s + y3 * c];
    };

    const corners = [
      fwd(-w / 2, -h / 2),
      fwd(w / 2, -h / 2),
      fwd(w / 2, h / 2),
      fwd(-w / 2, h / 2),
    ];
    let minX = Infinity;
    let maxX = -Infinity;
    let minY = Infinity;
    let maxY = -Infinity;
    for (const [cx, cy] of corners) {
      if (cx < minX) minX = cx;
      if (cx > maxX) maxX = cx;
      if (cy < minY) minY = cy;
      if (cy > maxY) maxY = cy;
    }
    const dw = Math.max(1, Math.min(2048, Math.ceil(maxX - minX - 1e-6)));
    const dh = Math.max(1, Math.min(2048, Math.ceil(maxY - minY - 1e-6)));
    const px = new Uint8ClampedArray(dw * dh * 4);
    const spanX = maxX - minX;
    const spanY = maxY - minY;
    for (let dy = 0; dy < dh; dy += 1) {
      const ry = minY + (dy + 0.5) * spanY / dh;
      for (let dx = 0; dx < dw; dx += 1) {
        const rx = minX + (dx + 0.5) * spanX / dw;
        const x3 = rx * c + ry * s;
        const y3 = -rx * s + ry * c;
        const x2 = (x3 - shx * y3) / det;
        const y2 = (-shy * x3 + y3) / det;
        const den = Math.max(0.2, 1 + persp * (y2 / halfH));
        const ox = (x2 / den) / sx;
        const oy = y2 / sy;
        const ux = Math.floor(ox + w / 2);
        const uy = Math.floor(oy + h / 2);
        if (ux < 0 || uy < 0 || ux >= w || uy >= h) continue;
        const si = (uy * w + ux) * 4;
        if (!orig.px[si + 3]) continue;
        const di = (dy * dw + dx) * 4;
        px[di] = orig.px[si];
        px[di + 1] = orig.px[si + 1];
        px[di + 2] = orig.px[si + 2];
        px[di + 3] = 255;
      }
    }
    return { w: dw, h: dh, px };
  }

  function errText(err) {
    return String((err && err.message) || err || 'unknown error').slice(0, 200);
  }

  // ------------------------------------------------------------ the listing

  // Reads the main script's art. Returns the listing, or null with the reason shown.
  async function list() {
    const r = hooks.listArt();
    if (!r) return null;
    if (!r.valid) {
      art = null;
      await hooks.showResult(r);
      return null;
    }
    art = r;
    return r;
  }

  function line(text, cls) {
    const row = document.createElement('div');
    row.className = `line ${cls || ''}`.trim();
    row.appendChild(desk.label(text));
    return row;
  }

  function cols(win) {
    return Math.max(12, Math.floor((win.rect.w - 16 * desk.px()) / (desk.advance * desk.px())));
  }

  function fit(text, n) {
    const chars = [...text];
    return chars.length <= n ? text : `${chars.slice(0, Math.max(1, n - 3)).join('')}...`;
  }

  async function openArt() {
    if (!await hooks.ready('Art')) return null;
    if (!await list()) return null;
    if (!artWin) {
      const a = screen.area.getBoundingClientRect();
      artWin = desk.window(screen, {
        id: 'art', title: 'Art', x: 24, y: Math.min(120, a.height * 0.2), w: Math.min(Math.max(520, Math.round(a.width * 0.42)), a.width - 24), h: Math.min(Math.max(380, Math.round(a.height * 0.55)), a.height - 36), minW: 200, minH: 110,
        onMessage: async (msg) => {
          if (msg.kind === 'close') { artWin.close(); artWin = null; return; }
          if (msg.kind === 'resize') { renderArt(); return; }
          if (msg.kind === 'gadget' && msg.id.startsWith('img:')) await openImage(msg.id.slice(4));
          if (msg.kind === 'gadget' && msg.id === 'new-image') openForm(null);
          if (msg.kind === 'gadget' && msg.id === 'import-png') await importPng();
        },
      });
    }
    renderArt();
    artWin.toFront();
    artWin.activate();
    return artWin;
  }

  function renderArt() {
    if (!artWin) return;
    const n = cols(artWin);
    const out = [];
    if (!art) out.push(line(fit('No listing: the main script did not check.', n)));
    else if (!art.images.length) out.push(line(fit(`${hooks.mainScript()} declares no images.`, n)));
    else {
      out.push(line(fit(art.palette.length ? `Palette: ${art.palette.length} colour(s)` : 'Palette: any colour', n)));
      const listEl = document.createElement('div');
      listEl.className = 'list';
      for (const img of art.images) {
        const where = img.file ? img.file : `rows in ${img.script}:${img.line}`;
        const b = desk.button(artWin, `img:${img.name}`, fit(`${img.name} ${img.width}x${img.height} ${where}`, n - 2), { cls: 'item' });
        b.setAttribute('aria-label', `${img.name}, ${img.width} by ${img.height}, ${where}`);
        listEl.appendChild(b);
      }
      out.push(listEl);
    }
    const row = document.createElement('div');
    row.className = 'row';
    row.append(desk.button(artWin, 'new-image', 'New image'), desk.button(artWin, 'import-png', 'Import PNG'));
    out.push(row);
    artWin.body.replaceChildren(...out);
  }

  async function openImage(name) {
    if (!art && !await list()) return null;
    const img = art.images.find((i) => i.name === name);
    if (!img) { await desk.requester(artWin || hooks.home(), { title: 'Art', lines: [`The script declares no image "${name}".`] }); return null; }
    if (!img.file) {
      // Inline rows are script text; P47-02 writes no script (D-196 item 1).
      const pick = await desk.requester(artWin || hooks.home(), {
        title: 'Art', lines: [`${img.name} is written as rows in ${img.script}.`, 'The pixel editor paints PNG images only; the rows open read-only.'],
        buttons: [{ id: 'show', label: 'Show rows' }, { id: 'ok', label: 'OK' }],
      });
      if (pick === 'show') hooks.openScript(img.script, img.line, 0);
      return null;
    }
    let ed = editors.get(name);
    if (ed) { ed.win.toFront(); ed.win.activate(); return ed.win; }
    const px = hooks.readPixels(img.file);
    if (!px) {
      await desk.requester(artWin || hooks.home(), { title: 'Art', tone: 'fault', lines: [`${img.file} could not be read as a PNG.`] });
      return null;
    }
    ed = makeEditor(img, px);
    editors.set(name, ed);
    return ed.win;
  }

  // ------------------------------------------------------------ one editor

  function makeEditor(img, px) {
    const W = px.width;
    const H = px.height;
    const E = {
      img,
      pixels: px.rgba, // Uint8ClampedArray, W*H*4, alpha 0 or 255
      opened: px.rgba.slice(), // as read; back to these pixels means back to the file's own bytes
      tool: 'pencil',
      colour: [0, 0, 0, 255],
      colour2: [0, 0, 0, 0], // the secondary button's colour; transparent is Deluxe Paint's background
      zoom: Math.max(1, Math.min(16, Math.floor(480 / Math.max(W, H)) || 1)),
      brush: 1, // the square brush's side, one of BRUSHES (P52-02)
      dotted: false, // the dotted setting paints the checker's own pixels only
      mode: 'color', // how a stroke chooses colours: colour, dither, shade, smear, tint (P52-05)
      custom: null, // a picked-up bitmap standing in for the square brush (P52-03)
      own: null, // the panel's colour list when no palette is declared (P52-06)
      range: null, // the panel's range over that list: a start and a length (P52-06)
      rangeAnchor: null, // the index a first Shift-click picked, waiting for the range's end (P52-06)
      cycling: false, // the canvas is showing the range rotated (P52-07)
      cycleRate: 2, // steps a second while cycling, one of CYCLE_RATES
      cycleShift: 0, // how many entries the canvas shows the range moved on
      stencil: null, // one byte a pixel, 1 where a write may land (P52-08)
      lock: null, // the colour no write may paint over (P52-08)
      matte: null, // the colour a picked-up brush drops while stamping (P52-08)
      symX: false, // mirror horizontally about the frame's centre (P52-09)
      symY: false, // mirror vertically about the frame's centre (P52-09)
      sel: null, // active selection marquee { x, y, w, h } or dragging box (P52-10)
      floating: null, // floating paste { x, y, w, h, px, canvas } before commit (P52-10)
      grab: null, // the box the Grab tool is dragging, before it becomes a brush
      grid: img.frame_width < W || img.frame_height < H,
      frameIdx: 0,
      onion: false,
      openedFrames: [img.frame_width, img.frame_height],
      textFont: '5x7',
      textScale: 1,
      textWin: null,
      warpWin: null,
      layers: [{ id: 1, name: 'Layer 1', visible: true, px: px.rgba.slice() }],
      activeLayer: 0,
      nextLayerId: 2,
      visibleBars: new Set(['modes', 'tools']),
      undocked: new Set(),
      barWins: new Map(),
      undo: [],
      redo: [],
      preview: null, // index into the animations for this image
      stroke: null,
      error: '',
    };
    // A starting colour: the first opaque pixel, or the palette's first colour.
    const pal = art.palette;
    if (pal.length) E.colour = [...pal[0], 255];
    else for (let i = 0; i < E.pixels.length; i += 4) if (E.pixels[i + 3]) { E.colour = [E.pixels[i], E.pixels[i + 1], E.pixels[i + 2], 255]; break; }

    const sheet = document.createElement('canvas');
    sheet.width = W;
    sheet.height = H;
    const sctx = sheet.getContext('2d');
    const view = document.createElement('div');
    view.className = 'paint-view';
    const canvas = document.createElement('canvas');
    canvas.className = 'paint-canvas';
    canvas.setAttribute('aria-label', `${img.name} pixels`);
    // The footprint cursor (P52-02) sits over the canvas and shows, in the sheet's own pixels,
    // what the next click covers before anything is painted.
    const cursorEl = document.createElement('div');
    cursorEl.className = 'paint-cursor';
    cursorEl.setAttribute('aria-hidden', 'true');
    cursorEl.hidden = true;
    const sheetEl = document.createElement('div');
    sheetEl.className = 'paint-sheet';
    sheetEl.append(canvas, cursorEl);
    view.appendChild(sheetEl);
    const ctx = canvas.getContext('2d');
    let hovered = null; // the sheet pixel the pointer is over, so a zoom redraw can place the cursor
    let xyEl = null; // the readout of that pixel, rebuilt by every render() (P52-02)

    function placeCursor(x, y) {
      hovered = [x, y];
      const z = E.zoom;
      const box = footprintBox();
      const cb = E.custom;
      cursorEl.style.left = `${(x + box.ox) * z}px`;
      cursorEl.style.top = `${(y + box.oy) * z}px`;
      cursorEl.style.width = `${box.w * z}px`;
      cursorEl.style.height = `${box.h * z}px`;
      // A dotted brush skips every other pixel, so the cursor shows the checker it will paint. A
      // picked-up brush shows its own pixels instead, its transparent ones included (P52-03).
      const dotted = !cb && E.dotted && box.w > 1;
      cursorEl.style.backgroundImage = cb ? `url(${cb.url})` : '';
      cursorEl.style.backgroundColor = cb ? 'transparent' : '';
      cursorEl.style.backgroundSize = cb ? `${box.w * z}px ${box.h * z}px` : dotted ? `${2 * z}px ${2 * z}px` : '';
      cursorEl.classList.toggle('dotted', dotted);
      cursorEl.hidden = false;
      if (xyEl) xyEl.textContent = `${x}, ${y}`;
    }

    function hideCursor() {
      hovered = null;
      cursorEl.hidden = true;
      if (xyEl) xyEl.textContent = NOT_ON_SHEET;
    }
    const prevCanvas = document.createElement('canvas');
    prevCanvas.className = 'paint-preview';
    prevCanvas.width = img.frame_width;
    prevCanvas.height = img.frame_height;
    const pctx = prevCanvas.getContext('2d');
    const colourInput = document.createElement('input');
    colourInput.type = 'color';
    colourInput.className = 'sr';
    colourInput.tabIndex = -1;
    let pickMode = 'add';
    let addOpened = false;
    let pendingAdd = null;
    let editIdx = -1;
    let editFrom = null;
    let editBefore = null;
    let editPushed = false;
    colourInput.addEventListener('input', () => {
      const v = colourInput.value;
      const c = [parseInt(v.slice(1, 3), 16), parseInt(v.slice(3, 5), 16), parseInt(v.slice(5, 7), 16), 255];
      if (pickMode === 'edit' && editIdx >= 0 && E.own && editIdx < E.own.length && editBefore) {
        for (let li = 0; li < E.layers.length; li += 1) {
          const dst = E.layers[li].px;
          const src = editBefore.layers[li].px;
          dst.set(src);
          for (let i = 0; i < src.length; i += 4) {
            if (src[i + 3] === 255 && src[i] === editFrom[0] && src[i + 1] === editFrom[1] && src[i + 2] === editFrom[2]) {
              if (stencilAllows((i >> 2) % W, Math.floor(i / 4 / W))) {
                dst[i] = c[0];
                dst[i + 1] = c[1];
                dst[i + 2] = c[2];
              }
            }
          }
        }
        E.own[editIdx] = [c[0], c[1], c[2]];
        E.colour = c;
        if (!editPushed) { pushUndo(editBefore); editPushed = true; }
        sync();
        commit();
        return;
      }
      E.colour = c;
      if (E.tool === 'eraser' || E.tool === 'pick') E.tool = 'pencil';
      if (!art.palette.length) {
        colours();
        if (addOpened) {
          if (pendingAdd !== null && pendingAdd < E.own.length) {
            E.own[pendingAdd] = [c[0], c[1], c[2]];
          } else if (!E.own.some((p) => p[0] === c[0] && p[1] === c[1] && p[2] === c[2])) {
            E.own.push([c[0], c[1], c[2]]);
            pendingAdd = E.own.length - 1;
          }
        } else {
          addOwn(E.colour);
        }
      }
      render();
    });
    colourInput.addEventListener('change', () => {
      pickMode = 'add';
      addOpened = false;
      pendingAdd = null;
      editIdx = -1;
      editFrom = null;
      editBefore = null;
      editPushed = false;
    });

    function activePx() {
      return E.layers[E.activeLayer].px;
    }

    function compositeLayers(out = E.pixels, list = E.layers) {
      out.fill(0);
      for (const layer of list) {
        if (!layer.visible) continue;
        const src = layer.px;
        for (let i = 0; i < src.length; i += 4) {
          if (src[i + 3] !== 255) continue;
          out[i] = src[i];
          out[i + 1] = src[i + 1];
          out[i + 2] = src[i + 2];
          out[i + 3] = 255;
        }
      }
    }

    function sync() {
      compositeLayers();
      sctx.putImageData(new ImageData(E.pixels, W, H), 0, 0);
      draw();
    }

    let checkCell = 0;
    let checkPat = null;
    let onionCanvas = null;
    function draw() {
      const z = E.zoom;
      if (canvas.width !== W * z || canvas.height !== H * z) { canvas.width = W * z; canvas.height = H * z; }
      ctx.imageSmoothingEnabled = false;
      // A two-tone check shows transparent pixels as transparent, not as a colour.
      const cell = Math.max(4, z * 2);
      if (cell !== checkCell || !checkPat) {
        const tile = document.createElement('canvas');
        tile.width = cell * 2;
        tile.height = cell * 2;
        const tc = tile.getContext('2d');
        tc.fillStyle = '#d8d4c8';
        tc.fillRect(0, 0, tile.width, tile.height);
        tc.fillStyle = '#bcb7aa';
        tc.fillRect(cell, 0, cell, cell);
        tc.fillRect(0, cell, cell, cell);
        checkPat = ctx.createPattern(tile, 'repeat');
        checkCell = cell;
      }
      ctx.fillStyle = checkPat;
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(E.cycling ? cycledSheet() : sheet, 0, 0, W * z, H * z);
      // Outside the stencil the picture is washed out, so the area a stroke may reach is visible.
      const scrim = stencilScrim();
      if (scrim) ctx.drawImage(scrim, 0, 0, W * z, H * z);
      if (E.grid) {
        if (z >= 4) {
          ctx.fillStyle = 'rgba(58, 102, 144, 0.25)';
          for (let x = 1; x < W; x++) ctx.fillRect(x * z, 0, 1, canvas.height);
          for (let y = 1; y < H; y++) ctx.fillRect(0, y * z, canvas.width, 1);
        }
        if (img.frame_width && img.frame_height && (img.frame_width < W || img.frame_height < H)) {
          ctx.fillStyle = 'rgba(58, 102, 144, 0.8)';
          for (let x = img.frame_width; x < W; x += img.frame_width) ctx.fillRect(x * z, 0, 1, canvas.height);
          for (let y = img.frame_height; y < H; y += img.frame_height) ctx.fillRect(0, y * z, canvas.width, 1);
        }
      }
      if (E.symX || E.symY) {
        const fw = img.frame_width || W;
        const fh = img.frame_height || H;
        ctx.fillStyle = 'rgba(208, 96, 42, 0.55)';
        if (E.symX) for (let fx = 0; fx < W; fx += fw) ctx.fillRect(Math.floor((fx + fw / 2) * z), 0, 1, canvas.height);
        if (E.symY) for (let fy = 0; fy < H; fy += fh) ctx.fillRect(0, Math.floor((fy + fh / 2) * z), canvas.width, 1);
      }
      if (E.onion && E.frameIdx > 0 && E.frameIdx < frameCount()) {
        const prevR = frameRect(E.frameIdx - 1);
        const curR = frameRect(E.frameIdx);
        if (!onionCanvas) onionCanvas = document.createElement('canvas');
        if (onionCanvas.width !== prevR.w || onionCanvas.height !== prevR.h) {
          onionCanvas.width = prevR.w;
          onionCanvas.height = prevR.h;
        }
        const octx = onionCanvas.getContext('2d');
        octx.clearRect(0, 0, prevR.w, prevR.h);
        octx.globalCompositeOperation = 'source-over';
        octx.drawImage(sheet, prevR.x, prevR.y, prevR.w, prevR.h, 0, 0, prevR.w, prevR.h);
        octx.globalCompositeOperation = 'source-atop';
        octx.fillStyle = 'rgba(48, 128, 224, 0.6)';
        octx.fillRect(0, 0, prevR.w, prevR.h);
        octx.globalCompositeOperation = 'source-over';
        ctx.save();
        ctx.globalAlpha = 0.45;
        ctx.drawImage(onionCanvas, 0, 0, prevR.w, prevR.h, curR.x * z, curR.y * z, curR.w * z, curR.h * z);
        ctx.restore();
      }
      if (frameCount() > 1) {
        const fr = frameRect(E.frameIdx);
        ctx.save();
        ctx.strokeStyle = 'rgba(208, 96, 42, 0.9)';
        ctx.lineWidth = 1;
        ctx.strokeRect(fr.x * z + 0.5, fr.y * z + 0.5, fr.w * z - 1, fr.h * z - 1);
        ctx.restore();
      }
      // A shape being dragged shows its outline where it would land, in the colour it will use,
      // so a filled shape's drag reads before its interior covers the sheet.
      if (E.stroke && E.stroke.shape) {
        const sh = E.stroke.shape;
        const c = sh.button === 2 ? E.colour2 : E.colour;
        ctx.fillStyle = c[3] ? `rgb(${c[0]}, ${c[1]}, ${c[2]})` : 'rgba(208, 96, 42, 0.9)';
        const frame = !E.stroke.stencil && (E.symX || E.symY) ? frameOrigin(sh.x0, sh.y0) : null;
        shapePixels(OUTLINE_OF[sh.kind] || sh.kind, [sh.x0, sh.y0], [sh.x1, sh.y1], sh.shift, (x, y) => {
          if (frame) {
            withSymmetry(x, y, frame, (px, py) => {
              if (px >= 0 && py >= 0 && px < W && py < H) ctx.fillRect(px * z, py * z, z, z);
            });
            return;
          }
          if (x < 0 || y < 0 || x >= W || y >= H) return;
          ctx.fillRect(x * z, y * z, z, z);
        });
      }
      // While the Grab tool drags a box, its outline shows what the brush will be.
      if (E.grab) {
        const g = E.grab;
        const gx = Math.min(g.x0, g.x1);
        const gy = Math.min(g.y0, g.y1);
        const gw = Math.abs(g.x1 - g.x0) + 1;
        const gh = Math.abs(g.y1 - g.y0) + 1;
        ctx.fillStyle = 'rgba(208, 96, 42, 0.9)';
        ctx.fillRect(gx * z, gy * z, gw * z, 1);
        ctx.fillRect(gx * z, (gy + gh) * z - 1, gw * z, 1);
        ctx.fillRect(gx * z, gy * z, 1, gh * z);
        ctx.fillRect((gx + gw) * z - 1, gy * z, 1, gh * z);
      }
      if (E.sel) {
        const s = E.sel.dragging ? { x: Math.min(E.sel.x0, E.sel.x1), y: Math.min(E.sel.y0, E.sel.y1), w: Math.abs(E.sel.x1 - E.sel.x0) + 1, h: Math.abs(E.sel.y1 - E.sel.y0) + 1 } : E.sel;
        ctx.save();
        ctx.strokeStyle = 'rgba(58, 102, 144, 0.95)';
        ctx.lineWidth = 1;
        ctx.setLineDash([4, 3]);
        ctx.strokeRect(s.x * z + 0.5, s.y * z + 0.5, s.w * z - 1, s.h * z - 1);
        ctx.restore();
      }
      if (E.floating) {
        const f = E.floating;
        ctx.drawImage(f.canvas, f.x * z, f.y * z, f.w * z, f.h * z);
        ctx.save();
        ctx.strokeStyle = 'rgba(208, 96, 42, 0.95)';
        ctx.lineWidth = 1;
        ctx.setLineDash([3, 2]);
        ctx.strokeRect(f.x * z + 0.5, f.y * z + 0.5, f.w * z - 1, f.h * z - 1);
        ctx.restore();
      }
      // The cursor is placed in sheet pixels, so a zoom change or a new brush size moves it too.
      if (hovered) placeCursor(hovered[0], hovered[1]);
    }

    function at(e) {
      const r = canvas.getBoundingClientRect();
      const x = Math.floor((e.clientX - r.left) * W / r.width);
      const y = Math.floor((e.clientY - r.top) * H / r.height);
      return x >= 0 && y >= 0 && x < W && y < H ? [x, y] : null;
    }

    // A stencil confines every write to the pixels it covers (P52-08). setPixel is the one write
    // path, so modes, shapes, fills, stamps, and Remap all obey the mask by construction.
    function stencilAllows(x, y) {
      return !E.stencil || E.stencil[y * W + x] === 1;
    }

    // Writes one pixel of the active layer, or refuses: hidden layer, outside the stencil, or
    // over the locked colour, which is the sheet's background when the author locks it (P52-08).
    function setPixel(x, y, c) {
      const layer = E.layers[E.activeLayer];
      if (!layer || !layer.visible) return false;
      const i = (y * W + x) * 4;
      const d = layer.px;
      if (!stencilAllows(x, y)) return false;
      if (E.lock && d[i + 3] === 255 && d[i] === E.lock[0] && d[i + 1] === E.lock[1] && d[i + 2] === E.lock[2]) return false;
      if (c[3] === 0) {
        if (d[i + 3] === 0) return false;
        d[i] = 0; d[i + 1] = 0; d[i + 2] = 0; d[i + 3] = 0;
        return true;
      }
      if (d[i] === c[0] && d[i + 1] === c[1] && d[i + 2] === c[2] && d[i + 3] === 255) return false;
      d[i] = c[0]; d[i + 1] = c[1]; d[i + 2] = c[2]; d[i + 3] = 255;
      return true;
    }

    // Symmetry mirrors about the centre of the frame where the stroke started (P52-09).
    function frameOrigin(cx, cy) {
      const fw = img.frame_width || W;
      const fh = img.frame_height || H;
      return { fx: Math.floor(cx / fw) * fw, fy: Math.floor(cy / fh) * fh, fw, fh };
    }

    function frameCols() { return Math.max(1, Math.floor(W / (img.frame_width || W))); }
    function frameRows() { return Math.max(1, Math.floor(H / (img.frame_height || H))); }
    function frameCount() { return frameCols() * frameRows(); }
    function frameRect(idx) {
      const colsN = frameCols();
      const fw = img.frame_width || W;
      const fh = img.frame_height || H;
      return { x: (idx % colsN) * fw, y: Math.floor(idx / colsN) * fh, w: fw, h: fh };
    }

    function chooseFrameGrid(targetCount) {
      if (targetCount < 1 || W > 2048 || H > 2048) return null;
      let best = null;
      for (let c = 1; c <= targetCount; c += 1) {
        if (targetCount % c !== 0) continue;
        const r = targetCount / c;
        if (W % c !== 0 || H % r !== 0) continue;
        const fw = W / c;
        const fh = H / r;
        if (fw < 1 || fh < 1 || fw > 320 || fh > 180) continue;
        const score = (fh === img.frame_height ? 0 : 1000000) + (fw === img.frame_width ? 0 : 100000)
          + (fw - img.frame_width) ** 2 + (fh - img.frame_height) ** 2;
        if (!best || score < best.score) best = { fw, fh, cols: c, rows: r, score };
      }
      return best;
    }

    function resliceBuffer(srcPx, oldFw, oldFh, newFw, newFh, order) {
      const oldCols = Math.max(1, Math.floor(W / oldFw));
      const newCols = Math.max(1, Math.floor(W / newFw));
      const out = new Uint8ClampedArray(W * H * 4);
      const cw = Math.min(oldFw, newFw);
      const ch = Math.min(oldFh, newFh);
      for (let dstIdx = 0; dstIdx < order.length; dstIdx += 1) {
        const srcIdx = order[dstIdx];
        if (srcIdx < 0) continue;
        const sx0 = (srcIdx % oldCols) * oldFw;
        const sy0 = Math.floor(srcIdx / oldCols) * oldFh;
        const dx0 = (dstIdx % newCols) * newFw;
        const dy0 = Math.floor(dstIdx / newCols) * newFh;
        for (let y = 0; y < ch; y += 1) {
          for (let x = 0; x < cw; x += 1) {
            const si = ((sy0 + y) * W + (sx0 + x)) * 4;
            const di = ((dy0 + y) * W + (dx0 + x)) * 4;
            out[di] = srcPx[si];
            out[di + 1] = srcPx[si + 1];
            out[di + 2] = srcPx[si + 2];
            out[di + 3] = srcPx[si + 3];
          }
        }
      }
      return out;
    }

    async function editFrames(kind) {
      const curCount = frameCount();
      const targetCount = kind === 'del' ? curCount - 1 : curCount + 1;
      if (targetCount < 1) {
        await desk.requester(E.win, { title: 'Frames', lines: ['Cannot delete the only frame in the sheet.'] });
        return;
      }
      const grid = chooseFrameGrid(targetCount);
      if (!grid) {
        await desk.requester(E.win, {
          title: 'Frames',
          lines: [
            `Cannot re-slice ${W}x${H} into ${targetCount} frame(s) without resizing the sheet (D-240).`,
            'Create a new image if you need a different sheet size.',
          ],
        });
        return;
      }
      const order = [];
      let nextIdx = E.frameIdx;
      if (kind === 'insert' || kind === 'dup') {
        for (let i = 0; i <= E.frameIdx; i += 1) order.push(i);
        order.push(kind === 'dup' ? E.frameIdx : -1);
        for (let i = E.frameIdx + 1; i < curCount; i += 1) order.push(i);
        nextIdx = E.frameIdx + 1;
      } else {
        for (let i = 0; i < curCount; i += 1) if (i !== E.frameIdx) order.push(i);
        nextIdx = Math.min(E.frameIdx, targetCount - 1);
      }
      const nextLayers = E.layers.map((l) => ({
        id: l.id,
        name: l.name,
        visible: l.visible,
        px: resliceBuffer(l.px, img.frame_width, img.frame_height, grid.fw, grid.fh, order),
      }));
      const nextPixels = new Uint8ClampedArray(W * H * 4);
      compositeLayers(nextPixels, nextLayers);
      const encOut = hooks.encode(W, H, nextPixels);
      if (!encOut.ok) {
        await desk.requester(E.win, { title: 'Frames', tone: 'fault', lines: ['The Studio could not write this sheet as a PNG:', encOut.error] });
        return;
      }
      const res = hooks.setImageFrames({ name: img.name, fw: grid.fw, fh: grid.fh, png: encOut.bytes });
      if (!res) return;
      if (!res.written) {
        if (res.refused) await desk.requester(E.win, { title: 'Frames', tone: 'fault', lines: ['The frame edit was refused:', res.refused] });
        else if (res.result) await hooks.showResult(res.result);
        return;
      }
      pushUndo(snapshot());
      E.layers = nextLayers;
      E.pixels = nextPixels;
      img.frame_width = grid.fw;
      img.frame_height = grid.fh;
      E.frameIdx = nextIdx;
      E.grid = img.frame_width < W || img.frame_height < H;
      prevCanvas.width = img.frame_width;
      prevCanvas.height = img.frame_height;
      E.sel = null;
      E.floating = null;
      E.error = '';
      sync();
      render();
    }

    function withSymmetry(x, y, frame, visit) {
      const mx = 2 * frame.fx + frame.fw - 1 - x;
      const my = 2 * frame.fy + frame.fh - 1 - y;
      visit(x, y, false, false);
      if (E.symX && mx !== x) visit(mx, y, true, false);
      if (E.symY && my !== y) visit(x, my, false, true);
      if (E.symX && E.symY && mx !== x && my !== y) visit(mx, my, true, true);
    }

    // The footprint the next click covers: the square brush, or a picked-up bitmap (P52-03). An
    // odd side centres on the pixel under the pointer, and an even one takes that pixel as the
    // block's top-left, as Deluxe Paint's 2-pixel brush does.
    function footprintBox() {
      const cb = E.custom;
      const w = cb ? cb.w : E.brush;
      const h = cb ? cb.h : E.brush;
      return { w, h, ox: -Math.floor((w - 1) / 2), oy: -Math.floor((h - 1) / 2) };
    }

    // The colours a drawing mode may choose among are the panel's own list (P52-06), so a mode, the
    // range selector, and Remap all count in the same indices (D-242, D-243).

    const indexOfColour = (list, c) => list.findIndex((p) => p[0] === c[0] && p[1] === c[1] && p[2] === c[2]);

    // What one pixel of a stroke takes under a drawing mode (P52-05), or null to leave it as it is.
    // Every mode picks from the stroke's own colour list, so no mode writes a colour the sheet had
    // no right to: Dither alternates with the entry after the chosen one, Shade steps one entry on
    // from the pixel's own colour, Smear carries the colour the brush just moved off, and Tint maps
    // the secondary colour onto the primary (and back under the right button).
    function modePixel(mode, x, y, c, sx, sy) {
      const list = E.stroke ? E.stroke.colours : [];
      const i = (y * W + x) * 4;
      const d = activePx();
      switch (mode) {
        case 'dither': {
          const k = indexOfColour(list, c);
          return k < 0 ? c : ((x + y) & 1 ? list[(k + 1) % list.length] : list[k]);
        }
        case 'shade': {
          if (!d[i + 3]) return null;
          const key = y * W + x;
          if (E.stroke && E.stroke.visited && E.stroke.visited.has(key)) return null;
          const right = Boolean(E.stroke && E.stroke.button === 2);
          const r = rangeNow();
          // An explicit Shift-clicked sub-range walks that ramp (D-243); otherwise Shade darkens
          // on left-drag and lightens on right-drag (directly on free-colour sheets, or snapped to
          // a strictly darker/lighter entry on a declared palette).
          if (r.len < list.length) {
            const k = indexOfColour(list, [d[i], d[i + 1], d[i + 2]]);
            const end = Math.min(list.length, r.start + r.len);
            if (right) {
              if (k <= r.start || k >= end) return null;
              if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
              return list[k - 1];
            }
            if (k < r.start || k + 1 >= end) return null;
            if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
            return list[k + 1];
          }
          const stepRgb = (v) => (right
            ? (v === 255 ? 255 : Math.max(v + 1, Math.round(v + (255 - v) * 0.18)))
            : (v === 0 ? 0 : Math.min(v - 1, Math.round(v * 0.82))));
          const tr = stepRgb(d[i]);
          const tg = stepRgb(d[i + 1]);
          const tb = stepRgb(d[i + 2]);
          if (!art.palette.length) {
            if (tr === d[i] && tg === d[i + 1] && tb === d[i + 2]) return null;
            if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
            return [tr, tg, tb, 255];
          }
          const luma = (pr, pg, pb) => 299 * pr + 587 * pg + 114 * pb;
          const curL = luma(d[i], d[i + 1], d[i + 2]);
          let best = null;
          let bestDist = Infinity;
          for (let m = 0; m < list.length; m += 1) {
            const p = list[m];
            const pl = luma(p[0], p[1], p[2]);
            if (right ? pl <= curL : pl >= curL) continue;
            const dist = (p[0] - tr) ** 2 + (p[1] - tg) ** 2 + (p[2] - tb) ** 2;
            if (dist < bestDist) { bestDist = dist; best = p; }
          }
          if (!best) return null;
          if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
          return [best[0], best[1], best[2], 255];
        }
        case 'smear': {
          // Where the brush came from, pixel for pixel; empty air does not erase painted art.
          if (!sx && !sy) return null;
          const ux = x - sx;
          const uy = y - sy;
          if (ux < 0 || uy < 0 || ux >= W || uy >= H) return null;
          const j = (uy * W + ux) * 4;
          if (!d[j + 3]) return null;
          return [d[j], d[j + 1], d[j + 2], 255];
        }
        case 'tint': {
          if (!d[i + 3] || !c[3]) return null;
          const key = y * W + x;
          if (E.stroke && E.stroke.visited && E.stroke.visited.has(key)) return null;
          if (!art.palette.length) {
            const nr = Math.round(d[i] + (c[0] - d[i]) * 0.3);
            const ng = Math.round(d[i + 1] + (c[1] - d[i + 1]) * 0.3);
            const nb = Math.round(d[i + 2] + (c[2] - d[i + 2]) * 0.3);
            if (nr === d[i] && ng === d[i + 1] && nb === d[i + 2]) return null;
            if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
            return [nr, ng, nb, 255];
          }
          if (!list.length) return null;
          const tr = (d[i] + c[0]) >> 1;
          const tg = (d[i + 1] + c[1]) >> 1;
          const tb = (d[i + 2] + c[2]) >> 1;
          let best = list[0];
          let bestDist = Infinity;
          for (let m = 0; m < list.length; m += 1) {
            const p = list[m];
            const dist = (p[0] - tr) ** 2 + (p[1] - tg) ** 2 + (p[2] - tb) ** 2;
            if (dist < bestDist) { bestDist = dist; best = p; }
          }
          if (E.stroke && E.stroke.visited) E.stroke.visited.add(key);
          return [best[0], best[1], best[2], 255];
        }
        case 'replace': {
          const right = Boolean(E.stroke && E.stroke.button === 2);
          const from = right ? E.colour : E.colour2;
          const to = right ? E.colour2 : E.colour;
          const match = from[3] === 0
            ? !d[i + 3]
            : (d[i + 3] === 255 && d[i] === from[0] && d[i + 1] === from[1] && d[i + 2] === from[2]);
          return match ? to : null;
        }
        default:
          return c;
      }
    }

    // Stamps the footprint at (cx, cy), having come from `prev` so Smear knows which way the brush
    // is going. The dotted setting keeps the checker's own pixels, anchored to the sheet rather
    // than to the brush, so a dragged dotted brush dithers instead of filling in. Pixels past the
    // sheet's edge are dropped, so a stroke at the border is clipped, not wrapped.
    function stamp(cx, cy, c, prev) {
      const box = footprintBox();
      const cb = E.custom;
      const sx = prev ? cx - prev[0] : 0;
      const sy = prev ? cy - prev[1] : 0;
      // A mode changes only what an opaque pencil mark writes: the Eraser erases, and a transparent
      // colour is an erase under every mode except Replace (whose two entries are the colours) and
      // Shade (where the right button steps backward along the range).
      const mode = E.tool === 'eraser' || (c[3] === 0 && E.mode !== 'replace' && E.mode !== 'shade') ? 'color' : E.mode;
      const frame = (E.symX || E.symY) ? frameOrigin(cx, cy) : null;
      let changed = false;
      const pending = mode === 'smear' && !cb ? [] : null;
      const writeAt = (px, py, want) => {
        if (px < 0 || py < 0 || px >= W || py >= H) return;
        if (setPixel(px, py, want)) changed = true;
      };
      for (let dy = 0; dy < box.h; dy++) {
        for (let dx = 0; dx < box.w; dx++) {
          const x = cx + box.ox + dx;
          const y = cy + box.oy + dy;
          if (x < 0 || y < 0 || x >= W || y >= H) continue;
          if (cb) {
            // The grab keeps its transparency: an empty pixel paints nothing. A transparent colour
            // (the Eraser, or the secondary button while it is transparent) takes the brush's shape
            // and clears it, so the two buttons still work with a picked-up brush.
            const k = (dy * box.w + dx) * 4;
            if (!cb.px[k + 3]) continue;
            const want = c[3] === 0 ? [0, 0, 0, 0] : [cb.px[k], cb.px[k + 1], cb.px[k + 2], 255];
            // The matte makes one colour transparent while stamping (P52-08): a grabbed region
            // drops the background it was picked up with instead of carrying it along.
            if (E.matte && want[3] && want[0] === E.matte[0] && want[1] === E.matte[1] && want[2] === E.matte[2]) continue;
            if (frame) withSymmetry(x, y, frame, (px, py) => writeAt(px, py, want));
            else writeAt(x, y, want);
            continue;
          }
          if (E.dotted && box.w > 1 && ((x + y) & 1)) continue;
          if (frame) {
            withSymmetry(x, y, frame, (px, py, flipX, flipY) => {
              if (px < 0 || py < 0 || px >= W || py >= H) return;
              const want = mode === 'color' ? c : modePixel(mode, px, py, c, flipX ? -sx : sx, flipY ? -sy : sy);
              if (!want) return;
              if (pending) pending.push([px, py, want]);
              else if (setPixel(px, py, want)) changed = true;
            });
          } else {
            const want = mode === 'color' ? c : modePixel(mode, x, y, c, sx, sy);
            if (!want) continue;
            if (pending) pending.push([x, y, want]);
            else if (setPixel(x, y, want)) changed = true;
          }
        }
      }
      if (pending) {
        for (let i = 0; i < pending.length; i += 1) {
          const [px, py, want] = pending[i];
          if (setPixel(px, py, want)) changed = true;
        }
      }
      return changed;
    }

    // Takes the dragged box as the brush: its own pixels, transparency and all, so a stamp writes
    // back exactly what the sheet held and stays inside the palette the sheet already used. No
    // pixel changes and no undo step is taken, because a grab edits nothing.
    function endGrab() {
      const g = E.grab;
      E.grab = null;
      if (!g) return;
      const x0 = Math.min(g.x0, g.x1);
      const y0 = Math.min(g.y0, g.y1);
      const w = Math.abs(g.x1 - g.x0) + 1;
      const h = Math.abs(g.y1 - g.y0) + 1;
      const px = new Uint8ClampedArray(w * h * 4);
      for (let j = 0; j < h; j++) {
        for (let i = 0; i < w; i++) {
          const s = ((y0 + j) * W + x0 + i) * 4;
          const d = (j * w + i) * 4;
          px[d] = E.pixels[s]; px[d + 1] = E.pixels[s + 1]; px[d + 2] = E.pixels[s + 2]; px[d + 3] = E.pixels[s + 3];
        }
      }
      // The bitmap becomes a data URL once, so the footprint cursor can draw the brush itself.
      const c = document.createElement('canvas');
      c.width = w;
      c.height = h;
      c.getContext('2d').putImageData(new ImageData(px, w, h), 0, 0);
      E.custom = { w, h, px, from: [x0, y0], url: c.toDataURL() };
      E.tool = 'pencil'; // picked up and ready to stamp, as Deluxe Paint leaves it
      draw();
      render();
    }

    // ------------------------------------------------------------ copy buffer and flips (P52-10)

    function makeFloatingCanvas(w, h, px) {
      const c = document.createElement('canvas');
      c.width = w;
      c.height = h;
      c.getContext('2d').putImageData(new ImageData(px, w, h), 0, 0);
      return c;
    }

    function flipPixels(w, h, px, horiz) {
      const out = new Uint8ClampedArray(w * h * 4);
      for (let j = 0; j < h; j++) {
        for (let i = 0; i < w; i++) {
          const si = (j * w + i) * 4;
          const di = ((horiz ? j : h - 1 - j) * w + (horiz ? w - 1 - i : i)) * 4;
          out[di] = px[si]; out[di + 1] = px[si + 1]; out[di + 2] = px[si + 2]; out[di + 3] = px[si + 3];
        }
      }
      return out;
    }

    function normRect(a) {
      return { x: Math.min(a.x0, a.x1), y: Math.min(a.y0, a.y1), w: Math.abs(a.x1 - a.x0) + 1, h: Math.abs(a.y1 - a.y0) + 1 };
    }

    function copyRegion(r) {
      const px = new Uint8ClampedArray(r.w * r.h * 4);
      for (let j = 0; j < r.h; j++) {
        for (let i = 0; i < r.w; i++) {
          const s = ((r.y + j) * W + r.x + i) * 4;
          const d = (j * r.w + i) * 4;
          px[d] = E.pixels[s]; px[d + 1] = E.pixels[s + 1]; px[d + 2] = E.pixels[s + 2]; px[d + 3] = E.pixels[s + 3];
        }
      }
      return { w: r.w, h: r.h, px };
    }

    function doCopy() {
      if (E.floating) copyBuffer = { w: E.floating.w, h: E.floating.h, px: E.floating.px.slice() };
      else if (E.sel && !E.sel.dragging) copyBuffer = copyRegion(E.sel);
      else if (E.custom) copyBuffer = { w: E.custom.w, h: E.custom.h, px: E.custom.px.slice() };
      else return;
      render();
    }

    function doCut() {
      if (E.floating) {
        copyBuffer = { w: E.floating.w, h: E.floating.h, px: E.floating.px.slice() };
        E.floating = null;
        draw();
        render();
        return;
      }
      if (!E.sel || E.sel.dragging) return;
      const r = E.sel;
      copyBuffer = copyRegion(r);
      const before = snapshot();
      let changed = false;
      for (let j = 0; j < r.h; j++) {
        for (let i = 0; i < r.w; i++) {
          if (setPixel(r.x + i, r.y + j, [0, 0, 0, 0])) changed = true;
        }
      }
      E.sel = null;
      if (changed) { pushUndo(before); sync(); commit(); }
      else { draw(); render(); }
    }

    function doPaste() {
      if (!copyBuffer) return;
      const { w, h } = copyBuffer;
      const px = copyBuffer.px.slice();
      const sx = hovered ? hovered[0] - Math.floor((w - 1) / 2) : (E.sel && !E.sel.dragging ? E.sel.x : 0);
      const sy = hovered ? hovered[1] - Math.floor((h - 1) / 2) : (E.sel && !E.sel.dragging ? E.sel.y : 0);
      E.sel = null;
      E.floating = {
        x: sx, y: sy, w, h, px,
        orig: { w, h, px: px.slice() },
        warp: { angle: 0, sx: 1, sy: 1, shx: 0, shy: 0, persp: 0 },
        canvas: makeFloatingCanvas(w, h, px),
      };
      draw();
      render();
    }

    function openTextDialog() {
      if (E.textWin) { E.textWin.close(); E.textWin = null; }
      const a = screen.area.getBoundingClientRect();
      const tw = Math.min(340, a.width - 24);
      const th = Math.min(200, a.height - 24);
      const textInput = document.createElement('input');
      textInput.className = 'strgad';
      textInput.name = 'text';
      textInput.setAttribute('aria-label', 'Text to stamp');
      textInput.autocomplete = 'off';
      textInput.spellcheck = false;
      textInput.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); stampText(); return; }
        if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeText(); return; }
        e.stopPropagation();
      });

      function closeText() {
        if (E.textWin) { E.textWin.close(); E.textWin = null; }
      }

      async function stampText() {
        const txt = textInput.value;
        if (!txt) {
          await desk.requester(E.textWin, { title: 'Text', lines: ['Type the text to stamp first.'] });
          return;
        }
        if (!E.colour[3]) {
          await desk.requester(E.textWin, { title: 'Text', lines: ['Pick a non-transparent Left colour first.'] });
          return;
        }
        const bmp = renderTextBitmap(txt, E.textFont, E.textScale, E.colour);
        if (!bmp) return;
        closeText();
        const fr = frameRect(E.frameIdx);
        const sx = hovered ? hovered[0] - Math.floor((bmp.w - 1) / 2) : fr.x;
        const sy = hovered ? hovered[1] - Math.floor((bmp.h - 1) / 2) : fr.y;
        E.sel = null;
        E.floating = {
          x: sx, y: sy, w: bmp.w, h: bmp.h, px: bmp.px,
          orig: { w: bmp.w, h: bmp.h, px: bmp.px.slice() },
          warp: { angle: 0, sx: 1, sy: 1, shx: 0, shy: 0, persp: 0 },
          canvas: makeFloatingCanvas(bmp.w, bmp.h, bmp.px),
        };
        draw();
        render();
      }

      const w = desk.window(screen, {
        id: `paint-text:${img.name}`,
        title: `Text (${img.name})`,
        x: Math.max(0, Math.min(E.win.rect.x + 24, a.width - tw)),
        y: Math.max(0, Math.min(E.win.rect.y + 32, a.height - th)),
        w: tw,
        h: th,
        minW: 220,
        minH: 140,
        onMessage: async (msg) => {
          if (msg.kind === 'close' || (msg.kind === 'gadget' && msg.id === 'text-cancel')) { closeText(); return; }
          if (msg.kind !== 'gadget') return;
          if (msg.id === 'tfont:5x7' || msg.id === 'tfont:8x8') { E.textFont = msg.id.slice(6); renderTextWin(); return; }
          if (msg.id === 'tscale:1' || msg.id === 'tscale:2') { E.textScale = Number(msg.id.slice(7)); renderTextWin(); return; }
          if (msg.id === 'text-stamp') await stampText();
        },
      });
      E.textWin = w;

      function renderTextWin() {
        const inputWrap = document.createElement('label');
        inputWrap.className = 'line field';
        inputWrap.append(desk.label('Text'), textInput);

        const optRow = document.createElement('div');
        optRow.className = 'row';
        optRow.appendChild(desk.label('Font'));
        for (const f of ['5x7', '8x8']) {
          const b = desk.button(w, `tfont:${f}`, f);
          if (E.textFont === f) b.classList.add('selected');
          b.setAttribute('aria-pressed', String(E.textFont === f));
          optRow.appendChild(b);
        }
        optRow.appendChild(desk.label('Scale'));
        for (const sc of [1, 2]) {
          const b = desk.button(w, `tscale:${sc}`, `${sc}x`);
          if (E.textScale === sc) b.classList.add('selected');
          b.setAttribute('aria-pressed', String(E.textScale === sc));
          optRow.appendChild(b);
        }

        const btnRow = document.createElement('div');
        btnRow.className = 'row';
        btnRow.append(desk.button(w, 'text-stamp', 'Stamp'), desk.button(w, 'text-cancel', 'Cancel'));
        w.body.replaceChildren(inputWrap, optRow, btnRow);
      }

      renderTextWin();
      textInput.focus();
    }

    function openWarpDialog() {
      if (!E.floating && E.sel && !E.sel.dragging) {
        const reg = copyRegion(E.sel);
        const sx = E.sel.x;
        const sy = E.sel.y;
        E.sel = null;
        E.floating = {
          x: sx, y: sy, w: reg.w, h: reg.h, px: reg.px,
          orig: { w: reg.w, h: reg.h, px: reg.px.slice() },
          warp: { angle: 0, sx: 1, sy: 1, shx: 0, shy: 0, persp: 0 },
          canvas: makeFloatingCanvas(reg.w, reg.h, reg.px),
        };
        draw();
        render();
      }
      if (!E.floating) return;
      if (!E.floating.orig) {
        E.floating.orig = { w: E.floating.w, h: E.floating.h, px: E.floating.px.slice() };
      }
      if (!E.floating.warp) {
        E.floating.warp = { angle: 0, sx: 1, sy: 1, shx: 0, shy: 0, persp: 0 };
      }
      if (E.warpWin) { E.warpWin.close(); E.warpWin = null; }
      const a = screen.area.getBoundingClientRect();
      const ww = Math.min(340, a.width - 24);
      const wh = Math.min(260, a.height - 24);
      const fields = {};

      function closeWarp() {
        if (E.warpWin) { E.warpWin.close(); E.warpWin = null; }
      }

      function applyWarp() {
        if (!E.floating || !E.floating.orig) return;
        const f = E.floating;
        const cx = f.x + f.w / 2;
        const cy = f.y + f.h / 2;
        f.warp = {
          angle: Number(fields.angle.value) || 0,
          sx: Number(fields.sx.value) || 1,
          sy: Number(fields.sy.value) || 1,
          shx: Number(fields.shx.value) || 0,
          shy: Number(fields.shy.value) || 0,
          persp: Number(fields.persp.value) || 0,
        };
        const out = warpBitmap(f.orig, f.warp);
        f.w = out.w;
        f.h = out.h;
        f.px = out.px;
        f.x = Math.round(cx - out.w / 2);
        f.y = Math.round(cy - out.h / 2);
        f.canvas = makeFloatingCanvas(out.w, out.h, out.px);
        draw();
        render();
      }

      const field = (id, label, val) => {
        const wrap = document.createElement('label');
        wrap.className = 'line field';
        wrap.append(desk.label(label));
        const el = document.createElement('input');
        el.className = 'strgad';
        el.name = id;
        el.value = String(val);
        el.size = 6;
        el.setAttribute('aria-label', label);
        el.autocomplete = 'off';
        el.spellcheck = false;
        el.addEventListener('input', applyWarp);
        el.addEventListener('keydown', (e) => {
          if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); closeWarp(); commitFloating(); return; }
          if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeWarp(); return; }
          e.stopPropagation();
        });
        wrap.appendChild(el);
        fields[id] = el;
        return wrap;
      };

      const w = desk.window(screen, {
        id: `paint-warp:${img.name}`,
        title: `Warp (${img.name})`,
        x: Math.max(0, Math.min(E.win.rect.x + 24, a.width - ww)),
        y: Math.max(0, Math.min(E.win.rect.y + 32, a.height - wh)),
        w: ww,
        h: wh,
        minW: 220,
        minH: 180,
        onMessage: (msg) => {
          if (msg.kind === 'close' || (msg.kind === 'gadget' && msg.id === 'warp-close')) { closeWarp(); return; }
          if (msg.kind !== 'gadget') return;
          if (msg.id === 'warp-reset') {
            fields.angle.value = '0';
            fields.sx.value = '1';
            fields.sy.value = '1';
            fields.shx.value = '0';
            fields.shy.value = '0';
            fields.persp.value = '0';
            applyWarp();
            return;
          }
          if (msg.id === 'warp-commit') {
            closeWarp();
            commitFloating();
          }
        },
      });
      E.warpWin = w;
      const p = E.floating.warp;
      const r1 = document.createElement('div');
      r1.className = 'row';
      r1.append(field('angle', 'Angle', p.angle), field('persp', 'Persp', p.persp));
      const r2 = document.createElement('div');
      r2.className = 'row';
      r2.append(field('sx', 'Scale X', p.sx), field('sy', 'Scale Y', p.sy));
      const r3 = document.createElement('div');
      r3.className = 'row';
      r3.append(field('shx', 'Shear X', p.shx), field('shy', 'Shear Y', p.shy));
      const btnRow = document.createElement('div');
      btnRow.className = 'row';
      btnRow.append(
        desk.button(w, 'warp-reset', 'Reset'),
        desk.button(w, 'warp-commit', 'Stamp'),
        desk.button(w, 'warp-close', 'Done'),
      );
      w.body.replaceChildren(r1, r2, r3, btnRow);
      fields.angle.focus();
    }

    function openLayersDialog() {
      undockBar('layers');
    }

    function commitFloating() {
      const f = E.floating;
      if (!f) return;
      E.floating = null;
      if (E.warpWin) { E.warpWin.close(); E.warpWin = null; }
      const before = snapshot();
      let changed = false;
      const frame = (E.symX || E.symY) ? frameOrigin(f.x + Math.floor(f.w / 2), f.y + Math.floor(f.h / 2)) : null;
      for (let j = 0; j < f.h; j++) {
        for (let i = 0; i < f.w; i++) {
          const k = (j * f.w + i) * 4;
          if (!f.px[k + 3]) continue;
          const want = [f.px[k], f.px[k + 1], f.px[k + 2], 255];
          if (E.matte && want[0] === E.matte[0] && want[1] === E.matte[1] && want[2] === E.matte[2]) continue;
          const x = f.x + i;
          const y = f.y + j;
          if (frame) {
            withSymmetry(x, y, frame, (px, py) => {
              if (px >= 0 && py >= 0 && px < W && py < H && setPixel(px, py, want)) changed = true;
            });
          } else if (x >= 0 && y >= 0 && x < W && y < H && setPixel(x, y, want)) {
            changed = true;
          }
        }
      }
      if (changed) { pushUndo(before); sync(); commit(); }
      else { draw(); render(); }
    }

    function doFlip(horiz) {
      if (E.floating) {
        const f = E.floating;
        f.px = flipPixels(f.w, f.h, f.px, horiz);
        if (f.orig) f.orig.px = flipPixels(f.orig.w, f.orig.h, f.orig.px, horiz);
        f.canvas = makeFloatingCanvas(f.w, f.h, f.px);
        draw();
        render();
        return;
      }
      if (E.sel && !E.sel.dragging) {
        const r = E.sel;
        const reg = copyRegion(r);
        const flipped = flipPixels(r.w, r.h, reg.px, horiz);
        const before = snapshot();
        let changed = false;
        for (let j = 0; j < r.h; j++) {
          for (let i = 0; i < r.w; i++) {
            const k = (j * r.w + i) * 4;
            const want = flipped[k + 3] ? [flipped[k], flipped[k + 1], flipped[k + 2], 255] : [0, 0, 0, 0];
            if (setPixel(r.x + i, r.y + j, want)) changed = true;
          }
        }
        if (changed) { pushUndo(before); sync(); commit(); }
        return;
      }
      if (E.custom) {
        const cb = E.custom;
        cb.px = flipPixels(cb.w, cb.h, cb.px, horiz);
        cb.url = makeFloatingCanvas(cb.w, cb.h, cb.px).toDataURL();
        draw();
        render();
        return;
      }
      const flipped = flipPixels(W, H, activePx(), horiz);
      const before = snapshot();
      let changed = false;
      for (let j = 0; j < H; j++) {
        for (let i = 0; i < W; i++) {
          const k = (j * W + i) * 4;
          const want = flipped[k + 3] ? [flipped[k], flipped[k + 1], flipped[k + 2], 255] : [0, 0, 0, 0];
          if (setPixel(i, j, want)) changed = true;
        }
      }
      if (changed) { pushUndo(before); sync(); commit(); }
    }

    // ------------------------------------------------------------ stencils and mattes (P52-08)

    // The pixels a stencil leaves out are washed dark, so the confined area reads at a glance. The
    // scrim is rebuilt only when the mask moves, because a freehand stencil would otherwise rebuild
    // a whole image on every pointer move.
    const scrimCanvas = document.createElement('canvas');
    let scrimFor = null;

    function stencilScrim() {
      if (!E.stencil) return null;
      if (scrimFor === E.stencil) return scrimCanvas;
      if (scrimCanvas.width !== W || scrimCanvas.height !== H) { scrimCanvas.width = W; scrimCanvas.height = H; }
      const c2 = scrimCanvas.getContext('2d');
      const img = c2.createImageData(W, H);
      const d = img.data;
      for (let i = 0; i < W * H; i += 1) {
        if (E.stencil[i]) continue;
        d[i * 4] = 22;
        d[i * 4 + 1] = 20;
        d[i * 4 + 2] = 16;
        d[i * 4 + 3] = 120;
      }
      c2.putImageData(img, 0, 0);
      scrimFor = E.stencil;
      return scrimCanvas;
    }

    // Marks the brush's footprint in the mask. The stencil is the brush's shape, so a freehand one
    // is drawn at the current size and a grabbed brush does not change it.
    function stencilMark(cx, cy) {
      const box = footprintBox();
      if (!E.stencil) E.stencil = new Uint8Array(W * H);
      for (let dy = 0; dy < box.h; dy += 1) {
        for (let dx = 0; dx < box.w; dx += 1) {
          const x = cx + box.ox + dx;
          const y = cy + box.oy + dy;
          if (x < 0 || y < 0 || x >= W || y >= H) continue;
          E.stencil[y * W + x] = 1;
        }
      }
    }

    function stencilStamp(cx, cy) {
      stencilMark(cx, cy);
      scrimFor = null;
      draw();
    }

    // Bresenham between stroke samples, so a quick freehand stencil has no gaps.
    function stencilLine(a, b) {
      let [x0, y0] = a;
      const [x1, y1] = b;
      const dx = Math.abs(x1 - x0);
      const dy = -Math.abs(y1 - y0);
      const sx = x0 < x1 ? 1 : -1;
      const sy = y0 < y1 ? 1 : -1;
      let err = dx + dy;
      for (;;) {
        stencilMark(x0, y0);
        if (x0 === x1 && y0 === y1) break;
        const e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
      }
      scrimFor = null;
      draw();
    }

    // A stencil drag edits the mask, not the sheet (P52-08): no pixel changes, no undo step is
    // taken, and the file is not marked. A box drag replaces the stencil; freehand adds to it.
    function endStencil() {
      const s = E.stroke;
      E.stroke = null;
      if (!s) return;
      if (s.shape) {
        const sh = s.shape;
        const mask = new Uint8Array(W * H);
        shapePixels(sh.kind, [sh.x0, sh.y0], [sh.x1, sh.y1], sh.shift, (x, y) => {
          if (x >= 0 && y >= 0 && x < W && y < H) mask[y * W + x] = 1;
        });
        E.stencil = mask;
        scrimFor = null;
      }
      draw();
      render();
    }

    // Same-colour 4-connected fill; transparent pixels match each other whatever their bytes.
    function fill(x0, y0, c) {
      const d = activePx();
      const i0 = (y0 * W + x0) * 4;
      const same = d[i0 + 3] === 0
        ? (i) => d[i + 3] === 0
        : ((r, g, b) => (i) => d[i + 3] === 255 && d[i] === r && d[i + 1] === g && d[i + 2] === b)(d[i0], d[i0 + 1], d[i0 + 2]);
      if (c[3] === 0 ? d[i0 + 3] === 0 : (d[i0 + 3] === 255 && d[i0] === c[0] && d[i0 + 1] === c[1] && d[i0 + 2] === c[2])) return false;
      const seen = new Uint8Array(W * H);
      const stack = [y0 * W + x0];
      seen[stack[0]] = 1;
      while (stack.length) {
        const p = stack.pop();
        const x = p % W;
        const y = (p - x) / W;
        setPixel(x, y, c);
        for (const q of [x > 0 ? p - 1 : -1, x < W - 1 ? p + 1 : -1, y > 0 ? p - W : -1, y < H - 1 ? p + W : -1]) {
          if (q >= 0 && !seen[q] && same(q * 4)) { seen[q] = 1; stack.push(q); }
        }
      }
      return true;
    }

    function line2(a, b, c) {
      // Bresenham between stroke samples, so a fast drag leaves no gaps; every step stamps the
      // brush, so a stroke at any size paints its footprint the whole way. The sample the stroke
      // already stamped is not stamped again: Shade is not idempotent, so repeating it would step
      // the first pixel twice.
      let [x0, y0] = a;
      const [x1, y1] = b;
      const dx = Math.abs(x1 - x0);
      const dy = -Math.abs(y1 - y0);
      const sx = x0 < x1 ? 1 : -1;
      const sy = y0 < y1 ? 1 : -1;
      let err = dx + dy;
      let px = x0;
      let py = y0;
      let changed = false;
      for (;;) {
        if (x0 === x1 && y0 === y1) break;
        const e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
        changed = stamp(x0, y0, c, [px, py]) || changed;
        px = x0;
        py = y0;
      }
      return changed;
    }

    // ------------------------------------------------------------ shapes (P52-04)

    // Where a drag ends once Shift has had its say: a line locks to the nearest 45-degree step, and
    // a box or ellipse takes the drag's longer side on both axes, so a square and a circle. The
    // curve keeps its control corner, because its bend is the point of the drag.
    function shapeEnd(kind, a, b, shift) {
      if (!shift || kind === 'curve') return b;
      const dx = b[0] - a[0];
      const dy = b[1] - a[1];
      const ax = Math.abs(dx);
      const ay = Math.abs(dy);
      const sx = dx < 0 ? -1 : 1;
      const sy = dy < 0 ? -1 : 1;
      if (kind === 'line') {
        if (ax > ay * 2) return [b[0], a[1]];
        if (ay > ax * 2) return [a[0], b[1]];
        const m = Math.max(ax, ay);
        return [a[0] + sx * m, a[1] + sy * m];
      }
      const m = Math.max(ax, ay);
      return [a[0] + sx * m, a[1] + sy * m];
    }

    // Bresenham over a reported pixel, the walk the strokes use, for a line and for the segments
    // that join a curve's and an ellipse's samples.
    function lineWalk(a, b, visit) {
      let [x0, y0] = a;
      const [x1, y1] = b;
      const dx = Math.abs(x1 - x0);
      const dy = -Math.abs(y1 - y0);
      const sx = x0 < x1 ? 1 : -1;
      const sy = y0 < y1 ? 1 : -1;
      let err = dx + dy;
      for (;;) {
        visit(x0, y0);
        if (x0 === x1 && y0 === y1) break;
        const e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
      }
    }

    // A quadratic curve from the drag's start to its end, bending through the box's opposite
    // corner, so one drag aims the bulge the way a two-click curve would.
    function curveWalk(a, b, visit) {
      const c = [b[0], a[1]];
      const n = Math.max(8, 2 * (Math.abs(b[0] - a[0]) + Math.abs(b[1] - a[1])));
      let prev = null;
      for (let i = 0; i <= n; i++) {
        const t = i / n;
        const u = 1 - t;
        const p = [
          Math.round(u * u * a[0] + 2 * u * t * c[0] + t * t * b[0]),
          Math.round(u * u * a[1] + 2 * u * t * c[1] + t * t * b[1]),
        ];
        if (prev) lineWalk(prev, p, visit);
        prev = p;
      }
    }

    function boxWalk(x0, y0, x1, y1, filled, visit) {
      if (filled) {
        for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) visit(x, y);
        return;
      }
      for (let x = x0; x <= x1; x++) { visit(x, y0); visit(x, y1); }
      for (let y = y0; y <= y1; y++) { visit(x0, y); visit(x1, y); }
    }

    // An ellipse in the drag's box, sampled round the rim and joined with the Line tool's walk, so
    // the outline closes at any size; a filled one runs each row between the rim's leftmost and
    // rightmost pixel. Sampling beats a midpoint loop here because the box is inclusive and small
    // ellipses have to come out whole.
    function ellipseWalk(a, b, filled, visit) {
      const x0 = Math.min(a[0], b[0]);
      const x1 = Math.max(a[0], b[0]);
      const y0 = Math.min(a[1], b[1]);
      const y1 = Math.max(a[1], b[1]);
      if (x0 === x1 || y0 === y1) { lineWalk([x0, y0], [x1, y1], visit); return; }
      const cx = (x0 + x1) / 2;
      const cy = (y0 + y1) / 2;
      const rx = (x1 - x0) / 2;
      const ry = (y1 - y0) / 2;
      const steps = Math.max(24, Math.ceil(8 * Math.max(rx, ry)));
      const rim = [];
      const put = (x, y) => rim.push([x, y]);
      let prev = null;
      for (let i = 0; i <= steps; i++) {
        const t = (i / steps) * Math.PI * 2;
        const p = [Math.round(cx + rx * Math.cos(t)), Math.round(cy + ry * Math.sin(t))];
        if (prev) lineWalk(prev, p, put);
        prev = p;
      }
      if (!filled) {
        for (const [x, y] of rim) visit(x, y);
        return;
      }
      const spans = new Map();
      for (const [x, y] of rim) {
        const span = spans.get(y);
        if (!span) spans.set(y, [x, x]);
        else if (x < span[0]) span[0] = x;
        else if (x > span[1]) span[1] = x;
      }
      for (const [y, [lo, hi]] of spans) for (let x = lo; x <= hi; x++) visit(x, y);
    }

    // Every pixel a shape writes, and the one walk that draws its drag's preview, so the outline
    // shown and the pixels written cannot disagree.
    function shapePixels(kind, a, b, shift, visit) {
      const e = shapeEnd(kind, a, b, shift);
      const x0 = Math.min(a[0], e[0]);
      const x1 = Math.max(a[0], e[0]);
      const y0 = Math.min(a[1], e[1]);
      const y1 = Math.max(a[1], e[1]);
      switch (kind) {
        case 'line': lineWalk(a, e, visit); return;
        case 'curve': curveWalk(a, e, visit); return;
        case 'box': boxWalk(x0, y0, x1, y1, false, visit); return;
        case 'fbox': boxWalk(x0, y0, x1, y1, true, visit); return;
        case 'ellipse': ellipseWalk(a, e, false, visit); return;
        case 'fellipse': ellipseWalk(a, e, true, visit); return;
        default:
      }
    }

    function beginStroke() {
      E.stroke = { before: snapshot(), changed: false, last: null, colours: colours(), visited: new Set() };
    }

    function endStroke() {
      const s = E.stroke;
      E.stroke = null;
      if (!s || !s.changed) return;
      pushUndo(s.before);
      commit();
    }

    // An undo step is the pixels and, without a declared palette, the panel's colour list, because
    // Spread and Mix rewrite both (P52-06): an undo has to put the strip back with the sheet.
    function snapshot() {
      return {
        layers: E.layers.map((l) => ({ id: l.id, name: l.name, visible: l.visible, px: l.px.slice() })),
        activeLayer: E.activeLayer,
        own: E.own ? E.own.map((c) => c.slice()) : null,
        fw: img.frame_width,
        fh: img.frame_height,
        frameIdx: E.frameIdx,
      };
    }

    function restore(entry) {
      E.layers = entry.layers.map((l) => ({ id: l.id, name: l.name, visible: l.visible, px: l.px.slice() }));
      E.activeLayer = Math.max(0, Math.min(entry.activeLayer, E.layers.length - 1));
      compositeLayers();
      if (entry.own) E.own = entry.own;
      if (E.barWins.size) renderBars();
    }

    function pushUndo(before) {
      E.undo.push(before);
      if (E.undo.length > UNDO_DEPTH) E.undo.shift();
      E.redo = [];
    }

    // Hands the sheet to the project as PNG bytes. A refusal (which the checked encoder makes
    // only if the engine's reader would not give these pixels back) restores the last good
    // pixels and says so; nothing reaches the project or the disk.
    function commit() {
      // Undone back to the pixels as opened: the file is its own bytes again, not a re-encoding
      // of them, so Save has nothing to write.
      if (samePixels(E.pixels, E.opened) && img.frame_width === E.openedFrames[0] && img.frame_height === E.openedFrames[1]) {
        E.error = '';
        hooks.fileReverted(img.file);
        render();
        return;
      }
      const out = hooks.encode(W, H, E.pixels);
      if (!out.ok) {
        E.error = out.error;
        if (E.undo.length) restore(E.undo.pop());
        sync();
        render();
        desk.requester(E.win, { title: 'Paint', tone: 'fault', lines: ['The Studio could not write this sheet as a PNG:', out.error, 'The last stroke was undone.'] });
        return;
      }
      E.error = '';
      hooks.fileChanged(img.file, out.bytes);
      render();
    }

    function samePixels(a, b) {
      for (let i = 0; i < a.length; i += 4) {
        if (a[i + 3] !== b[i + 3]) return false;
        if (a[i + 3] && (a[i] !== b[i] || a[i + 1] !== b[i + 1] || a[i + 2] !== b[i + 2])) return false;
      }
      return true;
    }

    function stepUndo(from, to) {
      if (!from.length) return;
      const prevFw = img.frame_width;
      const prevFh = img.frame_height;
      const entry = from.pop();
      to.push(snapshot());
      restore(entry);
      if (entry.fw && entry.fh && (entry.fw !== prevFw || entry.fh !== prevFh)) {
        const out = hooks.encode(W, H, E.pixels);
        if (!out.ok) {
          restore(to.pop());
          desk.requester(E.win, { title: 'Undo', tone: 'fault', lines: ['The Studio could not restore this sheet as a PNG:', out.error] });
          return;
        }
        const res = hooks.setImageFrames({ name: img.name, fw: entry.fw, fh: entry.fh, png: out.bytes });
        if (!res || !res.written) {
          restore(to.pop());
          if (res && res.refused) desk.requester(E.win, { title: 'Undo', tone: 'fault', lines: [res.refused] });
          else if (res && res.result) hooks.showResult(res.result);
          return;
        }
        img.frame_width = entry.fw;
        img.frame_height = entry.fh;
        E.frameIdx = Math.max(0, Math.min(entry.frameIdx || 0, frameCount() - 1));
        E.grid = img.frame_width < W || img.frame_height < H;
        prevCanvas.width = img.frame_width;
        prevCanvas.height = img.frame_height;
        E.error = '';
        if (samePixels(E.pixels, E.opened) && img.frame_width === E.openedFrames[0] && img.frame_height === E.openedFrames[1]) {
          hooks.fileReverted(img.file);
        }
        sync();
        render();
        return;
      }
      if (typeof entry.frameIdx === 'number') E.frameIdx = Math.max(0, Math.min(entry.frameIdx, frameCount() - 1));
      sync();
      commit();
    }

    // Deluxe Paint's two buttons (P52-01): the left paints the primary colour and the right
    // the secondary, which starts transparent so a right drag erases. The Eraser erases under
    // either button, and Pick takes the pixel's colour for the button that pressed it.
    const colourFor = (button) => (E.tool === 'eraser' ? [0, 0, 0, 0] : button === 2 ? E.colour2 : E.colour);

    canvas.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 && e.button !== 2) return;
      const p = at(e);
      if (!p) return;
      e.preventDefault();
      placeCursor(p[0], p[1]);
      if (E.floating) {
        if (e.button === 0) {
          E.floating.x = p[0] - Math.floor((E.floating.w - 1) / 2);
          E.floating.y = p[1] - Math.floor((E.floating.h - 1) / 2);
          commitFloating();
        }
        return;
      }
      if (E.tool === 'select') {
        E.sel = { x0: p[0], y0: p[1], x1: p[0], y1: p[1], dragging: true };
        try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
        draw();
        return;
      }
      if (E.tool === 'stencil-box') {
        // A rectangular stencil drags its box like a shape and fills the mask on release (P52-08).
        E.stroke = { stencil: true, shape: { kind: 'fbox', x0: p[0], y0: p[1], x1: p[0], y1: p[1], shift: Boolean(e.shiftKey), button: e.button } };
        try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
        draw();
        return;
      }
      if (E.tool === 'stencil-free') {
        // Freehand, at the brush's footprint, added to whatever the stencil already covers.
        E.stroke = { stencil: true, last: p };
        stencilStamp(p[0], p[1]);
        try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
        return;
      }
      if (E.tool === 'grab') {
        // Deluxe Paint's Pick up: the box dragged from here becomes the brush (P52-03).
        E.grab = { x0: p[0], y0: p[1], x1: p[0], y1: p[1] };
        try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
        draw();
        return;
      }
      if (SHAPES.has(E.tool)) {
        // A shape is dragged from this corner; nothing is written until the button comes up.
        beginStroke();
        E.stroke.shape = { kind: E.tool, x0: p[0], y0: p[1], x1: p[0], y1: p[1], shift: Boolean(e.shiftKey), button: e.button };
        try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
        draw();
        return;
      }
      if (E.tool === 'pick') {
        const i = (p[1] * W + p[0]) * 4;
        const picked = E.pixels[i + 3] ? [E.pixels[i], E.pixels[i + 1], E.pixels[i + 2], 255] : [0, 0, 0, 0];
        if (e.button === 2) E.colour2 = picked; else E.colour = picked;
        E.tool = 'pencil';
        render();
        return;
      }
      beginStroke();
      E.stroke.button = e.button;
      if (E.tool === 'fill') {
        E.stroke.changed = fill(p[0], p[1], colourFor(e.button));
        sync();
        endStroke();
        return;
      }
      // A synthetic event (a test's) has no pointer to capture; strokes still work without it.
      try { canvas.setPointerCapture(e.pointerId); } catch { /* no capture */ }
      E.stroke.changed = stamp(p[0], p[1], colourFor(e.button));
      E.stroke.last = p;
      sync();
    });
    canvas.addEventListener('pointermove', (e) => {
      const p = at(e);
      if (p) placeCursor(p[0], p[1]);
      else hideCursor();
      if (E.floating) {
        if (p) {
          const nx = p[0] - Math.floor((E.floating.w - 1) / 2);
          const ny = p[1] - Math.floor((E.floating.h - 1) / 2);
          if (nx !== E.floating.x || ny !== E.floating.y) { E.floating.x = nx; E.floating.y = ny; draw(); }
        }
        return;
      }
      if (E.sel && E.sel.dragging) {
        if (p && (p[0] !== E.sel.x1 || p[1] !== E.sel.y1)) { E.sel.x1 = p[0]; E.sel.y1 = p[1]; draw(); }
        return;
      }
      if (E.grab) {
        // The marquee follows the pointer; the grab itself lands on release.
        if (p && (p[0] !== E.grab.x1 || p[1] !== E.grab.y1)) { E.grab.x1 = p[0]; E.grab.y1 = p[1]; draw(); }
        return;
      }
      if (E.stroke && E.stroke.shape) {
        // The shape grows to the pointer, and Shift can be pressed mid-drag to lock it.
        const sh = E.stroke.shape;
        if (p && (p[0] !== sh.x1 || p[1] !== sh.y1 || Boolean(e.shiftKey) !== sh.shift)) {
          sh.x1 = p[0];
          sh.y1 = p[1];
          sh.shift = Boolean(e.shiftKey);
          draw();
        }
        return;
      }
      if (E.stroke && E.stroke.stencil && E.stroke.last) {
        if (p && (p[0] !== E.stroke.last[0] || p[1] !== E.stroke.last[1])) {
          stencilLine(E.stroke.last, p);
          E.stroke.last = p;
        }
        return;
      }
      if (!E.stroke || !E.stroke.last || !p) return;
      if (line2(E.stroke.last, p, colourFor(E.stroke.button))) { E.stroke.changed = true; sync(); }
      E.stroke.last = p;
    });
    canvas.addEventListener('pointerleave', hideCursor);
    const finish = () => {
      if (E.sel && E.sel.dragging) { E.sel = normRect(E.sel); draw(); render(); }
      else if (E.grab) endGrab();
      else if (E.stroke && E.stroke.stencil) endStencil();
      else if (E.stroke && E.stroke.shape) endShape();
      else if (E.stroke) endStroke();
    };
    canvas.addEventListener('pointerup', finish);
    canvas.addEventListener('pointercancel', finish);
    canvas.addEventListener('lostpointercapture', finish);

    // Writes the dragged shape in one go, in the colour of the button that pressed it, then hands
    // the stroke its undo step: the snapshot was taken on the press, so the whole shape is one
    // step, and a shape that changes no pixel (the colour already there) takes none.
    function endShape() {
      const s = E.stroke;
      const sh = s && s.shape;
      if (!sh) return;
      const c = colourFor(sh.button);
      // The drag's preview was painted on the canvas, not in the sheet, so it is dropped before the
      // sheet is drawn again; otherwise the next redraw paints over the shape from a stale sheet
      // and only a preview would be left (a filled shape showed nothing but its outline).
      s.shape = null;
      const frame = (E.symX || E.symY) ? frameOrigin(sh.x0, sh.y0) : null;
      shapePixels(sh.kind, [sh.x0, sh.y0], [sh.x1, sh.y1], sh.shift, (x, y) => {
        if (frame) {
          withSymmetry(x, y, frame, (px, py) => {
            if (px >= 0 && py >= 0 && px < W && py < H && setPixel(px, py, c)) s.changed = true;
          });
          return;
        }
        if (x < 0 || y < 0 || x >= W || y >= H) return;
        if (setPixel(x, y, c)) s.changed = true;
      });
      sync();
      endStroke();
    }

    // Escape abandons a shape before it lands. The pixels were never touched, so nothing is
    // written, no undo step is taken, and the file's bytes stay where they were.
    function onKey(e) {
      if (e.key === 'Escape') {
        if (E.floating) { E.floating = null; if (E.warpWin) { E.warpWin.close(); E.warpWin = null; } draw(); render(); return; }
        if (E.sel) { E.sel = null; draw(); render(); return; }
        if (E.stroke && E.stroke.shape) { E.stroke = null; draw(); }
        return;
      }
      if (e.key === 'Enter' && E.floating) { commitFloating(); return; }
      if ((e.ctrlKey || e.metaKey) && E.win && E.win.el.classList.contains('active')
          && !/^(INPUT|TEXTAREA|SELECT)$/.test((document.activeElement && document.activeElement.tagName) || '')) {
        const k = e.key.toLowerCase();
        if (k === 'z' && e.shiftKey) { e.preventDefault(); stepUndo(E.redo, E.undo); return; }
        if (k === 'z') { e.preventDefault(); stepUndo(E.undo, E.redo); return; }
        if (k === 'y') { e.preventDefault(); stepUndo(E.redo, E.undo); return; }
        if (k === 'c') { e.preventDefault(); doCopy(); return; }
        if (k === 'x') { e.preventDefault(); doCut(); return; }
        if (k === 'v') { e.preventDefault(); doPaste(); }
      }
    }
    document.addEventListener('keydown', onKey);

    // ---------------------------------------------- animation preview

    const anims = () => art.animations.filter((a) => art.images[a.image] && art.images[a.image].name === img.name);
    let raf = 0;
    let started = 0;
    function animate(now) {
      raf = 0;
      const a = anims()[E.preview];
      if (!a || !E.win) return;
      if (!started) started = now;
      // Display frames at 60 Hz, as the engine counts them (D-152).
      const clock = Math.floor((now - started) * 60 / 1000);
      const total = a.steps.reduce((t, s) => t + Math.max(1, s[1]), 0);
      let t = total ? clock % total : 0;
      let frame = a.steps.length ? a.steps[0][0] : 0;
      for (const [f, d] of a.steps) { if (t < Math.max(1, d)) { frame = f; break; } t -= Math.max(1, d); }
      const colsN = Math.max(1, Math.floor(W / img.frame_width));
      const fx = (frame % colsN) * img.frame_width;
      const fy = Math.floor(frame / colsN) * img.frame_height;
      pctx.clearRect(0, 0, prevCanvas.width, prevCanvas.height);
      // A mirror loop plays its frames flipped left to right, as the engine draws it (D-281).
      pctx.save();
      if (a.mirror) { pctx.translate(img.frame_width, 0); pctx.scale(-1, 1); }
      pctx.drawImage(sheet, fx, fy, img.frame_width, img.frame_height, 0, 0, img.frame_width, img.frame_height);
      pctx.restore();
      prevCanvas.dataset.frame = String(frame);
      raf = requestAnimationFrame(animate);
    }

    // ---------------------------------------------- the window

    function swatch(c, i) {
      const b = desk.button(E.win, `colour:${i}`, ' ', { cls: 'swatch' });
      b.style.setProperty('--swatch', `rgb(${c[0]}, ${c[1]}, ${c[2]})`);
      b.setAttribute('aria-label', `Colour ${c[0]} ${c[1]} ${c[2]}`);
      const same = (a) => a[3] && a[0] === c[0] && a[1] === c[1] && a[2] === c[2];
      if (same(E.colour) && E.tool !== 'eraser') b.classList.add('selected');
      if (same(E.colour2)) b.classList.add('secondary');
      // The secondary button sets the second colour instead of opening the screen's held menu.
      b.addEventListener('pointerdown', (e) => {
        if (e.button !== 2) return;
        e.preventDefault();
        e.stopPropagation();
        E.colour2 = [...c, 255];
        render();
      }, true);
      return b;
    }

    // The panel's colour list (P52-06): the declared palette in the author's own order, else the
    // sheet's own colours in first-appearance order, kept while the editor is open because a range
    // is an index into it. A `colour:` gadget picks one of these, the picker adds one (D-166, D-196
    // item 3), and Spread and Mix rewrite entries in place, so the strip and the indices agree after
    // an edit. The cap only matters for a sheet painted in many colours.
    function colours() {
      if (art.palette.length) return art.palette;
      if (!E.own) {
        E.own = [];
        const seen = new Set();
        for (let i = 0; i < E.pixels.length && E.own.length < COLOURS_MAX; i += 4) {
          if (!E.pixels[i + 3]) continue;
          const k = `${E.pixels[i]},${E.pixels[i + 1]},${E.pixels[i + 2]}`;
          if (seen.has(k)) continue;
          seen.add(k);
          E.own.push([E.pixels[i], E.pixels[i + 1], E.pixels[i + 2]]);
        }
        addOwn(E.colour);
        addOwn(E.colour2);
      }
      return E.own;
    }

    // A colour the picker hands over joins the panel's list, which only exists where the script
    // declares no palette: where it does, `colours()` returns the declaration and there is nothing
    // to add, so this returns rather than throwing on a list that was never built (D-244).
    function addOwn(c) {
      if (!c[3] || art.palette.length) return;
      if (!E.own) colours(); // a pick before the first draw still finds the list built (D-244)
      if (E.own.some((p) => p[0] === c[0] && p[1] === c[1] && p[2] === c[2])) return;
      E.own.push([c[0], c[1], c[2]]);
    }

    // The range the panel works in: a start and a length over the colour list, clamped whenever the
    // list changes under an edit (P52-06).
    function rangeNow() {
      const n = colours().length;
      if (!E.range) E.range = { start: 0, len: n };
      if (E.range.start >= n) E.range.start = 0;
      E.range.len = Math.max(1, Math.min(E.range.len, n - E.range.start));
      return E.range;
    }

    // Shift-clicking a swatch picks the range: the first click anchors it, the second sets its end,
    // so the numbered strip is the index ruler and the range selector at once (P52-06).
    function pickRange(i) {
      if (E.rangeAnchor === null) {
        E.rangeAnchor = i;
        E.range = { start: i, len: 1 };
      } else {
        E.range = { start: Math.min(E.rangeAnchor, i), len: Math.abs(E.rangeAnchor - i) + 1 };
        E.rangeAnchor = null;
      }
      render();
    }

    // Colour cycling (P52-07, D-245) is a display rotation of the range: the canvas draws the sheet
    // as if the range's entries moved on one place per step, while E.pixels keeps the author's
    // colour for every pixel. Nothing reaches the undo stack or the file, so what is saved is always
    // the authored frame, which is why D-241 keeps cycling a preview.
    let cycleTimer = 0;
    const cycSheet = document.createElement('canvas');
    // One pixel buffer and one ImageData for every step: a cycle at eight a second would otherwise
    // make a new image each tick (P52-08).
    let cycOut = null;
    let cycImage = null;

    function cycledSheet() {
      const list = colours();
      const r = rangeNow();
      const shift = E.cycleShift % r.len;
      const map = new Map();
      for (let k = 0; k < r.len; k += 1) map.set(list[r.start + k].join(','), list[r.start + ((k + shift) % r.len)]);
      if (!cycOut || cycOut.length !== E.pixels.length) {
        cycOut = new Uint8ClampedArray(E.pixels.length);
        cycImage = null;
      }
      const out = cycOut;
      out.fill(0);
      for (let i = 0; i < E.pixels.length; i += 4) {
        const a = E.pixels[i + 3];
        if (!a) continue; // a transparent pixel stays transparent: cycling moves colour, not shape
        const to = map.get(`${E.pixels[i]},${E.pixels[i + 1]},${E.pixels[i + 2]}`) || [E.pixels[i], E.pixels[i + 1], E.pixels[i + 2]];
        out[i] = to[0];
        out[i + 1] = to[1];
        out[i + 2] = to[2];
        out[i + 3] = a;
      }
      if (cycSheet.width !== W || cycSheet.height !== H) { cycSheet.width = W; cycSheet.height = H; }
      if (!cycImage) cycImage = new ImageData(out, W, H);
      cycSheet.getContext('2d').putImageData(cycImage, 0, 0);
      return cycSheet;
    }

    function cycleStart() {
      cycleStop();
      E.cycling = true;
      E.cycleShift = 0;
      cycleTimer = setInterval(() => { E.cycleShift += 1; draw(); }, 1000 / E.cycleRate);
      draw();
    }

    // Stopping returns the canvas to the authored frame, because a zero offset is the sheet itself.
    function cycleStop() {
      if (cycleTimer) clearInterval(cycleTimer);
      cycleTimer = 0;
      E.cycling = false;
      E.cycleShift = 0;
    }

    // Remap recolours the image through a one-to-one map of the range: each entry takes the next
    // entry's colour, or the one before, so every pixel moves between declared entries and the
    // palette itself is unchanged (D-241).
    function remap(dir) {
      const list = colours();
      const r = rangeNow();
      if (r.len < 2) return;
      const map = new Map();
      for (let k = 0; k < r.len; k += 1) {
        map.set(list[r.start + k].join(','), list[r.start + ((k + dir + r.len) % r.len)]);
      }
      const before = snapshot();
      let moved = 0;
      for (const layer of E.layers) {
        const px = layer.px;
        for (let i = 0; i < px.length; i += 4) {
          if (!px[i + 3]) continue;
          if (!stencilAllows((i >> 2) % W, Math.floor(i / 4 / W))) continue;
          const want = map.get(`${px[i]},${px[i + 1]},${px[i + 2]}`);
          if (!want || (px[i] === want[0] && px[i + 1] === want[1] && px[i + 2] === want[2])) continue;
          px[i] = want[0];
          px[i + 1] = want[1];
          px[i + 2] = want[2];
          moved += 1;
        }
      }
      if (!moved) { render(); return; }
      pushUndo(before);
      sync();
      commit();
    }

    // Spread and Mix write new colours, which only the author's palette may hold (D-241), so a
    // declared palette refuses them and names the declaration. Without one the panel's list is the
    // palette: the range's entries are replaced in place and the pixels follow, as one undo step.
    function spreadOrMix(kind) {
      const named = kind === 'spread' ? 'Spread' : 'Mix';
      if (art.palette.length) {
        desk.requester(E.win, {
          title: 'Palette',
          lines: [
            `${named} writes new colours, and this script declares palette:.`,
            'The declaration belongs to the author: change it in the script.',
            'Remap moves pixels between the declared colours and always works.',
          ],
        });
        return;
      }
      const list = colours();
      const r = rangeNow();
      if (r.len < 2) return;
      // Spread walks the range's first colour to its last by index; Mix steps each entry halfway
      // to the one after it, wrapping at the end. Both key the change on the entry's old colour.
      const map = new Map();
      for (let k = 0; k < r.len; k += 1) {
        const from = list[r.start + k];
        const to = kind === 'mix' ? list[r.start + ((k + 1) % r.len)] : list[r.start + r.len - 1];
        const base = kind === 'mix' ? from : list[r.start];
        const t = kind === 'mix' ? 0.5 : k / (r.len - 1);
        const want = [0, 1, 2].map((n) => Math.round(base[n] + (to[n] - base[n]) * t));
        if (want[0] === from[0] && want[1] === from[1] && want[2] === from[2]) continue;
        map.set(from.join(','), want);
      }
      if (!map.size) { render(); return; }
      const before = snapshot();
      for (let i = 0; i < list.length; i += 1) {
        const want = map.get(list[i].join(','));
        if (want) list[i] = want;
      }
      for (const layer of E.layers) {
        const px = layer.px;
        for (let i = 0; i < px.length; i += 4) {
          if (!px[i + 3]) continue;
          if (!stencilAllows((i >> 2) % W, Math.floor(i / 4 / W))) continue;
          const want = map.get(`${px[i]},${px[i + 1]},${px[i + 2]}`);
          if (!want) continue;
          px[i] = want[0];
          px[i + 1] = want[1];
          px[i + 2] = want[2];
        }
      }
      pushUndo(before);
      sync();
      commit();
    }

      const BAR_META = {
        tools: { title: 'Tools', w: 120, h: 430 },
        modes: { title: 'Modes', w: 540, h: 90 },
        stencils: { title: 'Stencils', w: 320, h: 90 },
        animation: { title: 'Animation', w: 420, h: 110 },
        cycling: { title: 'Cycling', w: 460, h: 90 },
        layers: { title: 'Layers', w: 340, h: 320 },
      };

      function barFloatBtn(targetWin, key, label, floating) {
        const b = iconBtn(
          targetWin,
          floating ? `dock:${key}` : `undock:${key}`,
          floating ? 'dock' : 'undock',
          floating ? `Dock ${label} toolbar` : `Float ${label} toolbar`,
        );
        b.classList.add('paint-tb-float');
        return b;
      }

      function buildBar(key, targetWin, floating) {
        if (key === 'tools') {
          const brushes = document.createElement('div');
          brushes.className = 'paint-brushes';
          for (const n of BRUSHES) {
            const on = !E.custom && E.brush === n;
            brushes.appendChild(iconBtn(targetWin, `brush:${n}`, `brush:${n}`, `Brush ${n} by ${n}`, { selected: on, pressed: on }));
          }
          brushes.appendChild(iconBtn(targetWin, 'brush-dotted', 'brush-dotted', 'Dotted brush', { selected: E.dotted, pressed: E.dotted, disabled: Boolean(E.custom) }));

          const toolGrid = document.createElement('div');
          toolGrid.className = 'paint-grid';
          for (const [id, label] of [
            ['pencil', 'Pencil'], ['eraser', 'Eraser'],
            ['line', 'Line'], ['curve', 'Curve'],
            ['fill', 'Fill'], ['pick', 'Pick'],
            ['box', 'Box'], ['fbox', 'Box fill'],
            ['ellipse', 'Ellipse'], ['fellipse', 'Ellipse fill'],
            ['grab', 'Grab'], ['select', 'Select'],
            ['text', 'Text'],
          ]) {
            const on = E.tool === id;
            toolGrid.appendChild(iconBtn(targetWin, `tool:${id}`, id, label, { selected: on, pressed: on }));
          }
          toolGrid.appendChild(iconBtn(targetWin, 'flip-h', 'flip-h', 'Flip horizontal'));
          toolGrid.appendChild(iconBtn(targetWin, 'flip-v', 'flip-v', 'Flip vertical'));
          toolGrid.appendChild(iconBtn(targetWin, 'grid', 'grid', E.grid ? 'Grid off' : 'Grid on', { selected: E.grid, pressed: E.grid }));
          toolGrid.appendChild(iconBtn(targetWin, 'sym-x', 'sym-x', 'Mirror horizontally about the frame centre', { selected: E.symX, pressed: E.symX }));
          toolGrid.appendChild(iconBtn(targetWin, 'sym-y', 'sym-y', 'Mirror vertically about the frame centre', { selected: E.symY, pressed: E.symY }));
          toolGrid.appendChild(iconBtn(targetWin, 'zoom-out', 'zoom-out', 'Zoom out', { disabled: E.zoom <= ZOOMS[0] }));
          toolGrid.appendChild(iconBtn(targetWin, 'zoom-in', 'zoom-in', 'Zoom in', { disabled: E.zoom >= ZOOMS[ZOOMS.length - 1] }));
          toolGrid.appendChild(iconBtn(targetWin, 'undo', 'undo', 'Undo', { disabled: E.undo.length === 0 }));
          toolGrid.appendChild(iconBtn(targetWin, 'redo', 'redo', 'Redo', { disabled: E.redo.length === 0 }));
          toolGrid.appendChild(iconBtn(targetWin, 'export-png', 'export-png', 'Export PNG', { wide: true, text: 'PNG' }));

          const dockHead = document.createElement('div');
          dockHead.className = 'paint-dock-head';
          dockHead.appendChild(barFloatBtn(targetWin, 'tools', 'Tools', floating));

          const dock = document.createElement('div');
          dock.className = 'paint-tb paint-dock';
          dock.dataset.toolbar = 'tools';
          dock.append(dockHead, brushes, toolGrid);
          return dock;
        }
        if (key === 'modes') {
          const modes = document.createElement('div');
          modes.className = 'paint-tb';
          modes.dataset.toolbar = 'modes';
          for (const [id, text, tip] of [
            ['color', 'Colour', 'Paint with the active colour'],
            ['dither', 'Dither', 'Alternate the active colour with the next palette entry'],
            ['shade', 'Shade', 'Darken pixels on left-drag, lighten on right-drag (or step along a Shift-clicked range)'],
            ['smear', 'Smear', 'Drag existing paint along the stroke'],
            ['tint', 'Tint', 'Blend opaque pixels toward the active colour'],
            ['replace', 'Replace', 'Replace Right colour with Left colour (right button swaps back)'],
          ]) {
            const b = desk.button(targetWin, `mode:${id}`, text);
            b.title = tip;
            if (E.mode === id) b.classList.add('selected');
            b.setAttribute('aria-pressed', String(E.mode === id));
            modes.appendChild(b);
          }
          const cutBtn = desk.button(targetWin, 'cut', 'Cut');
          cutBtn.disabled = !((E.sel && !E.sel.dragging) || E.floating);
          const copyBtn = desk.button(targetWin, 'copy', 'Copy');
          copyBtn.disabled = !((E.sel && !E.sel.dragging) || E.floating || E.custom);
          const pasteBtn = desk.button(targetWin, 'paste', 'Paste');
          pasteBtn.disabled = !copyBuffer;
          const warpBtn = desk.button(targetWin, 'warp', 'Warp');
          warpBtn.disabled = !((E.sel && !E.sel.dragging) || E.floating);
          modes.append(cutBtn, copyBtn, pasteBtn, warpBtn, barFloatBtn(targetWin, 'modes', 'Modes', floating));
          return modes;
        }
        if (key === 'stencils') {
          const masks = document.createElement('div');
          masks.className = 'paint-tb';
          masks.dataset.toolbar = 'stencils';
          for (const [id, text] of [['stencil-box', 'Box'], ['stencil-free', 'Free']]) {
            const b = desk.button(targetWin, id, text);
            if (E.tool === id) b.classList.add('selected');
            b.setAttribute('aria-pressed', String(E.tool === id));
            masks.appendChild(b);
          }
          const clearStencil = desk.button(targetWin, 'stencil-clear', 'Clear');
          clearStencil.disabled = !E.stencil;
          const lockBtn = desk.button(targetWin, 'lock', E.lock ? 'Unlock' : 'Lock');
          if (E.lock) lockBtn.classList.add('selected');
          lockBtn.setAttribute('aria-pressed', String(Boolean(E.lock)));
          lockBtn.setAttribute('aria-label', E.lock ? `Unlock ${hex(E.lock)}` : `Lock ${hex(E.colour)}`);
          const matteBtn = desk.button(targetWin, 'matte', E.matte ? 'No matte' : 'Matte');
          if (E.matte) matteBtn.classList.add('selected');
          matteBtn.setAttribute('aria-pressed', String(Boolean(E.matte)));
          matteBtn.setAttribute('aria-label', E.matte ? `Clear the matte on ${hex(E.matte)}` : `Matte ${hex(E.colour)}`);
          masks.append(clearStencil, lockBtn, matteBtn);
          if (E.custom) {
            const picked = document.createElement('div');
            picked.className = 'line';
            picked.appendChild(desk.label(`Picked up ${E.custom.w}x${E.custom.h}`));
            masks.appendChild(picked);
          }
          masks.appendChild(barFloatBtn(targetWin, 'stencils', 'Stencils', floating));
          return masks;
        }
        if (key === 'animation') {
          const fc = frameCount();
          if (E.frameIdx >= fc) E.frameIdx = Math.max(0, fc - 1);
          const animBar = document.createElement('div');
          animBar.className = 'paint-tb';
          animBar.dataset.toolbar = 'animation';
          const prevBtn = desk.button(targetWin, 'frame-prev', 'Prev');
          prevBtn.disabled = E.frameIdx <= 0;
          const frameLbl = desk.label(`Frame ${E.frameIdx + 1}/${fc}`);
          frameLbl.classList.add('paint-frame');
          const nextBtn = desk.button(targetWin, 'frame-next', 'Next');
          nextBtn.disabled = E.frameIdx >= fc - 1;
          const onionBtn = desk.button(targetWin, 'onion', 'Onion');
          if (E.onion) onionBtn.classList.add('selected');
          onionBtn.setAttribute('aria-pressed', String(E.onion));
          const insBtn = desk.button(targetWin, 'frame-ins', 'Ins');
          const dupBtn = desk.button(targetWin, 'frame-dup', 'Dup');
          const delBtn = desk.button(targetWin, 'frame-del', 'Del');
          delBtn.disabled = fc <= 1;
          animBar.append(prevBtn, frameLbl, nextBtn, onionBtn, insBtn, dupBtn, delBtn);
          const list2 = anims();
          if (list2.length) {
            list2.forEach((a, i) => {
              const b = desk.button(targetWin, `anim:${i}`, `${a.owner} ${animLabel(a)}`);
              if (E.preview === i) b.classList.add('selected');
              animBar.appendChild(b);
            });
            animBar.appendChild(prevCanvas);
          }
          animBar.appendChild(barFloatBtn(targetWin, 'animation', 'Animation', floating));
          return animBar;
        }
        if (key === 'cycling') {
          const r = rangeNow();
          const panel = document.createElement('div');
          panel.className = 'paint-tb';
          panel.dataset.toolbar = 'cycling';
          const rangeLine = desk.label(`${r.start}-${r.start + r.len - 1}/${shownColours.length}`);
          rangeLine.classList.add('paint-range');
          rangeLine.setAttribute('aria-label', `Palette range, entries ${r.start} to ${r.start + r.len - 1} of ${shownColours.length}`);
          const cycleBtn = desk.button(targetWin, 'cycle', E.cycling ? 'Stop' : 'Cycle');
          if (E.cycling) cycleBtn.classList.add('selected');
          cycleBtn.setAttribute('aria-pressed', String(E.cycling));
          cycleBtn.setAttribute('aria-label', E.cycling ? 'Stop the colour cycle' : 'Cycle the range on the canvas');
          const rateBtn = desk.button(targetWin, 'cycle-rate', `Rate ${E.cycleRate}/s`);
          rateBtn.setAttribute('aria-label', `Colour cycle rate, ${E.cycleRate} steps a second`);
          panel.append(
            rangeLine,
            desk.button(targetWin, 'remap-', 'Remap-'),
            desk.button(targetWin, 'remap+', 'Remap+'),
            desk.button(targetWin, 'spread', 'Spread'),
            desk.button(targetWin, 'mix', 'Mix'),
            desk.button(targetWin, 'range-all', 'All'),
            cycleBtn,
            rateBtn,
            barFloatBtn(targetWin, 'cycling', 'Cycling', floating),
          );
          return panel;
        }
        if (key === 'layers') {
          const wrap = document.createElement('div');
          wrap.className = floating ? 'col' : 'paint-tb';
          wrap.dataset.toolbar = 'layers';
          const delBtn = desk.button(targetWin, 'layer-del', 'Del');
          delBtn.disabled = E.layers.length <= 1;
          const upBtn = desk.button(targetWin, 'layer-up', 'Up');
          upBtn.disabled = E.activeLayer + 1 >= E.layers.length;
          const downBtn = desk.button(targetWin, 'layer-down', 'Down');
          downBtn.disabled = E.activeLayer <= 0;
          const mergeBtn = desk.button(targetWin, 'layer-merge', 'Merge');
          mergeBtn.disabled = E.activeLayer <= 0;
          const flatBtn = desk.button(targetWin, 'layer-flatten', 'Flatten');
          flatBtn.disabled = E.layers.length <= 1;
          if (!floating) {
            const cur = E.layers[E.activeLayer];
            const vis = desk.button(targetWin, `layer-vis:${E.activeLayer}`, cur.visible ? 'On' : 'Off');
            if (cur.visible) vis.classList.add('selected');
            vis.setAttribute('aria-pressed', String(cur.visible));
            wrap.append(
              desk.button(targetWin, 'layers', `${E.activeLayer + 1}/${E.layers.length}`),
              vis,
              desk.button(targetWin, 'layer-add', 'Add'),
              delBtn,
              upBtn,
              downBtn,
              mergeBtn,
              flatBtn,
              barFloatBtn(targetWin, 'layers', 'Layers', false),
            );
            return wrap;
          }
          const r1 = document.createElement('div');
          r1.className = 'row';
          r1.append(
            desk.button(targetWin, 'layer-add', 'Add'),
            desk.button(targetWin, 'layer-dup', 'Dup'),
            delBtn,
            upBtn,
            downBtn,
            barFloatBtn(targetWin, 'layers', 'Layers', true),
          );
          const r2 = document.createElement('div');
          r2.className = 'row';
          r2.append(mergeBtn, flatBtn);
          const list = document.createElement('div');
          list.className = 'list';
          for (let i = E.layers.length - 1; i >= 0; i -= 1) {
            const l = E.layers[i];
            const row = document.createElement('div');
            row.className = 'row';
            const vis = desk.button(targetWin, `layer-vis:${i}`, l.visible ? 'On' : 'Off');
            if (l.visible) vis.classList.add('selected');
            vis.setAttribute('aria-pressed', String(l.visible));
            const sel = desk.button(targetWin, `layer-sel:${i}`, `${i === E.activeLayer ? '> ' : '  '}${l.name}`, { cls: 'item' });
            if (i === E.activeLayer) sel.classList.add('selected');
            row.append(vis, sel);
            list.appendChild(row);
          }
          wrap.append(r1, r2, list);
          return wrap;
        }
        return document.createElement('div');
      }

      function renderBars() {
        for (const [key, bw] of E.barWins) {
          const el = buildBar(key, bw, true);
          if (key === 'layers') bw.body.replaceChildren(...el.children);
          else bw.body.replaceChildren(el);
        }
      }

      function undockBar(key) {
        if (E.barWins.has(key)) { E.barWins.get(key).raise(); return; }
        const meta = BAR_META[key];
        if (!meta) return;
        E.visibleBars.add(key);
        E.undocked.add(key);
        const a = screen.area.getBoundingClientRect();
        const bw = Math.min(meta.w, a.width - 24);
        const bh = Math.min(meta.h, a.height - 24);
        const idx = E.barWins.size;
        const w = desk.window(screen, {
          id: key === 'layers' ? `paint-layers:${img.name}` : `paint-bar:${key}:${img.name}`,
          title: `${meta.title} (${img.name})`,
          x: Math.max(0, Math.min(E.win.rect.x + 24 + idx * 18, a.width - bw)),
          y: Math.max(0, Math.min(E.win.rect.y + 32 + idx * 18, a.height - bh)),
          w: bw,
          h: bh,
          minW: 110,
          minH: 70,
          onMessage: async (msg) => {
            if (msg.kind === 'close') { dockBar(key); return; }
            if (msg.kind !== 'gadget') return;
            await handleGadget(msg.id);
          },
        });
        E.barWins.set(key, w);
        render();
      }

      function dockBar(key) {
        const w = E.barWins.get(key);
        E.barWins.delete(key);
        E.undocked.delete(key);
        if (w) w.close();
        render();
      }

      function mutateLayers(fn) {
        const before = snapshot();
        if (!fn()) return;
        pushUndo(before);
        sync();
        commit();
      }

      let shownColours = [];
      const hex = (c) => (c[3] ? `#${[c[0], c[1], c[2]].map((v) => v.toString(16).padStart(2, '0')).join('')}` : 'transparent');
      function render() {
        shownColours = colours();
        const r = rangeNow();
        const pal = document.createElement('div');
        pal.className = 'row swatches';
        shownColours.forEach((c, i) => {
          const cell = document.createElement('div');
          cell.className = i >= r.start && i < r.start + r.len ? 'swatch-cell in-range' : 'swatch-cell';
          const idx = document.createElement('span');
          idx.className = 'swatch-index';
          idx.textContent = String(i);
          idx.setAttribute('aria-hidden', 'true');
          cell.append(swatch(c, i), idx);
          cell.addEventListener('click', (e) => {
            if (!e.shiftKey) return;
            e.preventDefault();
            e.stopPropagation();
            pickRange(i);
          }, true);
          pal.appendChild(cell);
        });
        if (!art.palette.length) {
          pal.append(desk.button(E.win, 'new-colour', 'Colour...'), desk.button(E.win, 'edit-colour', 'Edit'));
        }

        const menuBar = document.createElement('div');
        menuBar.className = 'paint-menu';
        for (const [key, label] of [
          ['modes', 'Modes'],
          ['stencils', 'Stencils'],
          ['animation', 'Anim'],
          ['layers', 'Layers'],
          ['cycling', 'Cycle'],
          ['tools', 'Tools'],
        ]) {
          const on = E.visibleBars.has(key);
          const b = desk.button(E.win, `bar:${key}`, label);
          if (on) b.classList.add('selected');
          b.setAttribute('aria-pressed', String(on));
          menuBar.appendChild(b);
        }
        xyEl = document.createElement('div');
        xyEl.className = 'line paint-xy';
        xyEl.textContent = hovered ? `${hovered[0]}, ${hovered[1]}` : NOT_ON_SHEET;
        xyEl.setAttribute('aria-label', 'Pointer position in the sheet');
        menuBar.appendChild(xyEl);

        const out = [menuBar];
        const showBar = (key) => E.visibleBars.has(key) && !E.undocked.has(key);
        if (showBar('modes')) out.push(buildBar('modes', E.win, false));
        const topBars = document.createElement('div');
        topBars.className = 'paint-tb-row';
        if (showBar('stencils')) topBars.appendChild(buildBar('stencils', E.win, false));
        if (showBar('animation')) topBars.appendChild(buildBar('animation', E.win, false));
        if (topBars.children.length) out.push(topBars);

        const main = document.createElement('div');
        main.className = 'paint-main';
        main.appendChild(view);
        if (showBar('tools')) main.appendChild(buildBar('tools', E.win, false));
        out.push(main);

        const pairRow = document.createElement('div');
        pairRow.className = 'paint-tb-row';
        pairRow.appendChild(line(`Left ${hex(E.colour)} | Right ${hex(E.colour2)}`));
        if (showBar('layers')) pairRow.appendChild(buildBar('layers', E.win, false));
        out.push(pairRow, pal);
        if (showBar('cycling')) out.push(buildBar('cycling', E.win, false));
        out.push(line(`${W}x${H}, frames ${img.frame_width}x${img.frame_height} | ${img.file}${hooks.isDirty(img.file) ? ' (edited)' : ''}`));

        E.win.body.replaceChildren(...out);
        prevCanvas.style.setProperty('--fw', img.frame_width);
        prevCanvas.style.setProperty('--fh', img.frame_height);
        renderBars();
      }

      async function handleGadget(id) {
        if (id.startsWith('bar:')) {
          const key = id.slice(4);
          if (E.visibleBars.has(key)) {
            E.visibleBars.delete(key);
            const fw = E.barWins.get(key);
            E.barWins.delete(key);
            E.undocked.delete(key);
            if (fw) fw.close();
          } else {
            E.visibleBars.add(key);
          }
          render();
          return;
        }
        if (id.startsWith('undock:')) { undockBar(id.slice(7)); return; }
        if (id.startsWith('dock:')) { dockBar(id.slice(5)); return; }
        if (id.startsWith('tool:')) {
          E.tool = id.slice(5);
          E.floating = null;
          if (E.tool === 'text') openTextDialog();
          draw();
          render();
          return;
        }
        if (id.startsWith('colour:')) { E.colour = [...shownColours[Number(id.slice(7))], 255]; if (E.tool === 'eraser' || E.tool === 'pick') E.tool = 'pencil'; render(); return; }
        if (id.startsWith('brush:')) { E.brush = Number(id.slice(6)); E.custom = null; draw(); render(); return; }
        if (id.startsWith('mode:')) { E.mode = id.slice(5); render(); return; }
        if (id === 'remap-') { remap(-1); return; }
        if (id === 'remap+') { remap(1); return; }
        if (id === 'spread' || id === 'mix') { spreadOrMix(id); return; }
        if (id === 'range-all') { E.range = { start: 0, len: colours().length }; E.rangeAnchor = null; render(); return; }
        if (id === 'stencil-box' || id === 'stencil-free') { E.tool = id; render(); return; }
        if (id === 'stencil-clear') { E.stencil = null; scrimFor = null; E.tool = 'pencil'; draw(); render(); return; }
        if (id === 'lock') { E.lock = E.lock ? null : E.colour.slice(0, 3); render(); return; }
        if (id === 'matte') { E.matte = E.matte ? null : E.colour.slice(0, 3); render(); return; }
        if (id === 'cycle') { if (E.cycling) cycleStop(); else cycleStart(); draw(); render(); return; }
        if (id === 'cycle-rate') {
          E.cycleRate = CYCLE_RATES[(CYCLE_RATES.indexOf(E.cycleRate) + 1) % CYCLE_RATES.length];
          if (E.cycling) cycleStart();
          render();
          return;
        }
        if (id.startsWith('anim:')) {
          const i = Number(id.slice(5));
          E.preview = E.preview === i ? null : i;
          started = 0;
          if (E.preview !== null && !raf) animate(performance.now());
          render();
          return;
        }
        if (id === 'layer-add') {
          mutateLayers(() => {
            const nid = E.nextLayerId++;
            E.layers.splice(E.activeLayer + 1, 0, { id: nid, name: `Layer ${nid}`, visible: true, px: new Uint8ClampedArray(W * H * 4) });
            E.activeLayer += 1;
            return true;
          });
          return;
        }
        if (id === 'layer-dup') {
          mutateLayers(() => {
            const cur = E.layers[E.activeLayer];
            const nid = E.nextLayerId++;
            E.layers.splice(E.activeLayer + 1, 0, { id: nid, name: `${cur.name} copy`, visible: cur.visible, px: cur.px.slice() });
            E.activeLayer += 1;
            return true;
          });
          return;
        }
        if (id === 'layer-del') {
          mutateLayers(() => {
            if (E.layers.length <= 1) return false;
            E.layers.splice(E.activeLayer, 1);
            E.activeLayer = Math.max(0, Math.min(E.activeLayer, E.layers.length - 1));
            return true;
          });
          return;
        }
        if (id === 'layer-up') {
          mutateLayers(() => {
            if (E.activeLayer + 1 >= E.layers.length) return false;
            const tmp = E.layers[E.activeLayer];
            E.layers[E.activeLayer] = E.layers[E.activeLayer + 1];
            E.layers[E.activeLayer + 1] = tmp;
            E.activeLayer += 1;
            return true;
          });
          return;
        }
        if (id === 'layer-down') {
          mutateLayers(() => {
            if (E.activeLayer <= 0) return false;
            const tmp = E.layers[E.activeLayer];
            E.layers[E.activeLayer] = E.layers[E.activeLayer - 1];
            E.layers[E.activeLayer - 1] = tmp;
            E.activeLayer -= 1;
            return true;
          });
          return;
        }
        if (id === 'layer-merge') {
          mutateLayers(() => {
            if (E.activeLayer <= 0) return false;
            const upper = E.layers[E.activeLayer];
            const lower = E.layers[E.activeLayer - 1];
            if (upper.visible) {
              for (let i = 0; i < upper.px.length; i += 4) {
                if (upper.px[i + 3] !== 255) continue;
                lower.px[i] = upper.px[i];
                lower.px[i + 1] = upper.px[i + 1];
                lower.px[i + 2] = upper.px[i + 2];
                lower.px[i + 3] = 255;
              }
            }
            E.layers.splice(E.activeLayer, 1);
            E.activeLayer -= 1;
            return true;
          });
          return;
        }
        if (id === 'layer-flatten') {
          mutateLayers(() => {
            if (E.layers.length <= 1) return false;
            const flat = new Uint8ClampedArray(W * H * 4);
            compositeLayers(flat, E.layers);
            E.layers = [{ id: 1, name: 'Layer 1', visible: true, px: flat }];
            E.activeLayer = 0;
            return true;
          });
          return;
        }
        if (id.startsWith('layer-vis:')) {
          const idx = Number(id.slice(10));
          mutateLayers(() => {
            if (!E.layers[idx]) return false;
            E.layers[idx].visible = !E.layers[idx].visible;
            return true;
          });
          return;
        }
        if (id.startsWith('layer-sel:')) {
          const idx = Number(id.slice(10));
          if (E.layers[idx]) { E.activeLayer = idx; render(); }
          return;
        }
        switch (id) {
          case 'undo': stepUndo(E.undo, E.redo); return;
          case 'redo': stepUndo(E.redo, E.undo); return;
          case 'zoom-in': E.zoom = ZOOMS.find((z) => z > E.zoom) || E.zoom; draw(); render(); return;
          case 'zoom-out': E.zoom = [...ZOOMS].reverse().find((z) => z < E.zoom) || E.zoom; draw(); render(); return;
          case 'grid': E.grid = !E.grid; draw(); render(); return;
          case 'sym-x': E.symX = !E.symX; draw(); render(); return;
          case 'sym-y': E.symY = !E.symY; draw(); render(); return;
          case 'cut': doCut(); return;
          case 'copy': doCopy(); return;
          case 'paste': doPaste(); return;
          case 'warp': openWarpDialog(); return;
          case 'layers': undockBar('layers'); return;
          case 'flip-h': doFlip(true); return;
          case 'flip-v': doFlip(false); return;
          case 'frame-prev': if (E.frameIdx > 0) { E.frameIdx -= 1; draw(); render(); } return;
          case 'frame-next': if (E.frameIdx + 1 < frameCount()) { E.frameIdx += 1; draw(); render(); } return;
          case 'onion': E.onion = !E.onion; draw(); render(); return;
          case 'frame-ins': await editFrames('insert'); return;
          case 'frame-dup': await editFrames('dup'); return;
          case 'frame-del': await editFrames('del'); return;
          case 'brush-dotted': E.dotted = !E.dotted; draw(); render(); return;
          case 'export-png': E.exportPng(); return;
          case 'new-colour': {
            pickMode = 'add';
            addOpened = true;
            pendingAdd = null;
            colourInput.value = E.colour[3] ? hex(E.colour) : '#000000';
            colourInput.click();
            return;
          }
          case 'edit-colour': {
            if (art.palette.length) {
              desk.requester(E.win, {
                title: 'Palette',
                lines: [
                  'Edit writes a new colour, and this script declares palette:.',
                  'The declaration belongs to the author: change it in the script.',
                  'Remap moves pixels between the declared colours and always works.',
                ],
              });
              return;
            }
            const idx = E.colour[3] ? indexOfColour(colours(), E.colour) : -1;
            if (idx < 0) return;
            pickMode = 'edit';
            addOpened = false;
            editIdx = idx;
            editFrom = E.own[idx].slice();
            editBefore = snapshot();
            editPushed = false;
            colourInput.value = hex(E.colour);
            colourInput.click();
            return;
          }
          default:
        }
      }

    const a = screen.area.getBoundingClientRect();
    const pw = Math.min(Math.max(760, Math.round(a.width * 0.65)), a.width - 24);
    const ph = Math.min(Math.max(620, Math.round(a.height * 0.85)), a.height - 24);
    E.win = desk.window(screen, {
      id: `paint:${img.name}`, title: `Paint ${img.name}`, x: Math.max(0, Math.min(120, a.width - pw)), y: 20, w: pw, h: ph, minW: 220, minH: 200,
      onMessage: async (msg) => {
        if (msg.kind === 'close') { close(); return; }
        if (msg.kind === 'resize') { render(); return; }
        if (msg.kind !== 'gadget') return;
        await handleGadget(msg.id);
      },
    });
    // Mount outside E.win.body so render() never detaches the colour input while the OS picker is open.
    E.win.el.appendChild(colourInput);

    function exportPng(opts = {}) {
      const out = hooks.encode(W, H, E.pixels);
      if (!out.ok) {
        desk.requester(E.win, { title: 'Export PNG', tone: 'fault', lines: ['The Studio could not write this sheet as a PNG:', out.error] });
        return { ok: false, error: out.error };
      }
      const filename = (img.file || `${img.name}.png`).split('/').pop();
      if (opts.download !== false) {
        const a = document.createElement('a');
        const url = URL.createObjectURL(new Blob([out.bytes], { type: 'image/png' }));
        a.href = url;
        a.download = filename;
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
      }
      return { ok: true, filename, bytes: out.bytes };
    }

    function close() {
      cycleStop(); // the cycle never outlives its window (P52-07)
      if (raf) cancelAnimationFrame(raf);
      raf = 0;
      if (E.textWin) { E.textWin.close(); E.textWin = null; }
      if (E.warpWin) { E.warpWin.close(); E.warpWin = null; }
      for (const bw of E.barWins.values()) bw.close();
      E.barWins.clear();
      E.undocked.clear();
      document.removeEventListener('keydown', onKey);
      E.grab = null;
      E.win.close();
      E.win = null;
      editors.delete(img.name);
    }

    render();
    sync();
    E.close = close;
    E.exportPng = exportPng;
    E.state = () => ({ name: img.name, file: img.file, size: [W, H], frameSize: [img.frame_width, img.frame_height], frameIdx: E.frameIdx, frameCount: frameCount(), onion: E.onion, text: { font: E.textFont, scale: E.textScale }, warp: E.floating && E.floating.warp ? { ...E.floating.warp } : null, layers: E.layers.map((l) => ({ name: l.name, visible: l.visible })), activeLayer: E.activeLayer, visibleBars: [...E.visibleBars], undocked: [...E.undocked], tool: E.tool, mode: E.mode, range: { start: rangeNow().start, len: rangeNow().len }, cycle: { on: E.cycling, rate: E.cycleRate, shift: E.cycleShift }, stencil: E.stencil ? E.stencil.reduce((n, v) => n + v, 0) : 0, lock: E.lock ? E.lock.slice() : null, matte: E.matte ? E.matte.slice() : null, sym: { x: E.symX, y: E.symY }, grid: E.grid, sel: E.sel && !E.sel.dragging ? { ...E.sel } : null, floating: E.floating ? { x: E.floating.x, y: E.floating.y, w: E.floating.w, h: E.floating.h } : null, copyBuffer: copyBuffer ? { w: copyBuffer.w, h: copyBuffer.h } : null, panelColours: colours().map((c) => c.slice(0, 3)), shape: E.stroke && E.stroke.shape ? { kind: E.stroke.shape.kind, from: [E.stroke.shape.x0, E.stroke.shape.y0], to: [E.stroke.shape.x1, E.stroke.shape.y1] } : null, brush: { size: E.brush, dotted: E.dotted, custom: E.custom ? { w: E.custom.w, h: E.custom.h, from: E.custom.from } : null }, colour: E.colour.slice(0, 3), colour2: E.colour2[3] ? E.colour2.slice(0, 3) : null, zoom: E.zoom, undo: E.undo.length, redo: E.redo.length, preview: E.preview, frame: prevCanvas.dataset.frame || null, error: E.error });
    E.paintAt = (x, y, tool, button = 0) => {
      // For tests: one click of `tool` at sheet pixel (x, y), through the same stroke path.
      const r = canvas.getBoundingClientRect();
      const ev = (type) => new PointerEvent(type, { bubbles: true, button, buttons: button === 2 ? 2 : 1, pointerId: 1, clientX: r.left + (x + 0.5) * r.width / W, clientY: r.top + (y + 0.5) * r.height / H });
      if (tool) E.tool = tool;
      canvas.dispatchEvent(ev('pointerdown'));
      canvas.dispatchEvent(ev('pointerup'));
    };
    E.pixel = (x, y) => Array.from(E.pixels.slice((y * W + x) * 4, (y * W + x) * 4 + 4));
    E.shown = (x, y) => {
      // For tests: the colour the canvas itself shows at a sheet pixel, so a check can tell pixels
      // that were written and drawn from a drag's preview that was only ever painted.
      const z = E.zoom;
      const d = ctx.getImageData(x * z + (z >> 1), y * z + (z >> 1), 1, 1).data;
      return [d[0], d[1], d[2], d[3]];
    };
    E.distinct = () => {
      // For tests: every colour the sheet holds, in first-appearance order, transparency included
      // as alpha 0. The modes' palette rule is checked against this, whole sheet and all.
      const seen = new Set();
      const out = [];
      for (let i = 0; i < E.pixels.length; i += 4) {
        const c = [E.pixels[i], E.pixels[i + 1], E.pixels[i + 2], E.pixels[i + 3]];
        const k = c.join(',');
        if (seen.has(k)) continue;
        seen.add(k);
        out.push(c);
      }
      return out;
    };
    E.patch = (x0, y0, w, h) => {
      // For tests: a rectangle of the sheet, row by row, clipped to the sheet.
      const rows = [];
      for (let y = Math.max(0, y0); y < Math.min(H, y0 + h); y++) {
        const row = [];
        for (let x = Math.max(0, x0); x < Math.min(W, x0 + w); x++) row.push(E.pixel(x, y));
        rows.push(row);
      }
      return rows;
    };
    return E;
  }

  // ------------------------------------------------------------ new images and import

  let formWin = null;

  // A name the script can use from a file's name: letters, digits, and underscores, starting
  // with a capital letter (D-197; the module checks the same rule).
  function nameFrom(stem) {
    let n = stem.replace(/\.png$/i, '').replace(/[^A-Za-z0-9_]+/g, '_').replace(/^_+|_+$/g, '');
    if (!/^[A-Za-z]/.test(n)) n = `Image${n}`;
    return n.charAt(0).toUpperCase() + n.slice(1);
  }

  // The script offered first: the one that already declares PNG images, else the main script.
  function defaultScript() {
    const counts = new Map();
    for (const img of (art && art.images) || []) if (img.file) counts.set(img.script, (counts.get(img.script) || 0) + 1);
    let best = hooks.mainScript();
    let most = 0;
    for (const [script, n] of counts) if (n > most) { best = script; most = n; }
    return best;
  }

  async function importPng() {
    if (!await hooks.ready('Import PNG')) return null;
    const picked = await hooks.pickPng();
    if (!picked) return null;
    return openForm(picked);
  }

  // The form for a new image (`imported` null) or an import ({ name, bytes }). Text fields are
  // the browser's own inputs, styled as recessed string gadgets; the rest are gadgets.
  function openForm(imported) {
    if (formWin) formWin.close();
    const a = screen.area.getBoundingClientRect();
    const st = {
      script: defaultScript(),
      fileTouched: false,
    };
    const fields = {};
    const input = (id, label, value, opts = {}) => {
      const wrap = document.createElement('label');
      wrap.className = 'line field';
      wrap.appendChild(desk.label(label));
      const el = document.createElement('input');
      el.className = 'strgad';
      el.value = value;
      el.name = id;
      el.setAttribute('aria-label', label);
      el.autocomplete = 'off';
      el.spellcheck = false;
      if (opts.number) { el.inputMode = 'numeric'; el.size = 5; }
      el.addEventListener('keydown', (e) => e.stopPropagation());
      wrap.appendChild(el);
      fields[id] = el;
      return wrap;
    };
    const startName = imported ? nameFrom(imported.name) : 'NewImage';
    const fileFor = (n) => (imported ? `art/${imported.name}` : `art/${n.toLowerCase()}.png`);
    formWin = desk.window(screen, {
      id: 'new-image', title: imported ? `Import ${imported.name}` : 'New image', x: Math.max(0, Math.min(200, a.width - 480)), y: 60, w: Math.min(Math.max(480, Math.round(a.width * 0.38)), a.width - 24), h: Math.min(Math.max(480, Math.round(a.height * 0.68)), a.height - 36), minW: 220, minH: 200,
      onMessage: async (msg) => {
        if (msg.kind === 'close' || (msg.kind === 'gadget' && msg.id === 'form-cancel')) { formWin.close(); formWin = null; return; }
        if (msg.kind !== 'gadget') return;
        if (msg.id.startsWith('script:')) { st.script = msg.id.slice(7); render(); return; }
        if (msg.id === 'form-add') await submit();
      },
    });
    const body = [];
    body.push(input('name', 'Name', startName));
    body.push(input('file', 'File', fileFor(startName)));
    if (!imported) {
      body.push(input('width', 'Width', '32', { number: true }));
      body.push(input('height', 'Height', '32', { number: true }));
    }
    body.push(input('fw', 'Frame width', '', { number: true }));
    body.push(input('fh', 'Frame height', '', { number: true }));
    fields.name.addEventListener('input', () => { if (!st.fileTouched && !imported) fields.file.value = fileFor(fields.name.value); });
    fields.file.addEventListener('input', () => { st.fileTouched = true; });
    const scriptsLine = line('Add the line to:');
    const listEl = document.createElement('div');
    listEl.className = 'list';
    const buttonsRow = document.createElement('div');
    buttonsRow.className = 'row';
    buttonsRow.append(desk.button(formWin, 'form-add', imported ? 'Import' : 'Add'), desk.button(formWin, 'form-cancel', 'Cancel'));
    function render() {
      const n = cols(formWin);
      listEl.replaceChildren(...hooks.scripts().map((path) => {
        const b = desk.button(formWin, `script:${path}`, fit(`${path === st.script ? '> ' : '  '}${path}`, n - 2), { cls: 'item' });
        if (path === st.script) b.classList.add('selected');
        return b;
      }));
    }
    formWin.body.replaceChildren(...body, scriptsLine, listEl, buttonsRow);
    render();
    fields.name.focus();
    fields.name.select();

    async function submit() {
      const num = (el, label, required) => {
        const t = el.value.trim();
        if (!t && !required) return 0;
        const v = Number(t);
        if (!Number.isInteger(v) || v < 1 || v > 2048) throw new Error(`${label} is a whole number from 1 to 2048`);
        return v;
      };
      let req;
      try {
        req = {
          script: st.script,
          name: fields.name.value.trim(),
          file: fields.file.value.trim(),
          fw: num(fields.fw, 'Frame width', false),
          fh: num(fields.fh, 'Frame height', false),
        };
        if (imported) req.png = imported.bytes;
        else {
          const w = num(fields.width, 'Width', true);
          const h = num(fields.height, 'Height', true);
          const blank = hooks.encode(w, h, new Uint8ClampedArray(w * h * 4));
          if (!blank.ok) throw new Error(blank.error);
          req.png = blank.bytes;
        }
      } catch (err) {
        await desk.requester(formWin, { title: imported ? 'Import' : 'New image', lines: [errText(err)] });
        return;
      }
      const r = hooks.addImage(req);
      if (!r) return;
      if (r.refused) { await desk.requester(formWin, { title: imported ? 'Import' : 'New image', lines: ['Nothing was added:', r.refused] }); return; }
      if (!r.added) {
        // The compiler refused the result; both changes were undone in the module.
        formWin.close();
        formWin = null;
        await hooks.showResult(r.result);
        return;
      }
      formWin.close();
      formWin = null;
      await list();
      renderArt();
      if (!imported) await openImage(req.name);
    }
    return formWin;
  }

  // Lists the main script's art again for an open Art window, after the project or its main
  // script changed. A script that does not check leaves the window saying so; the project
  // window already shows the diagnostic.
  async function relist() {
    if (!artWin) return;
    const r = hooks.listArt();
    art = r && r.valid ? r : null;
    renderArt();
  }

  // Closes every editor and form, as a new project opens or another main script is chosen:
  // each belongs to the script it was opened for.
  function reset() {
    for (const ed of [...editors.values()]) ed.close();
    if (formWin) { formWin.close(); formWin = null; }
    art = null;
    if (artWin) renderArt();
  }

  // Save wrote this file: its bytes are these pixels now, so painting back to them means the
  // file is its own bytes again, not the ones it held when the editor was opened.
  function fileSaved(path) {
    for (const e of editors.values()) if (e.img.file === path) {
      e.opened = e.pixels.slice();
      e.openedFrames = [e.img.frame_width, e.img.frame_height];
    }
  }

  return {
    openArt,
    openImage,
    openForm,
    relist,
    fileSaved,
    form: () => formWin,
    reset,
    fontGlyph,
    state: () => ({ art: Boolean(art), images: art ? art.images.map((i) => ({ name: i.name, file: i.file })) : [], palette: art ? art.palette.length : 0, paletteColours: art ? art.palette.map((c) => c.slice(0, 3)) : [], editors: [...editors.values()].map((e) => e.state()) }),
    editor: (name) => editors.get(name) || null,
  };
}
