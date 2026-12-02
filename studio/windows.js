// The Studio's window layer (P47-01, D-192): screens, windows, gadgets, held menus, requesters,
// and one message queue per window. Studio code only; the engine has no windowing module
// (D-192 item 4). Every label is drawn in the engine's 5x7 face from the table the build bakes
// in (D-192 item 7), so this layer runs before, and without, the compiler module (item 5).
'use strict';

// Glyph rows are bits 0..6 of each column byte, top to bottom; columns are 5 wide with one
// column of spacing, as `font.char_width` draws them in the engine.
const GLYPH_W = 5;
const GLYPH_H = 7;
const ADVANCE = 6;

function createDesk(root, fontTable) {
  const glyphs = fontTable.glyphs;
  const placeholder = glyphs[fontTable.placeholder];
  const pathCache = new Map();
  const log = [];
  const screens = [];
  let activeWin = null;
  let menuState = null;

  // ---------------------------------------------------------------- text

  function codepoints(text) {
    const out = [];
    for (const ch of String(text)) out.push(ch.codePointAt(0));
    return out;
  }

  // One SVG path per text: each glyph column becomes vertical runs, so a label is a handful of
  // rectangles that CSS colours (fill: currentColor) and scales (--px) without redrawing.
  function textPath(text) {
    const hit = pathCache.get(text);
    if (hit) return hit;
    let d = '';
    let x = 0;
    let count = 0;
    for (const cp of codepoints(text)) {
      count += 1;
      if (cp === 9 || cp === 32) { x += ADVANCE; continue; }
      const cols = cp < 32 || cp === 127 ? null : (glyphs[cp] || placeholder);
      if (cols) {
        for (let c = 0; c < GLYPH_W; c += 1) {
          let r = 0;
          while (r < GLYPH_H) {
            if (!((cols[c] >> r) & 1)) { r += 1; continue; }
            const start = r;
            while (r < GLYPH_H && ((cols[c] >> r) & 1)) r += 1;
            d += `M${x + c} ${start}h1v${r - start}h-1z`;
          }
        }
      }
      x += ADVANCE;
    }
    const out = { d, width: Math.max(1, count * ADVANCE - 1) };
    if (pathCache.size > 4000) pathCache.clear();
    pathCache.set(text, out);
    return out;
  }

  const SVG = 'http://www.w3.org/2000/svg';

  // A label: the pixel text for the eye and a visually hidden copy for screen readers, search,
  // and the accessible name of the gadget it sits in.
  function label(text, cls = '') {
    const wrap = document.createElement('span');
    wrap.className = `label ${cls}`.trim();
    setLabel(wrap, text);
    return wrap;
  }

  function setLabel(wrap, text) {
    const t = String(text);
    if (wrap.dataset.text === t && wrap.firstChild) return;
    wrap.dataset.text = t;
    const { d, width } = textPath(t);
    const svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('class', 'px');
    svg.setAttribute('viewBox', `0 0 ${width} ${GLYPH_H}`);
    svg.setAttribute('aria-hidden', 'true');
    svg.style.setProperty('--w', width);
    const path = document.createElementNS(SVG, 'path');
    path.setAttribute('d', d);
    svg.appendChild(path);
    const sr = document.createElement('span');
    sr.className = 'sr';
    sr.textContent = t;
    wrap.replaceChildren(svg, sr);
  }

  // Splits `text` into lines of at most `cols` characters, at spaces where it can.
  function wrapText(text, cols) {
    const lines = [];
    for (const para of String(text).split('\n')) {
      let line = '';
      for (const word of para.split(' ')) {
        let w = word;
        while ([...w].length > cols) {
          if (line) { lines.push(line); line = ''; }
          const chars = [...w];
          lines.push(chars.slice(0, cols).join(''));
          w = chars.slice(cols).join('');
        }
        if (!line) line = w;
        else if ([...line].length + 1 + [...w].length <= cols) line += ` ${w}`;
        else { lines.push(line); line = w; }
      }
      lines.push(line);
    }
    return lines;
  }

  function px() {
    return parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--px')) || 2;
  }

  // ---------------------------------------------------------------- messages

  // One queue per window, drained in order after the event that posted to it. A handler never
  // runs inside a DOM event, so a handler that opens a requester or closes its own window sees
  // a settled layout, and messages a handler posts wait their turn.
  class Port {
    constructor(win) {
      this.win = win;
      this.queue = [];
      this.draining = false;
    }
    post(msg) {
      const full = { ...msg, window: this.win.id, at: performance.now() };
      log.push(full);
      if (log.length > 100) log.shift();
      this.queue.push(full);
      if (!this.draining) {
        this.draining = true;
        queueMicrotask(() => this.drain());
      }
    }
    async drain() {
      while (this.queue.length) {
        const msg = this.queue.shift();
        try {
          if (this.win.onMessage) await this.win.onMessage(msg);
        } catch (err) {
          desk.onHandlerError(err, msg);
        }
      }
      this.draining = false;
    }
  }

  // ---------------------------------------------------------------- gadgets

  function gadget(text, opts = {}) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = `gad ${opts.cls || ''}`.trim();
    if (opts.id) b.dataset.gadget = opts.id;
    if (opts.title) b.setAttribute('aria-label', opts.title);
    if (text !== null) b.appendChild(label(text));
    if (opts.onPick) b.addEventListener('click', (e) => { e.stopPropagation(); opts.onPick(); });
    return b;
  }

  // A gadget whose release posts { kind: 'gadget', id } to its window's port.
  function button(win, id, text, opts = {}) {
    return gadget(text, { ...opts, id, onPick: () => win.port.post({ kind: 'gadget', id }) });
  }

  // A vertical proportional gadget: knob size is the visible share, position the offset. It
  // reports with `onMove(top)` and is driven with `set(total, visible, top)`.
  function propGadget(onMove) {
    const track = document.createElement('div');
    track.className = 'prop';
    track.setAttribute('role', 'scrollbar');
    track.setAttribute('aria-orientation', 'vertical');
    const knob = document.createElement('div');
    knob.className = 'knob';
    track.appendChild(knob);
    const state = { total: 1, visible: 1, top: 0 };
    function layout() {
      const share = Math.min(1, state.visible / Math.max(1, state.total));
      const span = Math.max(0, state.total - state.visible);
      knob.style.height = `${share * 100}%`;
      knob.style.top = `${span ? (state.top / span) * (1 - share) * 100 : 0}%`;
      track.setAttribute('aria-valuemax', String(span));
      track.setAttribute('aria-valuenow', String(state.top));
      track.classList.toggle('full', share >= 1);
    }
    function moveTo(top) {
      const span = Math.max(0, state.total - state.visible);
      const t = Math.max(0, Math.min(span, Math.round(top)));
      if (t !== state.top) { state.top = t; layout(); onMove(t); }
    }
    knob.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      e.stopPropagation();
      knob.setPointerCapture(e.pointerId);
      const startY = e.clientY;
      const startTop = state.top;
      const h = track.getBoundingClientRect().height;
      const span = Math.max(1, state.total - state.visible);
      const free = Math.max(1, h * (1 - Math.min(1, state.visible / state.total)));
      const move = (ev) => moveTo(startTop + ((ev.clientY - startY) / free) * span);
      const up = () => { knob.removeEventListener('pointermove', move); knob.removeEventListener('pointerup', up); };
      knob.addEventListener('pointermove', move);
      knob.addEventListener('pointerup', up);
    });
    track.addEventListener('pointerdown', (e) => {
      if (e.target !== track) return;
      const k = knob.getBoundingClientRect();
      moveTo(state.top + (e.clientY < k.top ? -state.visible : state.visible));
    });
    return {
      el: track,
      set(total, visible, top) { Object.assign(state, { total, visible, top }); layout(); },
      moveTo,
      get top() { return state.top; },
    };
  }

  // ---------------------------------------------------------------- windows

  let nextId = 1;

  class Win {
    constructor(screen, opts) {
      this.screen = screen;
      this.id = opts.id || `win${nextId++}`;
      this.title = opts.title || '';
      this.onMessage = opts.onMessage || null;
      this.port = new Port(this);
      this.minW = opts.minW || 120;
      this.minH = opts.minH || 60;
      this.zoomed = null;
      this.tile = null;
      this.floatRect = null;
      this.requesters = 0;
      // A window may be closed by its own close gadget and again by its owner; the second
      // close must not remove a different window from the screen's list.
      this.closed = false;

      const el = document.createElement('section');
      el.className = 'win';
      el.dataset.window = this.id;
      el.setAttribute('aria-label', opts.title);
      this.el = el;

      const bar = document.createElement('div');
      bar.className = 'bar';
      this.bar = bar;
      if (opts.closable !== false) {
        bar.appendChild(gadget(null, { cls: 'g-close', title: `Close ${opts.title}`, onPick: () => this.port.post({ kind: 'close' }) }));
      }
      this.titleLabel = label(opts.title, 'title');
      bar.appendChild(this.titleLabel);
      const right = document.createElement('span');
      right.className = 'bar-right';
      if (opts.zoomable !== false) {
        right.appendChild(gadget(null, { cls: 'g-tile-l', title: `Tile left ${opts.title} (Alt+Left)`, onPick: () => this.screen.tileHalf(this, 'left') }));
        right.appendChild(gadget(null, { cls: 'g-tile-r', title: `Tile right ${opts.title} (Alt+Right)`, onPick: () => this.screen.tileHalf(this, 'right') }));
        right.appendChild(gadget(null, { cls: 'g-zoom', title: `Zoom ${opts.title}`, onPick: () => this.zoom() }));
      }
      right.appendChild(gadget(null, { cls: 'g-depth', title: `Depth ${opts.title}`, onPick: () => this.depth() }));
      bar.appendChild(right);
      el.appendChild(bar);

      this.body = document.createElement('div');
      this.body.className = 'body';
      el.appendChild(this.body);

      if (opts.sizable !== false) {
        const size = document.createElement('div');
        size.className = 'g-size';
        size.setAttribute('aria-hidden', 'true');
        size.addEventListener('pointerdown', (e) => this.dragSize(e));
        el.appendChild(size);
      }

      bar.addEventListener('pointerdown', (e) => this.dragMove(e));
      el.addEventListener('pointerdown', () => this.raise(), true);
      el.addEventListener('focusin', () => this.raise());

      screen.area.appendChild(el);
      // Stacking is a z-index, never a move: re-appending a window during pointerdown removes
      // the node the pointer went down on, and the click that follows is lost, so a button in
      // the window the click raises would do nothing. A new window starts in front.
      screen.zTop = (screen.zTop || 0) + 1;
      el.style.zIndex = String(screen.zTop);
      screen.front = this;
      this.place(opts.x ?? 24, opts.y ?? 24, opts.w ?? 360, opts.h ?? 200);
      screen.windows.push(this);
      if (screen.narrow()) this.fill();
      this.activate();
      this.screen.renderTabs();
      this.screen.notifyLayout();
    }

    contentMin() {
      let w = this.minW;
      let h = this.minH;
      if (!this.body || !this.el.isConnected) return { w, h };
      const padX = Math.max(0, this.el.offsetWidth - this.body.clientWidth) || 10 * px();
      const bodyStyle = getComputedStyle(this.body);
      const padY = (parseFloat(bodyStyle.paddingTop) || 0) + (parseFloat(bodyStyle.paddingBottom) || 0);
      const rowGap = parseFloat(bodyStyle.rowGap) || 0;
      for (const row of this.body.querySelectorAll('.row:not(.swatches)')) {
        for (const k of row.children) {
          if (k.offsetParent === null) continue;
          w = Math.max(w, Math.ceil(k.offsetWidth + padX + 4));
        }
      }
      const req = this.el.querySelector('.req');
      if (req) {
        const btns = req.querySelector('.req-buttons');
        if (btns) {
          const kids = [...btns.children];
          const gap = parseFloat(getComputedStyle(btns).columnGap) || 0;
          let bw = 0;
          for (const k of kids) bw += k.offsetWidth;
          bw += gap * Math.max(0, kids.length - 1);
          w = Math.max(w, Math.ceil(bw + 16 * px() + padX));
        }
        h = Math.max(h, Math.ceil(this.bar.offsetHeight + req.offsetHeight + 16 * px()));
      }
      const bodyKids = [...this.body.children].filter((c) => c.offsetParent !== null);
      if (bodyKids.length) {
        let fixedH = 0;
        let hasFlex = false;
        for (const k of bodyKids) {
          const flexGrow = parseFloat(getComputedStyle(k).flexGrow) || 0;
          if (flexGrow > 0) hasFlex = true;
          else fixedH += k.offsetHeight;
        }
        const totalGaps = rowGap * Math.max(0, bodyKids.length - 1);
        const flexMin = hasFlex ? 40 * px() : 0;
        h = Math.max(h, Math.ceil(this.bar.offsetHeight + padY + fixedH + totalGaps + flexMin + 4));
      }
      return { w, h };
    }

    place(x, y, w, h, opts = {}) {
      const a = this.screen.area.getBoundingClientRect();
      const hasContent = !opts.force && this.body && this.body.children.length;
      const min = hasContent ? this.contentMin() : { w: opts.force ? 40 : this.minW, h: opts.force ? 40 : this.minH };
      const W = Math.min(a.width, Math.max(min.w, w));
      this.el.style.width = `${W}px`;
      const minH = hasContent ? this.contentMin().h : (opts.force ? 40 : this.minH);
      const H = Math.min(a.height, Math.max(minH, h));
      this.rect = {
        x: Math.max(0, Math.min(x, a.width - W)),
        y: Math.max(0, Math.min(y, a.height - H)),
        w: W,
        h: H,
      };
      Object.assign(this.el.style, {
        left: `${this.rect.x}px`, top: `${this.rect.y}px`, width: `${this.rect.w}px`, height: `${this.rect.h}px`,
      });
    }

    tileRectFor(slot, a) {
      if (a.width < 900) return { x: 0, y: 0, w: Math.round(a.width), h: Math.round(a.height) };
      const wL = Math.floor(a.width / 2);
      const wR = Math.round(a.width) - wL;
      const hT = Math.floor(a.height / 2);
      const hB = Math.round(a.height) - hT;
      switch (slot) {
        case 'left': return { x: 0, y: 0, w: wL, h: Math.round(a.height) };
        case 'right': return { x: wL, y: 0, w: wR, h: Math.round(a.height) };
        case 'tl': return { x: 0, y: 0, w: wL, h: hT };
        case 'tr': return { x: wL, y: 0, w: wR, h: hT };
        case 'bl': return { x: 0, y: hT, w: wL, h: hB };
        case 'br': return { x: wL, y: hT, w: wR, h: hB };
        default: return { x: 0, y: 0, w: Math.round(a.width), h: Math.round(a.height) };
      }
    }

    applyTile(slot, opts = {}) {
      if (!this.tile && !this.floatRect) this.floatRect = { ...this.rect };
      this.tile = slot;
      this.el.dataset.tile = slot;
      const a = this.screen.area.getBoundingClientRect();
      const r = this.tileRectFor(slot, a);
      this.place(r.x, r.y, r.w, r.h, { force: true });
      this.port.post({ kind: 'resize', w: this.rect.w, h: this.rect.h });
      if (!opts.quiet) this.screen.notifyLayout();
    }

    untile(opts = {}) {
      if (!this.tile) return false;
      const r = this.floatRect || { ...this.rect };
      this.tile = null;
      this.el.dataset.tile = '';
      this.floatRect = null;
      this.place(r.x, r.y, r.w, r.h);
      this.port.post({ kind: 'resize', w: this.rect.w, h: this.rect.h });
      if (!opts.quiet) this.screen.notifyLayout();
      return true;
    }

    clearTileState() {
      if (!this.tile) return;
      this.tile = null;
      this.el.dataset.tile = '';
      this.floatRect = null;
    }

    fill() {
      const a = this.screen.area.getBoundingClientRect();
      this.place(0, 0, a.width, a.height);
    }

    setTitle(text) {
      this.title = text || '';
      setLabel(this.titleLabel, text);
      this.el.setAttribute('aria-label', text);
      this.screen.renderTabs();
    }

    activate() {
      if (activeWin === this) return;
      const prev = activeWin;
      activeWin = this;
      if (prev) {
        prev.el.classList.remove('active');
        prev.port.post({ kind: 'deactivate' });
      }
      this.el.classList.add('active');
      this.port.post({ kind: 'activate' });
      this.screen.renderTabs();
    }

    toFront() {
      this.screen.zTop = (this.screen.zTop || 0) + 1;
      this.el.style.zIndex = String(this.screen.zTop);
      this.screen.front = this;
    }

    toBack() {
      this.screen.zBottom = (this.screen.zBottom || 0) - 1;
      this.el.style.zIndex = String(this.screen.zBottom);
      if (this.screen.front === this) this.screen.front = null;
    }

    // Every window raises the same way: a pointer anywhere on it, or focus moving into it,
    // brings it to the front before marking it active. `activate` alone left the stacking to
    // whichever window called `toFront` itself, so editors raised only when they were opened
    // or refreshed. A window that is active but was sent back with the depth gadget still
    // rises, because `toFront` runs before the active check.
    raise() {
      this.toFront();
      this.activate();
    }

    // The depth gadget: to the back when already in front, otherwise to the front.
    depth() {
      if (this.screen.front === this) this.toBack(); else this.toFront();
    }

    // The zoom gadget swaps between the window's place and a second remembered place, which
    // starts as the whole screen.
    zoom() {
      this.clearTileState();
      const a = this.screen.area.getBoundingClientRect();
      const other = this.zoomed || { x: 0, y: 0, w: a.width, h: a.height };
      this.zoomed = { ...this.rect };
      this.place(other.x, other.y, other.w, other.h);
      this.port.post({ kind: 'resize', w: this.rect.w, h: this.rect.h });
      this.screen.notifyLayout();
    }

    close() {
      if (this.closed) return;
      this.closed = true;
      this.el.remove();
      const list = this.screen.windows;
      const at = list.indexOf(this);
      if (at >= 0) list.splice(at, 1);
      if (activeWin === this) {
        activeWin = null;
        const next = list[list.length - 1];
        if (next) next.activate();
      }
      this.screen.renderTabs();
      this.screen.notifyLayout();
    }

    dragMove(e) {
      if (e.button !== 0 || e.target.closest('.gad')) return;
      e.preventDefault();
      this.bar.setPointerCapture(e.pointerId);
      const sx = e.clientX - this.rect.x;
      const sy = e.clientY - this.rect.y;
      let moved = false;
      const move = (ev) => {
        if (!moved && (Math.abs(ev.clientX - sx - this.rect.x) > 2 || Math.abs(ev.clientY - sy - this.rect.y) > 2)) {
          moved = true;
          this.clearTileState();
        }
        if (moved) this.place(ev.clientX - sx, ev.clientY - sy, this.rect.w, this.rect.h);
      };
      const up = () => {
        this.bar.removeEventListener('pointermove', move);
        this.bar.removeEventListener('pointerup', up);
        if (moved) this.screen.notifyLayout();
      };
      this.bar.addEventListener('pointermove', move);
      this.bar.addEventListener('pointerup', up);
    }

    dragSize(e) {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      const g = e.currentTarget;
      g.setPointerCapture(e.pointerId);
      const sx = e.clientX - this.rect.w;
      const sy = e.clientY - this.rect.h;
      this.clearTileState();
      const move = (ev) => this.place(this.rect.x, this.rect.y, ev.clientX - sx, ev.clientY - sy);
      const up = () => {
        g.removeEventListener('pointermove', move);
        g.removeEventListener('pointerup', up);
        this.port.post({ kind: 'resize', w: this.rect.w, h: this.rect.h });
        this.screen.notifyLayout();
      };
      g.addEventListener('pointermove', move);
      g.addEventListener('pointerup', up);
    }
  }

  // ---------------------------------------------------------------- requesters

  // A requester blocks its window until answered and resolves with the id of the gadget
  // picked. Return answers the first gadget, Escape the last, as the period's left-yes,
  // right-no layout reads.
  function requester(win, { title, lines = [], buttons = [{ id: 'ok', label: 'OK' }], tone = 'info' }) {
    return new Promise((resolve) => {
      const veil = document.createElement('div');
      veil.className = 'veil';
      const box = document.createElement('div');
      box.className = `req req-${tone}`;
      box.setAttribute('role', 'alertdialog');
      box.setAttribute('aria-label', title);
      const head = document.createElement('div');
      head.className = 'req-title';
      head.appendChild(label(title));
      box.appendChild(head);
      const text = document.createElement('div');
      text.className = 'req-text';
      const cols = Math.max(16, Math.floor((win.rect.w * 0.9 - 8 * px()) / (ADVANCE * px())));
      for (const line of lines) {
        for (const part of wrapText(line, cols)) {
          const row = document.createElement('div');
          row.className = 'line';
          row.appendChild(label(part));
          text.appendChild(row);
        }
      }
      box.appendChild(text);
      const row = document.createElement('div');
      row.className = 'req-buttons';
      const finish = (id) => {
        veil.remove();
        win.requesters -= 1;
        win.el.classList.toggle('blocked', win.requesters > 0);
        win.port.post({ kind: 'requester', id });
        resolve(id);
      };
      for (const b of buttons) row.appendChild(gadget(b.label, { id: b.id, onPick: () => finish(b.id) }));
      box.appendChild(row);
      box.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); finish(buttons[buttons.length - 1].id); }
        else if (e.key === 'Enter') { e.preventDefault(); e.stopPropagation(); finish(buttons[0].id); }
      });
      veil.appendChild(box);
      win.requesters += 1;
      win.el.classList.add('blocked');
      win.el.appendChild(veil);
      const min = win.contentMin();
      if (win.rect.w < min.w || win.rect.h < min.h) {
        win.place(win.rect.x, win.rect.y, Math.max(win.rect.w, min.w), Math.max(win.rect.h, min.h));
      }
      win.activate();
      row.firstChild.focus();
    });
  }

  // ---------------------------------------------------------------- screens and menus

  class Screen {
    constructor(title) {
      this.windows = [];
      this.menus = [];
      const el = document.createElement('div');
      el.className = 'screen';
      this.el = el;
      const bar = document.createElement('div');
      bar.className = 'sbar';
      this.titleLabel = label(title, 'stitle');
      this.menuButton = gadget('Menus', { cls: 'g-menus', onPick: () => openMenus(this, 'sticky') });
      this.strip = document.createElement('div');
      this.strip.className = 'strip';
      this.strip.setAttribute('role', 'menubar');
      const right = document.createElement('span');
      right.className = 'bar-right';
      right.appendChild(gadget(null, { cls: 'g-depth', title: 'Screen to back', onPick: () => this.depth() }));
      bar.append(this.menuButton, this.titleLabel, this.strip, right);
      this.bar = bar;
      this.toolbar = document.createElement('div');
      this.toolbar.className = 'tbar';
      this.toolbar.setAttribute('role', 'toolbar');
      this.toolbar.setAttribute('aria-label', 'Tools');
      this.toolbar.hidden = true;
      this.area = document.createElement('div');
      this.area.className = 'area';
      this.statusbar = document.createElement('div');
      this.statusbar.className = 'bbar';
      this.statusbar.setAttribute('role', 'toolbar');
      this.statusbar.setAttribute('aria-label', 'Open windows and status');
      this.tabsEl = document.createElement('div');
      this.tabsEl.className = 'bbar-tabs';
      this.statusEl = label('', 'bbar-status');
      this.statusEl.setAttribute('aria-live', 'polite');
      this.statusbar.append(this.tabsEl, this.statusEl);
      el.append(bar, this.toolbar, this.area, this.statusbar);
      root.appendChild(el);
      screens.push(this);
      this.offset = 0;

      // The secondary button opens the menu strip while it is held (desktop pointers); the
      // browser's own context menu never shows on a screen.
      el.addEventListener('contextmenu', (e) => e.preventDefault());
      el.addEventListener('pointerdown', (e) => {
        if (e.button === 2 && e.pointerType === 'mouse') { e.preventDefault(); openMenus(this, 'held', e); }
      });
      bar.addEventListener('pointerdown', (e) => this.dragScreen(e));
      bar.addEventListener('dblclick', (e) => { if (!e.target.closest('.gad')) this.slide(0); });
      this.onLayoutChange = null;
      window.addEventListener('resize', () => this.relayoutTiled());
    }

    notifyLayout() { if (this.onLayoutChange) this.onLayoutChange(); }

    orderedWindows() {
      return this.windows.filter((w) => !w.closed)
        .sort((a, b) => (Number(b.el.style.zIndex) || 0) - (Number(a.el.style.zIndex) || 0));
    }

    tileHalf(win, side) {
      const target = win || activeWin;
      if (!target || target.closed) return false;
      const a = this.area.getBoundingClientRect();
      const cand = this.orderedWindows().filter((w) => w !== target);
      const r = target.rect;
      const covered = cand.find((w) => !(w.rect.x + w.rect.w <= r.x || r.x + r.w <= w.rect.x || w.rect.y + w.rect.h <= r.y || r.y + r.h <= w.rect.y));
      const other = covered || cand[0] || null;
      target.applyTile(side, { quiet: true });
      if (other && a.width >= 900) {
        other.applyTile(side === 'left' ? 'right' : 'left', { quiet: true });
      }
      target.raise();
      this.notifyLayout();
      return true;
    }

    tileGrid() {
      const list = this.orderedWindows().slice(0, 4);
      if (!list.length) return false;
      const slots = ['tl', 'tr', 'bl', 'br'];
      const top = activeWin && list.includes(activeWin) ? activeWin : list[0];
      for (let i = 0; i < list.length; i += 1) {
        list[i].applyTile(slots[i], { quiet: true });
      }
      if (top) top.raise();
      this.notifyLayout();
      return true;
    }

    untileActive() {
      if (activeWin && activeWin.tile) return activeWin.untile();
      let changed = false;
      for (const w of this.windows) {
        if (w.tile && w.untile({ quiet: true })) changed = true;
      }
      if (changed) this.notifyLayout();
      return changed;
    }

    relayoutTiled() {
      for (const w of this.windows) {
        if (w.tile && !w.closed) w.applyTile(w.tile, { quiet: true });
      }
    }

    narrow() { return window.matchMedia('(max-width: 700px)').matches; }

    setTitle(text) { setLabel(this.titleLabel, text); }

    setStatus(text) { if (this.statusEl) setLabel(this.statusEl, text); }

    renderTabs() {
      if (!this.tabsEl) return;
      const out = [];
      for (const w of this.windows) {
        const b = gadget(w.title || w.id, {
          onPick: () => w.raise(),
        });
        b.dataset.tab = w.id;
        if (w === activeWin) {
          b.classList.add('selected');
          b.setAttribute('aria-current', 'true');
        }
        out.push(b);
      }
      this.tabsEl.replaceChildren(...out);
    }

    // Screens slide down by their title bar to show what is behind them, and spring back to
    // the top on a double click.
    dragScreen(e) {
      if (e.button !== 0 || e.target.closest('.gad') || menuState) return;
      e.preventDefault();
      this.bar.setPointerCapture(e.pointerId);
      const start = e.clientY - this.offset;
      const move = (ev) => this.slide(ev.clientY - start);
      const up = () => { this.bar.removeEventListener('pointermove', move); this.bar.removeEventListener('pointerup', up); };
      this.bar.addEventListener('pointermove', move);
      this.bar.addEventListener('pointerup', up);
    }

    slide(y) {
      const max = Math.max(0, window.innerHeight - this.bar.getBoundingClientRect().height);
      this.offset = Math.max(0, Math.min(max, y));
      this.el.style.transform = this.offset ? `translateY(${this.offset}px)` : '';
    }

    depth() {
      if (screens.length < 2) { this.slide(this.offset ? 0 : window.innerHeight * 0.5); return; }
      root.insertBefore(this.el, root.firstChild);
    }

    setMenus(menus) { this.menus = menus; }
  }

  function closeMenus(pick) {
    if (!menuState) return;
    const { screen, onDoc } = menuState;
    screen.bar.classList.remove('menus-open');
    screen.strip.replaceChildren();
    document.removeEventListener('pointerup', onDoc, true);
    document.removeEventListener('pointerdown', onDoc, true);
    document.removeEventListener('keydown', onDoc, true);
    menuState = null;
    if (pick) desk.pickMenu(pick);
  }

  // `held`: the strip lives while the secondary button is down and the item under the pointer
  // at release is picked. `sticky`: a tap opens it, a tap on an item picks, a tap outside or
  // Escape closes. Touch and keyboard users get sticky menus; the items are the same.
  function openMenus(screen, mode) {
    if (menuState) { closeMenus(); if (mode === 'sticky') return; }
    screen.bar.classList.add('menus-open');
    const strip = screen.strip;
    let openTitle = null;
    const titles = [];
    const items = new Map();
    for (const menu of screen.menus) {
      const t = gadget(menu.title, { cls: 'm-title' });
      t.setAttribute('role', 'menuitem');
      t.setAttribute('aria-haspopup', 'true');
      const drop = document.createElement('div');
      drop.className = 'drop';
      drop.setAttribute('role', 'menu');
      for (const item of menu.items) {
        const it = gadget(null, { cls: 'm-item', id: item.id });
        it.setAttribute('role', 'menuitem');
        it.appendChild(label(item.label, 'm-label'));
        if (item.key || item.alt) it.appendChild(label(desk.keyName(item), 'm-key'));
        if (item.checked) it.classList.add('checked');
        if (item.disabled) it.classList.add('disabled');
        items.set(it, item);
        it.addEventListener('click', (e) => { e.stopPropagation(); if (mode === 'sticky') closeMenus(item.disabled ? null : item); });
        drop.appendChild(it);
      }
      const show = () => {
        if (openTitle === t) return;
        for (const other of titles) other.classList.remove('open');
        t.classList.add('open');
        openTitle = t;
      };
      t.addEventListener('pointerenter', show);
      t.addEventListener('click', (e) => { e.stopPropagation(); show(); });
      t.appendChild(drop);
      titles.push(t);
      strip.appendChild(t);
    }
    // Held menus show each title's items as the pointer crosses it, so a drag across the strip
    // reads every menu without a click; drops are children of their titles for that reason.
    const onDoc = (e) => {
      if (e.type === 'keydown') {
        if (e.key === 'Escape') { e.preventDefault(); closeMenus(); }
        return;
      }
      // The document hears the release first (capture), so it reads the item under the
      // pointer itself rather than waiting for the item's own listener.
      if (mode === 'held' && e.type === 'pointerup') {
        const under = document.elementFromPoint(e.clientX, e.clientY);
        const item = items.get(under && under.closest('.m-item'));
        closeMenus(item && !item.disabled ? item : null);
        return;
      }
      if (mode === 'sticky' && e.type === 'pointerdown' && !e.target.closest('.strip, .g-menus')) closeMenus();
    };
    menuState = { screen, onDoc };
    document.addEventListener('pointerup', onDoc, true);
    document.addEventListener('pointerdown', onDoc, true);
    document.addEventListener('keydown', onDoc, true);
    if (mode === 'sticky' && titles[0]) { titles[0].classList.add('open'); openTitle = titles[0]; titles[0].focus(); }
  }

  // ---------------------------------------------------------------- the fault panel

  // A failed mode reports here before the Studio falls back to its workspace (D-192 item 5):
  // a bordered panel across the top of the screen that waits for a click, Return, or Escape.
  // The border blinks unless the reader asked for reduced motion.
  function fault(lines) {
    return new Promise((resolve) => {
      const panel = document.createElement('div');
      panel.className = 'fault';
      panel.setAttribute('role', 'alert');
      panel.tabIndex = 0;
      for (const line of lines) {
        const row = document.createElement('div');
        row.className = 'line';
        row.appendChild(label(line));
        panel.appendChild(row);
      }
      const done = () => { panel.remove(); resolve(); };
      panel.addEventListener('click', done);
      panel.addEventListener('keydown', (e) => { if (['Enter', 'Escape', ' '].includes(e.key)) { e.preventDefault(); done(); } });
      root.appendChild(panel);
      panel.focus();
    });
  }

  const desk = {
    label, setLabel, wrapText, button, gadget, propGadget, requester, fault, px,
    screen: (title) => new Screen(title),
    window: (screen, opts) => new Win(screen, opts),
    get activeWindow() { return activeWin; },
    get menuOpen() { return Boolean(menuState); },
    log,
    // Set by the app: where a menu pick goes, how a key is named, what a handler error does.
    pickMenu: () => {},
    keyName: (item) => item.key,
    onHandlerError: (err) => console.error(err),
    advance: ADVANCE,
    glyphHeight: GLYPH_H,
  };
  return desk;
}
