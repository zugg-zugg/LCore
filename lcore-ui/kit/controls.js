// LCore UI controls: the window engine and form controls for LCore overlays (RPChat first).
// Loaded after the kit: nui://lcore-ui/kit/lcore.css, controls.css, lcore.js, controls.js.
// The look comes from controls.css, which reads only the --lc- tokens of kit/lcore.css,
// so the controls follow the player's light/dark theme like every other LCore page.
//
// window.LKit = { icon, numberField, dropdown, toggle, segmented, makeWindow, toast, dialog }
// Every control returns { el, set(value), get(), disable(on) }. Text given to the kit is
// always inserted with textContent, never as HTML.
'use strict';

(() => {
  const SVG = 'http://www.w3.org/2000/svg';

  // Lucide-style icons (24x24 grid, 1.75 stroke). Path data only: no user text ever goes here.
  const ICONS = {
    search: '<circle cx="11" cy="11" r="7"/><path d="m21 21-4.3-4.3"/>',
    lock: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
    unlock: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 7.6-1.7"/>',
    sliders: '<path d="M20 7h-9M14 17H5"/><circle cx="17" cy="17" r="3"/><circle cx="7" cy="7" r="3"/>',
    x: '<path d="M18 6 6 18M6 6l12 12"/>',
    send: '<path d="m22 2-7 20-4-9-9-4Z"/><path d="M22 2 11 13"/>',
    reply: '<path d="m9 17-5-5 5-5"/><path d="M20 18v-2a4 4 0 0 0-4-4H4"/>',
    thread: '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>',
    star: '<path d="m12 3 2.8 5.7 6.2.9-4.5 4.4 1 6.2L12 17.3 6.5 20.2l1-6.2L3 9.6l6.2-.9z"/>',
    copy: '<rect x="8" y="8" width="13" height="13" rx="2"/><path d="M4 16V5a2 2 0 0 1 2-2h11"/>',
    down: '<path d="m6 9 6 6 6-6"/>',
    up: '<path d="m6 15 6-6 6 6"/>',
    check: '<path d="M20 6 9 17l-5-5"/>',
    move: '<path d="M12 2v20M2 12h20M5 9l-3 3 3 3M19 9l3 3-3 3M9 5l3-3 3 3M9 19l3 3 3-3"/>',
    arrowDown: '<path d="M12 5v14M19 12l-7 7-7-7"/>',
    trash: '<path d="M3 6h18M8 6V4h8v2M19 6l-1 14H6L5 6"/>',
    terminal: '<path d="m4 17 6-6-6-6M12 19h8"/>',
    log: '<path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z"/><path d="M14 3v6h6M8 13h8M8 17h5"/>',
    general: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
    message: '<path d="M7.9 20A9 9 0 1 0 4 16.1L2 22z"/>',
    palette: '<circle cx="13.5" cy="6.5" r="1"/><circle cx="17.5" cy="10.5" r="1"/><circle cx="8.5" cy="7.5" r="1"/><circle cx="6.5" cy="12.5" r="1"/><path d="M12 2a10 10 0 0 0 0 20c.9 0 1.7-.8 1.7-1.7 0-.4-.2-.8-.4-1.1-.3-.3-.4-.7-.4-1.1a1.7 1.7 0 0 1 1.7-1.7h2A5.6 5.6 0 0 0 22 10.8C22 6 17.5 2 12 2z"/>',
    layout: '<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M3 9h18M9 21V9"/>',
    access: '<circle cx="12" cy="4.5" r="1.5"/><path d="M5 8.5l7 1.5 7-1.5M12 10v4M9 21l3-7 3 7"/>',
    shield: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>',
    info: '<circle cx="12" cy="12" r="10"/><path d="M12 16v-4M12 8h.01"/>',
    keyboard: '<rect x="2" y="6" width="20" height="12" rx="2"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10"/>',
    grip: '<path d="M9 3 3 9M9 6 6 9"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    tabs: '<path d="M3 8V5a2 2 0 0 1 2-2h5l2 5h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M3 8h9"/>',
  };

  function icon(name, size) {
    const s = document.createElementNS(SVG, 'svg');
    s.setAttribute('viewBox', name === 'grip' ? '0 0 10 10' : '0 0 24 24');
    s.setAttribute('aria-hidden', 'true');
    s.setAttribute('class', 'k-i');
    if (size) { s.style.width = `${size}px`; s.style.height = `${size}px`; }
    s.innerHTML = ICONS[name] || '';
    return s;
  }

  const make = (tag, cls, text) => {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  };

  // Numeric input --------------------------------------------------------------------------
  //
  // opts: { value, min, max, step = 1, decimals = 0, unit, label, onInput(v), onChange(v) }
  // onInput fires on every valid value (live preview); onChange when it is committed
  // (Enter, a step, or leaving the field).
  function numberField(opts) {
    const o = Object.assign({ step: 1, decimals: 0 }, opts);
    const el = make('span', 'k-num');
    const input = make('input');
    input.type = 'text';
    input.inputMode = 'decimal';
    input.autocomplete = 'off';
    input.spellcheck = false;
    if (o.label) input.setAttribute('aria-label', o.label);
    input.setAttribute('role', 'spinbutton');
    input.setAttribute('aria-valuemin', String(o.min));
    input.setAttribute('aria-valuemax', String(o.max));
    el.appendChild(input);
    if (o.unit) el.appendChild(make('span', 'k-unit', o.unit));
    const steps = make('span', 'k-steps');
    const up = make('button');
    const dn = make('button');
    up.type = dn.type = 'button';
    up.tabIndex = dn.tabIndex = -1;
    up.setAttribute('aria-label', 'Increase');
    dn.setAttribute('aria-label', 'Decrease');
    up.appendChild(icon('up'));
    dn.appendChild(icon('down'));
    steps.append(up, dn);
    el.appendChild(steps);

    let value = o.value;
    const fmt = (v) => Number(v).toFixed(o.decimals);
    const clamp = (v) => Math.min(o.max, Math.max(o.min, v));
    const round = (v) => Number(Number(v).toFixed(o.decimals));
    const show = () => { input.value = fmt(value); input.setAttribute('aria-valuenow', String(value)); };
    const parse = () => {
      const t = input.value.trim().replace(',', '.');
      if (!/^-?\d*\.?\d+$|^-?\d+\.?$/.test(t)) return NaN;
      return Number(t);
    };
    const markInvalid = (bad) => {
      el.classList.toggle('invalid', bad);
      input.setAttribute('aria-invalid', String(bad));
      el.title = bad ? `Allowed ${fmt(o.min)}–${fmt(o.max)}${o.unit ? ` ${o.unit}` : ''}` : '';
    };
    const commit = (v) => {
      value = round(clamp(v));
      show();
      markInvalid(false);
      if (o.onInput) o.onInput(value);
      if (o.onChange) o.onChange(value);
    };
    const stepBy = (n) => {
      const cur = parse();
      commit((Number.isFinite(cur) ? cur : value) + n * o.step);
    };

    input.addEventListener('input', () => {
      const v = parse();
      const ok = Number.isFinite(v) && v >= o.min && v <= o.max;
      markInvalid(!ok && input.value.trim() !== '');
      if (ok) { value = round(v); if (o.onInput) o.onInput(value); }
    });
    input.addEventListener('keydown', (e) => {
      const big = e.shiftKey ? 10 : 1;
      if (e.key === 'ArrowUp') { e.preventDefault(); stepBy(big); }
      else if (e.key === 'ArrowDown') { e.preventDefault(); stepBy(-big); }
      else if (e.key === 'PageUp') { e.preventDefault(); stepBy(10); }
      else if (e.key === 'PageDown') { e.preventDefault(); stepBy(-10); }
      else if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        const v = parse();
        commit(Number.isFinite(v) ? v : value);
        input.select();
      } else if (e.key === 'Escape' && el.classList.contains('invalid')) {
        e.preventDefault();
        e.stopPropagation();
        show();
        markInvalid(false);
      }
    });
    input.addEventListener('focus', () => setTimeout(() => input.select(), 0));
    input.addEventListener('blur', () => {
      const v = parse();
      commit(Number.isFinite(v) ? v : value);
    });
    for (const [b, n] of [[up, 1], [dn, -1]]) {
      b.addEventListener('pointerdown', (e) => { e.preventDefault(); stepBy(e.shiftKey ? n * 10 : n); });
    }
    show();
    return {
      el,
      input,
      get: () => value,
      set: (v) => { value = round(clamp(Number(v))); if (document.activeElement !== input) show(); },
      disable: (on) => { input.disabled = !!on; el.classList.toggle('disabled', !!on); },
    };
  }

  // Dropdown -------------------------------------------------------------------------------
  //
  // opts: { items: [{ value, label, swatch?, hint?, chip? }], value, label, onChange(v), width,
  //         render?(item) -> node for the button }
  let openMenu = null;

  function closeMenu(focusButton) {
    if (!openMenu) return;
    const m = openMenu;
    openMenu = null;
    m.menu.remove();
    m.button.setAttribute('aria-expanded', 'false');
    document.removeEventListener('pointerdown', m.outside, true);
    window.removeEventListener('blur', m.blur);
    if (focusButton) m.button.focus();
  }

  function dropdown(opts) {
    const o = Object.assign({ items: [] }, opts);
    const button = make('button', 'k-dd');
    button.type = 'button';
    button.setAttribute('aria-haspopup', 'listbox');
    button.setAttribute('aria-expanded', 'false');
    if (o.width) button.style.width = typeof o.width === 'number' ? `${o.width}px` : o.width;
    const lab = make('span', 'k-dd-label');
    button.append(lab, icon('down'));
    let value = o.value;
    let items = o.items;

    const itemNode = (it, inButton) => {
      const frag = document.createDocumentFragment();
      if (it.swatch) {
        const sw = make('span', 'k-swatch');
        sw.style.background = it.swatch;
        frag.appendChild(sw);
      }
      if (it.chip) {
        const c = make('span', 'k-chip', it.chip);
        if (it.chipColor) c.style.setProperty('--chip', it.chipColor);
        frag.appendChild(c);
      }
      frag.appendChild(document.createTextNode(it.label));
      if (it.hint && !inButton) frag.appendChild(make('span', 'k-opt-hint', it.hint));
      return frag;
    };
    const paint = () => {
      const it = items.find((x) => x.value === value) || items[0];
      lab.textContent = '';
      if (it) lab.appendChild(o.render ? o.render(it) : itemNode(it, true));
      button.setAttribute('aria-label', `${o.label || 'Choose'}: ${it ? it.label : ''}`);
    };

    const choose = (v) => {
      closeMenu(true);
      if (v === value) return;
      value = v;
      paint();
      if (o.onChange) o.onChange(v);
    };

    const open = () => {
      if (openMenu && openMenu.button === button) { closeMenu(true); return; }
      closeMenu(false);
      const menu = make('div', 'k-menu k-scroll');
      menu.setAttribute('role', 'listbox');
      if (o.label) menu.setAttribute('aria-label', o.label);
      const opts = items.map((it) => {
        const b = make('button', 'k-opt');
        b.type = 'button';
        b.setAttribute('role', 'option');
        b.setAttribute('aria-selected', String(it.value === value));
        b.appendChild(itemNode(it, false));
        b.appendChild(icon('check', 13)).classList.add('k-check');
        b.addEventListener('click', () => choose(it.value));
        menu.appendChild(b);
        return b;
      });
      document.body.appendChild(menu);
      // Below the button, or above when there is no room (the chat sits at the bottom).
      const r = button.getBoundingClientRect();
      menu.style.minWidth = `${Math.max(r.width, 160)}px`;
      const h = Math.min(menu.scrollHeight, 280);
      const below = window.innerHeight - r.bottom - 8;
      const top = below >= h || below >= r.top ? r.bottom + 4 : r.top - 4 - h;
      menu.style.top = `${Math.max(4, top)}px`;
      const left = Math.min(r.left, window.innerWidth - menu.offsetWidth - 4);
      menu.style.left = `${Math.max(4, left)}px`;
      button.setAttribute('aria-expanded', 'true');
      const outside = (e) => { if (!menu.contains(e.target) && !button.contains(e.target)) closeMenu(false); };
      const blur = () => closeMenu(false);
      document.addEventListener('pointerdown', outside, true);
      window.addEventListener('blur', blur);
      openMenu = { menu, button, outside, blur };
      menu.addEventListener('keydown', (e) => {
        const i = opts.indexOf(document.activeElement);
        const go = (n) => { e.preventDefault(); opts[(n + opts.length) % opts.length].focus(); };
        if (e.key === 'ArrowDown') go(i + 1);
        else if (e.key === 'ArrowUp') go(i - 1);
        else if (e.key === 'Home') go(0);
        else if (e.key === 'End') go(opts.length - 1);
        else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeMenu(true); }
        else if (e.key === 'Tab') { e.preventDefault(); closeMenu(true); }
        else if (e.key.length === 1 && /\S/.test(e.key)) {
          const k = e.key.toLowerCase();
          const j = items.findIndex((it, n) => n > i && it.label.toLowerCase().startsWith(k));
          const at = j >= 0 ? j : items.findIndex((it) => it.label.toLowerCase().startsWith(k));
          if (at >= 0) go(at);
        }
        // Enter and Space press the focused option button; keep them from the page.
        if (e.key === 'Enter' || e.key === ' ') e.stopPropagation();
      });
      const sel = Math.max(0, items.findIndex((it) => it.value === value));
      if (opts[sel]) { opts[sel].focus(); opts[sel].scrollIntoView({ block: 'nearest' }); }
    };

    button.addEventListener('click', open);
    button.addEventListener('keydown', (e) => {
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); open(); }
    });
    paint();
    return {
      el: button,
      get: () => value,
      set: (v) => { value = v; paint(); },
      setItems: (list) => { items = list; paint(); },
      open,
      disable: (on) => { button.disabled = !!on; },
    };
  }

  // Toggle switch and segmented control ------------------------------------------------------

  function toggle(opts) {
    const b = make('button', 'k-switch');
    b.type = 'button';
    b.setAttribute('role', 'switch');
    if (opts.label) b.setAttribute('aria-label', opts.label);
    let value = !!opts.value;
    const paint = () => b.setAttribute('aria-checked', String(value));
    b.addEventListener('click', () => { value = !value; paint(); if (opts.onChange) opts.onChange(value); });
    paint();
    return { el: b, get: () => value, set: (v) => { value = !!v; paint(); }, disable: (on) => { b.disabled = !!on; } };
  }

  function segmented(opts) {
    const box = make('span', 'k-seg');
    box.setAttribute('role', 'radiogroup');
    if (opts.label) box.setAttribute('aria-label', opts.label);
    if (opts.width) box.style.width = `${opts.width}px`;
    let value = opts.value;
    const buttons = opts.items.map((it) => {
      const b = make('button', '', it.label);
      b.type = 'button';
      b.setAttribute('role', 'radio');
      b.addEventListener('click', () => { value = it.value; paint(); if (opts.onChange) opts.onChange(value); });
      box.appendChild(b);
      return [b, it.value];
    });
    const paint = () => { for (const [b, v] of buttons) b.setAttribute('aria-checked', String(v === value)); };
    box.addEventListener('keydown', (e) => {
      if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
      e.preventDefault();
      const i = buttons.findIndex(([, v]) => v === value);
      const n = buttons[(i + (e.key === 'ArrowRight' ? 1 : buttons.length - 1)) % buttons.length];
      n[0].click();
      n[0].focus();
    });
    paint();
    return {
      el: box,
      get: () => value,
      set: (v) => { value = v; paint(); },
      disable: (on) => { box.classList.toggle('disabled', !!on); for (const [b] of buttons) b.disabled = !!on; },
    };
  }

  // Window engine ---------------------------------------------------------------------------
  //
  // makeWindow(win, opts) moves a window by `handle` and resizes it by its edges and corners.
  // opts: {
  //   handle,            element that moves the window
  //   rect(),            the window's stored { x, y, width, height } (changed in place)
  //   apply(),           draw the stored rect (left/top/width/height)
  //   min: { w, h },     smallest size
  //   canDrag(),         false: neither move nor resize (locked)
  //   snap(r, mode, end) optional: adjust the rect (edge magnet while moving; grid at the end)
  //   onChange(r, end)   optional: after each move, and once with end = true
  // }
  //
  // How it keeps up with the mouse: from the press on, a full-screen layer (.k-shield) takes
  // every mouse event, and the moves are read on window, not on the handle. So the window
  // follows however far the cursor runs ahead of it, and nothing under the cursor reacts.
  // Each move is applied at once: it only writes the window's position and size, and nothing
  // reads layout back, so the browser draws it with the next frame. (Waiting for
  // requestAnimationFrame would stall where the page is drawn off screen and its frames are
  // throttled, as in a game overlay.) The drag ends on release, on a second click (if the
  // release went missing), on Esc (which puts the window back) or when the page loses focus.
  const EDGES = ['n', 's', 'e', 'w', 'ne', 'nw', 'se', 'sw'];
  const CURSORS = { move: 'move', n: 'ns-resize', s: 'ns-resize', e: 'ew-resize', w: 'ew-resize', ne: 'nesw-resize', sw: 'nesw-resize', nw: 'nwse-resize', se: 'nwse-resize' };
  let topZ = 100;

  function fitRect(r0, mode, dx, dy, min, vw, vh) {
    const r = { ...r0 };
    if (mode === 'move') {
      r.x = Math.min(Math.max(0, r0.x + dx), Math.max(0, vw - r0.width));
      r.y = Math.min(Math.max(0, r0.y + dy), Math.max(0, vh - r0.height));
      return r;
    }
    const left = r0.x, top = r0.y, right = r0.x + r0.width, bottom = r0.y + r0.height;
    let l = left, t = top, rt = right, b = bottom;
    // Each moving edge stays inside the screen and keeps the minimum size to the other edge.
    if (mode.includes('w')) l = Math.min(Math.max(0, left + dx), right - min.w);
    if (mode.includes('e')) rt = Math.max(Math.min(vw, right + dx), left + min.w);
    if (mode.includes('n')) t = Math.min(Math.max(0, top + dy), bottom - min.h);
    if (mode.includes('s')) b = Math.max(Math.min(vh, bottom + dy), top + min.h);
    r.x = l; r.y = t; r.width = rt - l; r.height = b - t;
    return r;
  }

  function makeWindow(win, opts) {
    const o = Object.assign({ min: { w: 300, h: 180 }, canDrag: () => true }, opts);
    for (const edge of EDGES) {
      const h = make('div', 'k-rz');
      h.dataset.edge = edge;
      win.appendChild(h);
      h.addEventListener('pointerdown', (e) => start(e, edge));
    }
    if (o.handle) o.handle.addEventListener('pointerdown', (e) => {
      if (e.target.closest('button, input, select, textarea, a, [data-nodrag]')) return;
      start(e, 'move');
    });
    win.addEventListener('pointerdown', () => raise(), true);

    let d = null;   // the drag in progress

    function raise() { win.style.zIndex = String(++topZ); }

    function start(e, mode) {
      if (e.button !== 0 || d || !o.canDrag()) return;
      e.preventDefault();
      e.stopPropagation();
      raise();
      const shield = make('div', 'k-shield');
      shield.style.cursor = CURSORS[mode];
      document.body.appendChild(shield);
      document.body.classList.add('k-dragging');
      win.classList.add('k-active-drag');
      d = { mode, x0: e.clientX, y0: e.clientY, x: e.clientX, y: e.clientY, r0: { ...o.rect() }, shield, armed: false };
      try { shield.setPointerCapture(e.pointerId); } catch (err) { /* the window listeners carry on */ }
      window.addEventListener('pointermove', onMove, true);
      window.addEventListener('mousemove', onMove, true);
      window.addEventListener('pointerup', onUp, true);
      window.addEventListener('mouseup', onUp, true);
      window.addEventListener('pointercancel', onUp, true);
      window.addEventListener('blur', onBlur);
      window.addEventListener('keydown', onKey, true);
      // A press on the shield ends the drag: the fallback for a release that never came.
      shield.addEventListener('pointerdown', (ev) => { ev.preventDefault(); if (d && d.armed) finish(false); });
      setTimeout(() => { if (d) d.armed = true; }, 0);
    }

    function compute() {
      let r = fitRect(d.r0, d.mode, d.x - d.x0, d.y - d.y0, o.min, window.innerWidth, window.innerHeight);
      if (o.snap) r = o.snap(r, d.mode, false) || r;
      return r;
    }

    function onMove(e) {
      if (!d) return;
      // pointermove and mousemove both arrive for one move: apply it once.
      if (e.clientX === d.x && e.clientY === d.y) return;
      d.x = e.clientX;
      d.y = e.clientY;
      Object.assign(o.rect(), compute());
      o.apply();
      if (o.onChange) o.onChange(o.rect(), false);
    }

    function onUp(e) {
      if (!d) return;
      if (e.type === 'pointerup' || e.type === 'mouseup') { d.x = e.clientX; d.y = e.clientY; }
      finish(false);
    }

    function onBlur() { if (d) finish(false); }

    function onKey(e) {
      if (!d || e.key !== 'Escape') return;
      e.preventDefault();
      e.stopPropagation();
      finish(true);
    }

    function finish(cancel) {
      const drag = d;
      d = null;
      window.removeEventListener('pointermove', onMove, true);
      window.removeEventListener('mousemove', onMove, true);
      window.removeEventListener('pointerup', onUp, true);
      window.removeEventListener('mouseup', onUp, true);
      window.removeEventListener('pointercancel', onUp, true);
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('keydown', onKey, true);
      drag.shield.remove();
      document.body.classList.remove('k-dragging');
      win.classList.remove('k-active-drag');
      let r;
      if (cancel) {
        r = drag.r0;
      } else {
        d = drag;
        r = compute();
        d = null;
        if (o.snap) r = o.snap(r, drag.mode, true) || r;
      }
      Object.assign(o.rect(), r);
      o.apply();
      if (o.onChange) o.onChange(o.rect(), true);
    }

    return { raise, dragging: () => !!d };
  }

  // Toast and dialog ---------------------------------------------------------------------------

  let toastEl = null;
  let toastTimer = null;
  function toast(text, tone) {
    if (!toastEl) {
      toastEl = make('div', 'k-toast hidden');
      toastEl.setAttribute('role', 'status');
      toastEl.append(make('span', 'k-dot'), make('span'));
      document.body.appendChild(toastEl);
    }
    toastEl.firstChild.className = `k-dot${tone ? ` ${tone}` : ''}`;
    toastEl.lastChild.textContent = text;
    toastEl.classList.remove('hidden');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toastEl.classList.add('hidden'), 2800);
  }

  // dialog({ title, text, body?: node, actions: [{ label, kind, onClick }] }) -> { close() }
  // Esc or a click outside closes it.
  function dialog(opts) {
    const scrim = make('div', 'k-scrim');
    const box = make('div', 'k-dialog');
    box.setAttribute('role', 'dialog');
    box.setAttribute('aria-modal', 'true');
    box.setAttribute('aria-label', opts.title);
    box.appendChild(make('h3', '', opts.title));
    if (opts.text) box.appendChild(make('p', '', opts.text));
    if (opts.body) box.appendChild(opts.body);
    const row = make('div', 'k-actions');
    const close = () => { scrim.remove(); if (opts.onClose) opts.onClose(); };
    let first = null;
    for (const a of opts.actions || []) {
      const b = make('button', `k-btn${a.kind ? ` ${a.kind}` : ''}`, a.label);
      b.type = 'button';
      b.addEventListener('click', () => { close(); if (a.onClick) a.onClick(); });
      row.appendChild(b);
      if (!first || a.focus) first = b;
    }
    box.appendChild(row);
    scrim.appendChild(box);
    scrim.addEventListener('pointerdown', (e) => { if (e.target === scrim) close(); });
    scrim.addEventListener('keydown', (e) => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); } });
    document.body.appendChild(scrim);
    if (first) first.focus();
    return { close, el: box };
  }

  window.LKit = { icon, numberField, dropdown, closeMenu: () => closeMenu(false), toggle, segmented, makeWindow, fitRect, toast, dialog };
})();
