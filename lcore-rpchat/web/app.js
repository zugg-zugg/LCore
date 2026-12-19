// LCore RPChat: chat window.
// Security: every piece of message text is inserted with textContent, never as HTML.
// Opened in a normal browser (no GetParentResourceName), the page runs on demo data so
// it can be styled without the game.
// The look, the light/dark theme and the window controls come from lcore-ui's kit
// (nui://lcore-ui/kit/: lcore.css, controls.css, lcore.js, controls.js = window.LKit).
'use strict';

(() => {
  const K = window.LKit;
  const VERSION = '1.4.0';
  const IN_GAME = typeof GetParentResourceName === 'function';
  const RES = IN_GAME ? GetParentResourceName() : 'lcore-rpchat';
  const $ = (id) => document.getElementById(id);
  const root = document.documentElement;
  const make = (tag, cls, text) => {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  };

  for (const n of document.querySelectorAll('[data-icon]')) n.appendChild(K.icon(n.dataset.icon));

  const el = {
    chat: $('chat'), head: $('chatHead'), log: $('log'), newPill: $('newPill'), presence: $('presence'),
    headChannel: $('headChannel'), headMeta: $('headMeta'), sizeOut: $('sizeOut'), tabStrip: $('tabStrip'),
    threadBar: $('threadBar'), threadText: $('threadText'), replyBar: $('replyBar'),
    replyName: $('replyName'), replyText: $('replyText'),
    queue: $('queue'), channelSlot: $('channelSlot'), input: $('input'), counter: $('counter'),
    settings: $('settings'), sNav: $('sNav'), sMain: $('sMain'), sPreview: $('sPreview'), previewChat: $('previewChat'),
    helpwin: $('helpwin'), hSearch: $('hSearch'), hList: $('hList'),
    logwin: $('logwin'), lSearch: $('lSearch'), lStarred: $('lStarred'), lSource: $('lSource'),
    lResults: $('lResults'), lCount: $('lCount'),
  };

  // State -------------------------------------------------------------------------------

  const S = {
    cfg: null,
    settings: null,
    messages: [],          // newest last, capped at ui.maxScrollback
    byServerId: new Map(), // server id -> message (this session only, for replies)
    bookmarks: [],
    open: false,
    myId: null,
    session: Date.now().toString(36),
    seq: 0,
    channel: null,         // the channel the input sends to
    thread: null,          // conversation shown in the chat window, or null for all
    logRecords: [],        // what the chat log window searches (see openLog)
    logFilters: { text: '', ch: '', speaker: '', starred: false },
    lastResults: [],
    helpEntries: [],
    replyTo: null,
    queue: [],
    inputHistory: [],
    historyPos: -1,
    typing: false,
    typingOffTimer: null,
    pendingLog: [],        // records not yet written to the local log
    typingOthers: new Map(), // sid -> { name, at }
    afkNearby: [],
    selfAfk: false,
    frequency: null,
    unseen: 0,
    unread: {},            // tab id -> messages that arrived for it while another tab was open
    canRebind: true,
    key: 'T',
    listeningKey: false,
    section: 'general',    // settings section shown
  };

  function post(name, data) {
    if (!IN_GAME) return Promise.resolve({ ok: true, mock: true });
    return fetch(`https://${RES}/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=UTF-8' },
      body: JSON.stringify(data || {}),
    }).then((r) => r.json()).catch(() => ({ ok: false }));
  }

  const toast = (text, tone) => K.toast(text, tone);

  // Settings ---------------------------------------------------------------------------------
  //
  // Version 3 settings came with the LCore kit look (Dashing's glass, light and dark). Older
  // saved settings keep the player's choices that still mean the same (timestamps, log, speech,
  // window place...); their old colours, theme and opacities are dropped so everyone starts
  // from the new look.

  const SETTINGS_V = 3;
  const CUSTOM_KEYS = ['theme', 'font', 'accent', 'surfaceAlpha', 'inputAlpha', 'shadow', 'speakerColors',
    'tintText', 'channelColors', 'snapEdges', 'snapGrid', 'window', 'locked', 'logWindow', 'helpWindow', 'settingsWindow'];
  const FLOAT_KEYS = ['logWindow', 'helpWindow', 'settingsWindow'];
  const OLD_DROPPED = ['theme', 'font', 'accent', 'surfaceAlpha', 'inputAlpha', 'shadow', 'channelColors', 'speakerColors', 'snapGrid'];

  // '' is the theme's own accent (pink, darker on light glass).
  const ACCENTS = [
    ['', 'Theme pink'], ['#8FD3FF', 'Sky blue'], ['#B9A4FF', 'Lavender'], ['#7FE0B5', 'Mint'],
    ['#FFB37E', 'Sunset'], ['#FFD49A', 'Gold'], ['#F6F3FF', 'White'],
  ];
  // Speaker names: one of ten colours per speaker. style.css gives each (--nc-0 .. --nc-9) a
  // value for dark and for light glass.
  const NAME_COLORS = 10;

  function defaults(ui) {
    const t = ui.themes[ui.defaultTheme] || Object.values(ui.themes)[0] || {};
    return {
      v: SETTINGS_V,
      theme: ui.defaultTheme,
      font: ui.font,
      accent: isHex(t.accent) ? t.accent : '',
      surfaceAlpha: num(t.surfaceAlpha, 0.62),
      inputAlpha: num(t.inputAlpha, 0.4),
      shadow: !!t.textOutline,
      fontSize: num(ui.fontSize, 13.5),
      density: ui.density === 'compact' ? 'compact' : 'comfort',
      channelLabels: true,
      speakerColors: true,
      tintText: false,
      channelColors: {},
      hiddenChannels: {},
      tabs: serverTabs(ui),
      activeTab: 'all',
      timestamps: !!ui.timestamps.enabled,
      timeFormat: ui.timestamps.format,
      closeFadeMs: num(ui.closeFadeMs, 300),
      contrast: false,
      tts: false, ttsRate: 1, ttsVoice: '', ttsChannels: {},
      shareTyping: true,
      localLog: !!(ui.localLog && ui.localLog.allowed && ui.localLog.defaultOn),
      locked: ui.startLocked !== false,
      snapEdges: true, snapGrid: false,
      window: { x: ui.window.x, y: ui.window.y, width: ui.window.width, height: ui.window.height },
      logWindow: null,      // null: centred until the player moves it
      helpWindow: null,
      settingsWindow: null,
    };
  }

  function num(v, d) { return typeof v === 'number' && Number.isFinite(v) ? v : d; }
  const isHex = (s) => typeof s === 'string' && /^#[0-9a-fA-F]{6}$/.test(s);
  const clampN = (v, lo, hi, d) => Math.min(hi, Math.max(lo, num(v, d)));

  // Tabs ------------------------------------------------------------------------------------
  // A tab is { id, name, channels: { [channelId]: true }, send: channelId or '' }. "All" is
  // not stored: it is always first and shows every channel not hidden in Messages.

  const ALL_TAB = 'all';
  const TAB_NAME_MAX = 20;
  const tabsAllowed = (ui) => !ui.tabs || ui.tabs.enabled !== false;
  const tabsMax = (ui) => Math.max(0, Math.min(12, num(ui.tabs && ui.tabs.max, 6)));

  // Keeps only well-formed tabs, known channels and a sendable `send`.
  function cleanTabs(list, ui) {
    if (!tabsAllowed(ui)) return [];
    const known = new Set(S.cfg.channels.map((c) => c.id));
    const sendable = new Set(S.cfg.channels.filter((c) => c.selectable).map((c) => c.id));
    const out = [];
    const ids = new Set([ALL_TAB]);
    for (const t of Array.isArray(list) ? list : (list && typeof list === 'object' ? Object.values(list) : [])) {
      if (!t || typeof t !== 'object' || out.length >= tabsMax(ui)) continue;
      const name = String(t.name || '').trim().slice(0, TAB_NAME_MAX);
      if (!name) continue;
      let id = typeof t.id === 'string' && /^[\w-]{1,24}$/.test(t.id) ? t.id : `t${out.length + 1}`;
      while (ids.has(id)) id += 'x';
      ids.add(id);
      const channels = {};
      const raw = t.channels;
      const listed = Array.isArray(raw) ? raw : (raw && typeof raw === 'object'
        ? Object.keys(raw).filter((k) => raw[k] === true || typeof raw[k] === 'string') .map((k) => (raw[k] === true ? k : raw[k])) : []);
      for (const c of listed) if (known.has(String(c))) channels[String(c)] = true;
      const send = sendable.has(String(t.send || '')) ? String(t.send) : '';
      out.push({ id, name, channels, send });
    }
    return out;
  }

  // The server's starting tabs (ui.tabs.defaults), with ids of their own.
  function serverTabs(ui) {
    const raw = ui.tabs && ui.tabs.defaults;
    const list = Array.isArray(raw) ? raw : (raw && typeof raw === 'object' ? Object.values(raw) : []);
    return cleanTabs(list.map((t, i) => Object.assign({}, t, { id: `s${i + 1}` })), ui);
  }

  // Saved settings are merged key by key and type-checked; anything odd falls back.
  function mergeSettings(def, saved, allowCustom) {
    const out = JSON.parse(JSON.stringify(def));
    if (!saved || typeof saved !== 'object') return out;
    const old = saved.v !== SETTINGS_V;
    if (old && typeof saved.fontScale === 'number') saved = Object.assign({}, saved, { fontSize: Math.round(13.5 * saved.fontScale * 2) / 2 });
    for (const k of Object.keys(def)) {
      if (k === 'v') continue;
      if (!allowCustom && CUSTOM_KEYS.includes(k)) continue;
      if (old && OLD_DROPPED.includes(k)) continue;
      const v = saved[k];
      if (v === undefined || v === null) continue;
      if (k === 'window') {
        if (typeof v === 'object') for (const w of ['x', 'y', 'width', 'height']) out.window[w] = num(v[w], out.window[w]);
      } else if (FLOAT_KEYS.includes(k)) {
        if (typeof v === 'object' && ['x', 'y', 'width', 'height'].every((w) => Number.isFinite(v[w]))) {
          out[k] = { x: v.x, y: v.y, width: v.width, height: v.height };
        }
      } else if (k === 'tabs') {
        out.tabs = cleanTabs(v, S.cfg.ui);
      } else if (k === 'channelColors' || k === 'ttsChannels' || k === 'hiddenChannels') {
        if (typeof v === 'object') for (const [ck, cv] of Object.entries(v)) {
          if (k === 'channelColors' ? isHex(cv) : typeof cv === 'boolean') out[k][ck] = cv;
        }
      } else if (typeof v === typeof def[k] || def[k] === null) {
        out[k] = v;
      }
    }
    if (!tabsAllowed(S.cfg.ui)) out.tabs = [];
    if (typeof out.activeTab !== 'string' || !out.tabs.some((t) => t.id === out.activeTab)) out.activeTab = ALL_TAB;
    if (!S.cfg.ui.themes[out.theme]) out.theme = def.theme;
    if (out.accent !== '' && !isHex(out.accent)) out.accent = def.accent;
    out.surfaceAlpha = clampN(out.surfaceAlpha, 0, 1, def.surfaceAlpha);
    out.inputAlpha = clampN(out.inputAlpha, 0, 1, def.inputAlpha);
    out.fontSize = clampN(out.fontSize, 10, 24, 13.5);
    out.closeFadeMs = clampN(out.closeFadeMs, 0, 2000, 300);
    out.ttsRate = clampN(out.ttsRate, 0.5, 2, 1);
    if (out.density !== 'compact') out.density = 'comfort';
    if (!S.cfg.ui.fonts.includes(out.font)) out.font = def.font;
    if (!logAllowed()) out.localLog = false;
    if (!S.cfg.ui.allowCustomization) out.locked = true;
    out.v = SETTINGS_V;
    return out;
  }

  let saveTimer = null;
  function saveSettings() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => post('saveSettings', { settings: S.settings }), 400);
  }

  function applySettings() {
    const s = S.settings;
    const set = (k, v) => root.style.setProperty(k, v);
    // Colours come from the kit's light/dark tokens; the player sets the glass and input
    // opacity (--sa, --ia), the font and, if they like, an accent of their own.
    set('--font', `'${s.font}', 'Inter', 'Segoe UI', system-ui, sans-serif`);
    set('--fs', `${s.fontSize}px`);
    set('--sa', String(s.surfaceAlpha));
    set('--ia', String(s.inputAlpha));
    if (s.accent) set('--accent', s.accent); else root.style.removeProperty('--accent');
    set('--fade', `${s.closeFadeMs}ms`);
    const b = document.body.classList;
    b.toggle('contrast', !!s.contrast);
    b.toggle('outline', !!s.shadow);
    b.toggle('compact', s.density === 'compact');
    b.toggle('no-chips', !s.channelLabels);
    b.toggle('tint', !!s.tintText);
    b.toggle('theme-clear', s.surfaceAlpha < 0.05);
    el.chat.classList.toggle('locked', !!s.locked);
    el.chat.classList.toggle('k-resizable', !s.locked && S.cfg.ui.allowCustomization);
    placeWindow();
  }

  function placeWindow() {
    const w = S.settings.window;
    const vw = window.innerWidth, vh = window.innerHeight;
    w.width = Math.round(Math.min(Math.max(300, w.width), vw));
    w.height = Math.round(Math.min(Math.max(180, w.height), vh));
    w.x = Math.round(Math.min(Math.max(0, w.x), Math.max(0, vw - w.width)));
    w.y = Math.round(Math.min(Math.max(0, w.y), Math.max(0, vh - w.height)));
    const st = el.chat.style;
    st.left = `${w.x}px`; st.top = `${w.y}px`; st.width = `${w.width}px`; st.height = `${w.height}px`;
    el.sizeOut.textContent = `${w.width} × ${w.height}`;
  }

  // Formatting ---------------------------------------------------------------------------------

  const pad = (n) => String(n).padStart(2, '0');
  function formatTime(tsSec, fmt) {
    const d = new Date(tsSec * 1000);
    const h = d.getHours();
    const h12 = h % 12 === 0 ? 12 : h % 12;
    return fmt.replace(/HH|H|hh|h|mm|ss|A/g, (t) => ({
      HH: pad(h), H: String(h), hh: pad(h12), h: String(h12),
      mm: pad(d.getMinutes()), ss: pad(d.getSeconds()), A: h < 12 ? 'AM' : 'PM',
    })[t]);
  }

  function plain(m) {
    return (m.prefix ? m.prefix + ' ' : '') + (m.segs || []).map((s) => s.v).join('');
  }

  function speakerColor(sid) {
    if (S.settings.contrast || sid === null || !Number.isFinite(sid)) return null;
    return `var(--nc-${Math.abs(Math.round(sid) * 7 + 3) % NAME_COLORS})`;
  }

  function chanDef(id) { return S.cfg.channels.find((c) => c.id === id); }
  function channelLabel(id) {
    if (id === 'system') return 'System';
    const c = chanDef(id);
    return c ? c.label : id;
  }
  function channelColor(id) {
    if (S.settings.channelColors[id]) return S.settings.channelColors[id];
    if (id === 'system') return S.cfg.ui.systemColor || null;
    const c = chanDef(id);
    return c && c.color ? c.color.slice(0, 7) : null;
  }

  // Messages ----------------------------------------------------------------------------------

  // Saved messages are kept as plain records, so lines from the chat log can be saved too.
  function starKey(r) { return `${r.ts}|${r.ch}|${r.text}`; }
  function isStarred(r) { const k = starKey(r); return S.bookmarks.some((b) => b.key === k); }
  // Message tools the server may switch off (config ui.features).
  function feature(name) { return !S.cfg || !S.cfg.ui.features || S.cfg.ui.features[name] !== false; }
  function logAllowed() { return !!(S.cfg && S.cfg.ui.localLog && S.cfg.ui.localLog.allowed); }

  // The plain record a message is logged, searched and saved as.
  function recordOf(m) {
    return { ts: m.ts, ch: m.ch, sid: m.sid, name: m.name || '', target: m.to ? `to:${m.to.name}` : '', text: plain(m) };
  }

  function normalise(p, fromHistory) {
    if (!p || typeof p !== 'object' || !Array.isArray(p.segs)) return null;
    return {
      key: p.key || (p.id > 0 ? `${S.session}:${p.id}` : `${S.session}:l${++S.seq}`),
      id: Number(p.id) || 0,
      ch: String(p.ch || 'system'),
      style: String(p.style || 'speech'),
      kind: p.kind ? String(p.kind) : '',
      color: isHex(p.color) || /^#[0-9a-fA-F]{8}$/.test(p.color || '') ? p.color : null,
      prefix: p.prefix ? String(p.prefix) : '',
      segs: p.segs.filter((s) => s && typeof s.v === 'string').map((s) => ({ t: String(s.t || 'text'), v: s.v })),
      ts: Number(p.ts) || Math.floor(Date.now() / 1000),
      sid: p.sid !== undefined && p.sid !== null ? Number(p.sid) : null,
      name: p.name ? String(p.name) : '',
      to: p.to && typeof p.to === 'object' ? { id: Number(p.to.id), name: String(p.to.name || '') } : null,
      reply: p.reply && typeof p.reply === 'object'
        ? { id: Number(p.reply.id), name: String(p.reply.name || ''), excerpt: String(p.reply.excerpt || '') } : null,
      thread: p.thread !== undefined && p.thread !== null ? Number(p.thread) : null,
      session: p.session || S.session,
      old: !!fromHistory,
    };
  }

  function addMessage(p, fromHistory) {
    const m = normalise(p, fromHistory);
    if (!m) return null;
    S.messages.push(m);
    if (m.id > 0 && m.session === S.session) S.byServerId.set(m.id, m);
    const max = S.cfg.ui.maxScrollback || 600;
    while (S.messages.length > max) {
      const old = S.messages.shift();
      if (old.id > 0 && S.byServerId.get(old.id) === old) S.byServerId.delete(old.id);
      const row = el.log.querySelector(`[data-key="${CSS.escape(old.key)}"]`);
      if (row) row.remove();
    }
    if (visible(m)) appendRow(m, !fromHistory);
    else if (!fromHistory) countUnread(m);
    if (!fromHistory) {
      if (S.settings.localLog && logAllowed()) S.pendingLog.push(recordOf(m));
      speak(m);
    }
    if (!el.settings.classList.contains('hidden')) renderPreview();
    return m;
  }

  // System lines (command answers, errors) show on every tab, so none goes unseen.
  const isSystem = (m) => m.ch === 'system' || m.style === 'system' || m.style === 'error';

  function tabById(id) { return S.settings.tabs.find((t) => t.id === id) || null; }

  function inTab(tab, m) {
    if (isSystem(m)) return true;
    if (!tab) return !S.settings.hiddenChannels[m.ch];   // All
    return !!tab.channels[m.ch];
  }

  // A conversation (thread view) shows all its lines whatever the tab; otherwise the open tab
  // decides.
  function visible(m) {
    if (S.thread !== null) return m.session === S.session && m.thread === S.thread;
    return inTab(tabById(S.settings.activeTab), m);
  }

  // Counts a new line for every other tab it belongs to, while it is not on screen.
  function countUnread(m) {
    if (isSystem(m) || !S.settings.tabs.length || visible(m)) return;
    let any = false;
    for (const t of [null, ...S.settings.tabs]) {
      const id = t ? t.id : ALL_TAB;
      if (id === S.settings.activeTab || !inTab(t, m)) continue;
      S.unread[id] = (S.unread[id] || 0) + 1;
      any = true;
    }
    if (any) renderTabs();
  }

  // The tab strip in the header: shown once the player has a tab besides All.
  function renderTabs() {
    const strip = el.tabStrip;
    const on = tabsAllowed(S.cfg.ui) && S.settings.tabs.length > 0;
    el.chat.classList.toggle('has-tabs', on);
    strip.textContent = '';
    if (!on) return;
    const all = [{ id: ALL_TAB, name: 'All' }, ...S.settings.tabs];
    all.forEach((t, i) => {
      const b = make('button', 'tab');
      b.type = 'button';
      b.setAttribute('role', 'tab');
      const active = t.id === S.settings.activeTab;
      b.setAttribute('aria-selected', active ? 'true' : 'false');
      b.tabIndex = active ? 0 : -1;
      b.title = i < 9 ? `${t.name} (Ctrl+${i + 1})` : t.name;
      b.appendChild(make('span', 'tab-name', t.name));
      const n = S.unread[t.id] || 0;
      if (n && !active) {
        const badge = make('span', 'tab-badge', n > 99 ? '99+' : String(n));
        badge.setAttribute('aria-label', `${n} unread`);
        b.appendChild(badge);
      }
      b.addEventListener('click', () => { selectTab(t.id); el.input.focus(); });
      strip.appendChild(b);
    });
    // Scroll the strip only: scrollIntoView would also scroll the page, which moves the
    // whole overlay.
    const cur = strip.querySelector('[aria-selected="true"]');
    if (cur) {
      if (cur.offsetLeft < strip.scrollLeft) strip.scrollLeft = cur.offsetLeft;
      else if (cur.offsetLeft + cur.offsetWidth > strip.scrollLeft + strip.clientWidth) strip.scrollLeft = cur.offsetLeft + cur.offsetWidth - strip.clientWidth;
    }
  }

  function selectTab(id) {
    if (id !== ALL_TAB && !tabById(id)) id = ALL_TAB;
    S.settings.activeTab = id;
    S.unread[id] = 0;
    const t = tabById(id);
    if (t && t.send && selectableChannels().some((c) => c.id === t.send)) setChannel(t.send);
    if (S.thread !== null) { S.thread = null; el.threadBar.classList.add('hidden'); }
    saveSettings();
    rerender();
    renderTabs();
  }

  function cycleTab(step) {
    const ids = [ALL_TAB, ...S.settings.tabs.map((t) => t.id)];
    if (ids.length < 2) return false;
    const i = Math.max(0, ids.indexOf(S.settings.activeTab));
    selectTab(ids[(i + step + ids.length) % ids.length]);
    return true;
  }

  // Styles drawn as "Name · time" then the words. Others (actions, scenes, system) keep the
  // server's own sentence, since their wording is the message.
  const STRUCTURED = new Set(['speech', 'whisper', 'low', 'shout', 'megaphone', 'ooc', 'private', 'radio', 'department']);

  // The channel label on a message. Local speech (the default channel) has none.
  function chipText(m) {
    if (m.ch === 'system') return m.kind === 'error' ? 'Error' : 'System';
    if (m.style === 'action') return '';
    const def = chanDef(m.ch);
    const meta = (m.segs.find((s) => s.t === 'meta') || {}).v;
    if (m.style === 'radio') return `${def ? def.label : 'Radio'}${meta ? ` ${meta}` : ''}`;
    if (m.style === 'department') return meta || (def ? def.label : m.ch);
    if (m.ch === S.cfg.defaultChannel) return '';
    const p = m.prefix.replace(/^[[(]+|[\])]+$/g, '').trim();
    if (p) return p;
    return def ? def.label : '';
  }

  function chipNode(text, color) {
    const c = make('span', 'k-chip', text);
    if (color) c.style.setProperty('--chip', color);
    return c;
  }

  function tsNode(m, lead) {
    const ts = make('span', `ts${lead ? ' lead' : ''}`, formatTime(m.ts, S.settings.timeFormat));
    ts.title = new Date(m.ts * 1000).toLocaleString();
    return ts;
  }

  function renderRow(m, withTools) {
    const s = S.settings;
    const compact = s.density === 'compact';
    const row = make('div', `msg st-${m.style}${m.kind ? ` kind-${m.kind}` : ''}`);
    row.dataset.key = m.key;
    const col = channelColor(m.ch) || m.color;
    if (col) row.style.setProperty('--msg-color', col.slice(0, 7));
    const toYou = m.to && m.to.id === S.myId && m.session === S.session;
    if (toYou) row.classList.add('to-you');
    const starred = feature('bookmarks') && isStarred(recordOf(m));
    const nameCol = s.speakerColors && m.ch !== 'system' ? speakerColor(m.sid) : null;
    if (nameCol) row.style.setProperty('--name', nameCol);

    if (m.reply && feature('replies')) {
      const q = make('span', 'quote');
      q.appendChild(K.icon('reply'));
      q.appendChild(document.createTextNode(`${m.reply.name}: ${m.reply.excerpt}`));
      q.title = 'Show the message this replies to';
      q.addEventListener('click', () => jumpTo(m.reply.id));
      row.appendChild(q);
    }

    const label = chipText(m);
    const nameSeg = m.segs.find((x) => x.t === 'name');
    const textSegs = m.segs.filter((x) => x.t === 'text');
    const showTs = s.timestamps && m.ts;

    if (STRUCTURED.has(m.style) && nameSeg && textSegs.length) {
      const line = make('span', 'line');
      if (showTs && compact) line.appendChild(tsNode(m, true));
      if (label) line.appendChild(chipNode(label, col));
      const id = (m.style === 'ooc' || m.style === 'private') ? (m.segs.find((x) => x.t === 'meta') || {}).v : null;
      line.appendChild(make('span', 'who', `${nameSeg.v}${id ? ` [${id}]` : ''}`));
      const target = m.to ? m.to.name : (m.segs.find((x) => x.t === 'target') || {}).v;
      if (target) {
        const to = make('span', 'to', ' to ');
        to.appendChild(make('b', '', toYou ? 'you' : target));
        line.appendChild(to);
      }
      if (compact) line.appendChild(document.createTextNode(': '));
      if (showTs && !compact) line.appendChild(tsNode(m, false));
      if (starred) line.appendChild(starMark());
      row.appendChild(line);
      row.appendChild(make('span', 'body', textSegs.map((x) => x.v).join('')));
    } else {
      row.classList.add('inline');
      if (showTs && compact) row.appendChild(tsNode(m, true));
      if (label) row.appendChild(chipNode(label, m.ch === 'system' ? null : col));
      // An action's leading "* " is the server's plain-text marker; the italics say it here.
      const segs = m.style === 'action' && m.segs[0] && m.segs[0].t === 'fmt' && /^\*\s*$/.test(m.segs[0].v) ? m.segs.slice(1) : m.segs;
      for (const seg of segs) {
        const sp = make('span', `s-${seg.t}`, seg.v);
        if (seg.t === 'target' && toYou) sp.title = 'Addressed to you';
        row.appendChild(sp);
      }
      if (showTs && !compact) row.appendChild(tsNode(m, false));
      if (starred) row.appendChild(starMark());
    }
    if (withTools !== false) {
      const tools = toolsFor(m);
      if (tools) row.appendChild(tools);
    }
    return row;
  }

  function starMark() {
    const s = make('span', 'star-mark');
    s.title = 'Saved';
    s.appendChild(K.icon('star'));
    return s;
  }

  function toolButton(iconName, label, fn) {
    const b = make('button', 'k-ib');
    b.type = 'button';
    b.title = label;
    b.setAttribute('aria-label', label);
    b.appendChild(K.icon(iconName));
    b.addEventListener('click', (e) => { e.stopPropagation(); fn(); });
    return b;
  }

  function toolsFor(m) {
    const box = make('span', 'tools');
    const live = m.id > 0 && m.session === S.session && m.ch !== 'system';
    if (live && feature('replies')) box.appendChild(toolButton('reply', 'Reply', () => startReply(m)));
    if (live && m.thread !== null && feature('threads')) box.appendChild(toolButton('thread', 'Show conversation', () => showThread(m)));
    const rec = recordOf(m);
    if (feature('bookmarks')) {
      const b = toolButton('star', isStarred(rec) ? 'Remove from saved' : 'Save message', () => toggleStar(rec));
      if (isStarred(rec)) b.setAttribute('aria-pressed', 'true');
      box.appendChild(b);
    }
    if (feature('copy')) box.appendChild(toolButton('copy', 'Copy', () => copyText(rec.text)));
    return box.childElementCount ? box : null;
  }

  const nearBottom = () => el.log.scrollHeight - el.log.scrollTop - el.log.clientHeight < 40;

  function appendRow(m, live) {
    const atBottom = nearBottom();
    el.log.appendChild(renderRow(m));
    if (!S.open || atBottom) {
      el.log.scrollTop = el.log.scrollHeight;
    } else if (live) {
      S.unseen += 1;
      el.newPill.textContent = `${S.unseen} new message${S.unseen === 1 ? '' : 's'} ↓`;
      el.newPill.classList.remove('hidden');
    }
  }

  // Rebuilds the visible log from state (after a filter or display setting changes).
  function rerender() {
    el.log.textContent = '';
    const frag = document.createDocumentFragment();
    for (const m of S.messages.filter(visible)) frag.appendChild(renderRow(m));
    el.log.appendChild(frag);
    el.log.scrollTop = el.log.scrollHeight;
    el.newPill.classList.add('hidden');
    S.unseen = 0;
    if (!el.settings.classList.contains('hidden')) renderPreview();
  }

  function jumpTo(serverId) {
    const m = S.byServerId.get(serverId);
    if (!m) { toast('That message is no longer in your window.', 'warn'); return; }
    if (!visible(m)) clearFilters();
    const row = el.log.querySelector(`[data-key="${CSS.escape(m.key)}"]`);
    if (row) {
      row.scrollIntoView({ block: 'center' });
      row.classList.remove('flash');
      void row.offsetWidth;
      row.classList.add('flash');
    }
  }

  function clearFilters() {
    S.thread = null;
    el.threadBar.classList.add('hidden');
    rerender();
  }

  // Replies, threads, bookmarks --------------------------------------------------------------

  function startReply(m) {
    S.replyTo = m;
    el.replyName.textContent = m.name || 'message';
    el.replyText.textContent = plain(m).slice(0, 90);
    el.replyBar.classList.remove('hidden');
    el.input.focus();
  }

  function cancelReply() {
    S.replyTo = null;
    el.replyBar.classList.add('hidden');
  }

  function showThread(m) {
    S.thread = m.thread;
    const first = S.byServerId.get(m.thread);
    const count = S.messages.filter((x) => x.session === S.session && x.thread === m.thread).length;
    el.threadText.textContent = `Conversation${first ? ` started by ${first.name}` : ''} · ${count} message${count === 1 ? '' : 's'}`;
    el.threadBar.classList.remove('hidden');
    rerender();
  }

  function toggleStar(r) {
    const key = starKey(r);
    const i = S.bookmarks.findIndex((b) => b.key === key);
    if (i >= 0) {
      S.bookmarks.splice(i, 1);
      toast('Removed from saved messages', 'info');
    } else {
      S.bookmarks.push({ key, ts: r.ts, ch: r.ch, sid: r.sid, name: r.name, target: r.target, text: r.text });
      toast('Saved. Find it with /search and the star filter.');
    }
    post('saveBookmarks', { bookmarks: S.bookmarks });
    rerender();
    if (!el.logwin.classList.contains('hidden')) renderResults();
  }

  // Bookmarks saved by version 1.0 held message segments; turn them into records.
  function loadBookmarks(list) {
    const out = [];
    for (const b of Array.isArray(list) ? list : []) {
      if (!b || typeof b !== 'object') continue;
      let text = typeof b.text === 'string' ? b.text : '';
      if (!text && Array.isArray(b.segs)) text = plain(b);
      if (!text) continue;
      const r = { ts: Number(b.ts) || 0, ch: String(b.ch || 'system'), sid: b.sid ?? null,
        name: String(b.name || ''), target: String(b.target || ''), text };
      out.push(Object.assign(r, { key: starKey(r) }));
    }
    return out;
  }

  // Copy and export --------------------------------------------------------------------------------

  function copyText(text) {
    const fallback = () => {
      const ta = document.createElement('textarea');
      ta.value = text;
      document.body.appendChild(ta);
      ta.select();
      let ok = false;
      try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
      ta.remove();
      if (ok) toast('Copied'); else showCopyDialog(text);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(() => toast('Copied'), fallback);
    } else {
      fallback();
    }
  }

  function showCopyDialog(text) {
    const ta = make('textarea');
    ta.readOnly = true;
    ta.value = text;
    K.dialog({ title: 'Copy text', text: 'Press Ctrl+C to copy, then close.', body: ta, actions: [{ label: 'Close', kind: 'primary' }] });
    ta.focus();
    ta.select();
  }

  function exportLines(list) {
    return list.map((r) => `[${new Date(r.ts * 1000).toLocaleString()}] [${channelLabel(r.ch)}] ${r.text}`).join('\r\n');
  }

  function saveText(text) {
    const d = new Date();
    const name = `chat-${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}.txt`;
    try {
      const url = URL.createObjectURL(new Blob([text], { type: 'text/plain;charset=utf-8' }));
      const a = document.createElement('a');
      a.href = url;
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 5000);
      toast(`Saving ${name}… If no file appears, use Copy results.`, 'info');
    } catch (e) {
      showCopyDialog(text);
    }
  }

  // Text-to-speech ----------------------------------------------------------------------------

  const hasSpeech = 'speechSynthesis' in window && typeof window.SpeechSynthesisUtterance === 'function';

  function ttsChannelOn(ch) {
    const own = S.settings.ttsChannels[ch];
    if (typeof own === 'boolean') return own;
    const def = chanDef(ch);
    return !!(def && def.tts);
  }

  function speak(m) {
    if (!S.settings.tts || !S.cfg.ui.ttsAllowed) return;
    if (m.sid !== null && m.sid === S.myId) return;
    if (!ttsChannelOn(m.ch)) return;
    const text = plain(m).slice(0, 400);
    if (hasSpeech) {
      const u = new SpeechSynthesisUtterance(text);
      u.rate = S.settings.ttsRate;
      const voice = window.speechSynthesis.getVoices().find((v) => v.name === S.settings.ttsVoice);
      if (voice) u.voice = voice;
      window.speechSynthesis.speak(u);
    } else {
      post('tts', { text, channel: m.ch });
    }
  }

  // Presence ----------------------------------------------------------------------------------

  function renderPresence() {
    const now = Date.now();
    const parts = [];
    if (S.selfAfk) parts.push('You are AFK');
    for (const [sid, t] of S.typingOthers) {
      if (now - t.at > 12000) S.typingOthers.delete(sid);
      else parts.push(`${t.name} is typing…`);
    }
    for (const a of S.afkNearby) parts.push(`${a.name} is AFK`);
    el.presence.textContent = parts.join(' · ');
    el.presence.classList.toggle('hidden', parts.length === 0);
  }
  setInterval(() => { if (S.typingOthers.size) renderPresence(); }, 3000);

  function onPresence(p) {
    if (p.type === 'typing') {
      if (p.on) S.typingOthers.set(p.sid, { name: String(p.name || '?'), at: Date.now() });
      else S.typingOthers.delete(p.sid);
    } else if (p.type === 'afk' && Array.isArray(p.list)) {
      S.afkNearby = p.list.map((a) => ({ sid: a.sid, name: String(a.name || '?') }));
    } else if (p.type === 'self') {
      S.selfAfk = !!p.afk;
    }
    renderPresence();
  }

  function setTyping(on) {
    if (!S.settings.shareTyping || !S.cfg.typingEnabled) on = false;
    if (on === S.typing) return;
    S.typing = on;
    post('typing', { on });
  }

  // Input ---------------------------------------------------------------------------------------

  function updateCounter() {
    const len = [...el.input.value].length;
    const max = S.cfg ? S.cfg.maxLength : 300;
    el.counter.textContent = len ? `${len}/${max}` : '';
    el.counter.classList.toggle('over', len > max && !el.input.value.startsWith('/'));
  }

  function updatePlaceholder() {
    const ch = chanDef(S.channel);
    el.headChannel.textContent = ch ? ch.label : 'Chat';
    el.headMeta.textContent = ch && ch.id === 'radio' && S.frequency ? `· ${S.frequency} MHz` : '';
    if (S.queue.length) {
      el.input.placeholder = `Enter sends the next queued line (${S.queue.length} waiting)`;
    } else if (ch && ch.id === 'radio' && !S.frequency) {
      el.input.placeholder = 'Tune in first: /radio <frequency>';
    } else {
      el.input.placeholder = 'Type a message… (/ for commands)';
    }
  }

  let channelPicker = null;

  function setChannel(id) {
    S.channel = id;
    if (channelPicker) {
      channelPicker.set(id);
      // The picker is a chip in the channel's colour; local speech keeps the accent.
      const col = id === S.cfg.defaultChannel ? null : channelColor(id);
      if (col) channelPicker.el.style.setProperty('--channel-color', col);
      else channelPicker.el.style.removeProperty('--channel-color');
    }
    updatePlaceholder();
  }

  function selectableChannels() {
    const list = S.cfg.channels.filter((c) => c.selectable);
    list.sort((a, b) => (a.id === S.cfg.defaultChannel ? -1 : b.id === S.cfg.defaultChannel ? 1 : a.label.localeCompare(b.label)));
    return list;
  }

  function buildChannels() {
    const items = selectableChannels().map((c) => ({ value: c.id, label: c.label }));
    channelPicker = K.dropdown({
      items, value: S.cfg.defaultChannel, label: 'Channel (Tab to change)',
      onChange: (v) => { setChannel(v); el.input.focus(); },
    });
    channelPicker.el.title = 'Channel (Tab to change)';
    el.channelSlot.textContent = '';
    el.channelSlot.appendChild(channelPicker.el);
    setChannel(S.cfg.defaultChannel);
  }

  // Commands the window handles itself. They never reach the server.
  const LOCAL_COMMANDS = {
    search: (rest) => {
      if (!feature('search')) { toast('Chat search is turned off on this server.', 'warn'); return; }
      openLog(rest);
    },
    timestamps: () => {
      S.settings.timestamps = !S.settings.timestamps;
      changed(true);
      toast(`Timestamps ${S.settings.timestamps ? 'on' : 'off'}`, 'info');
    },
    chatsettings: () => openSettings(),
    chatlayout: () => setLocked(!S.settings.locked),
  };
  LOCAL_COMMANDS.ts = LOCAL_COMMANDS.timestamps;

  function localCommand(text) {
    const m = /^\/(\w+)(?:\s+(.*))?$/s.exec(text);
    const fn = m && LOCAL_COMMANDS[m[1].toLowerCase()];
    if (!fn) return false;
    fn((m[2] || '').trim());
    return true;
  }

  function remember(text) {
    S.inputHistory.push(text);
    if (S.inputHistory.length > 50) S.inputHistory.shift();
    S.historyPos = -1;
  }

  // Server commands whose answer opens a window in the chat: sending one keeps the chat open,
  // or the chat would close while the answer is on its way and take the window with it.
  const WINDOW_COMMANDS = new Set(['chathelp']);

  // Returns true when the line went to the server, false for nothing or a command that opens
  // something in the chat (the page's own /chatlayout, /search..., or the server's /chathelp).
  function send(text) {
    text = text.trim();
    if (!text) return false;
    if (localCommand(text)) { remember(text); return false; }
    post('send', { text, channel: S.channel, replyTo: S.replyTo && feature('replies') ? S.replyTo.id : null });
    remember(text);
    cancelReply();
    const m = /^\/(\w+)/.exec(text);
    return !(m && WINDOW_COMMANDS.has(m[1].toLowerCase()));
  }

  function renderQueue() {
    el.queue.textContent = '';
    S.queue.forEach((text, i) => {
      const li = make('li');
      const t = make('span', 't', text);
      t.title = 'Click to edit';
      t.addEventListener('click', () => {
        el.input.value = text;
        S.queue.splice(i, 1);
        renderQueue();
        el.input.focus();
        updateCounter();
      });
      li.append(make('span', 'n', `${i + 1}.`), t, toolButton('x', 'Remove', () => { S.queue.splice(i, 1); renderQueue(); }));
      el.queue.appendChild(li);
    });
    el.queue.classList.toggle('hidden', S.queue.length === 0);
    updatePlaceholder();
  }

  function queueCurrent() {
    const text = el.input.value.trim();
    if (!text) return;
    if (S.queue.length >= (S.cfg.ui.maxQueued || 10)) { toast('The speech queue is full.', 'warn'); return; }
    S.queue.push(text);
    el.input.value = '';
    updateCounter();
    setTyping(false);
    renderQueue();
  }

  // Enter: sends the line (or, with an empty box, the next queued one). With ui.closeOnSend the
  // chat then closes, as does Enter on an empty box with nothing queued, so the player is back
  // in the game at once; T opens it again. A command of the page itself keeps it open.
  // A chat closed by a key closes when that key is let go, not when it goes down. The game
  // reads the keys' state, so a key still held as the game gets the keyboard back would count
  // as a press there (Enter makes the character jump, Esc opens the pause menu). The client
  // script also gives the keyboard back a moment late, for keys VI:MP never shows the page.
  let releaseKey = null;
  let releaseTimer = null;

  function closeOnRelease(key) {
    releaseKey = key;
    clearTimeout(releaseTimer);
    // If the release never arrives (focus moved away), close anyway.
    releaseTimer = setTimeout(() => { releaseKey = null; closeChat(); }, 1500);
  }

  document.addEventListener('keyup', (e) => {
    if (!releaseKey || e.key !== releaseKey) return;
    releaseKey = null;
    clearTimeout(releaseTimer);
    closeChat();
  }, true);

  function submitInput(viaKey) {
    const text = el.input.value;
    let sent = false;
    let nothing = false;
    if (text.trim()) {
      sent = send(text);
      el.input.value = '';
    } else if (S.queue.length) {
      sent = send(S.queue.shift());
      renderQueue();
    } else {
      nothing = true;
    }
    updateCounter();
    setTyping(false);
    if ((sent || nothing) && S.cfg.ui.closeOnSend !== false) {
      if (viaKey) closeOnRelease('Enter'); else closeChat();
    } else if (!viaKey && S.open && el.settings.classList.contains('hidden')) {
      el.input.focus();
    }
  }

  el.input.addEventListener('input', () => {
    updateCounter();
    const text = el.input.value.trim();
    clearTimeout(S.typingOffTimer);
    if (text) {
      setTyping(true);
      S.typingOffTimer = setTimeout(() => setTyping(false), 6000);
    } else {
      S.typingOffTimer = setTimeout(() => setTyping(false), 1200);
    }
  });

  el.input.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      // Handled here only: /chatlayout moves focus to the window, and the same key must not
      // then reach the layout keys and lock it again.
      e.stopPropagation();
      if (e.repeat || releaseKey) return;  // held down: one line, one close
      if (e.shiftKey) queueCurrent(); else submitInput(true);
    } else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
      if (!S.inputHistory.length) return;
      if (e.key === 'ArrowUp') S.historyPos = S.historyPos < 0 ? S.inputHistory.length - 1 : Math.max(0, S.historyPos - 1);
      else S.historyPos = S.historyPos < 0 ? -1 : S.historyPos + 1;
      if (S.historyPos >= S.inputHistory.length) S.historyPos = -1;
      el.input.value = S.historyPos < 0 ? '' : S.inputHistory[S.historyPos];
      e.preventDefault();
      updateCounter();
    } else if (e.key === 'Tab' && e.ctrlKey) {
      e.preventDefault();
      cycleTab(e.shiftKey ? -1 : 1);
    } else if (e.key === 'Tab') {
      e.preventDefault();
      const list = selectableChannels();
      if (!list.length) return;
      const i = list.findIndex((c) => c.id === S.channel);
      setChannel(list[(i + (e.shiftKey ? list.length - 1 : 1)) % list.length].id);
    }
  });

  const isOpen = (w) => !w.classList.contains('hidden');

  document.addEventListener('keydown', (e) => {
    if (S.listeningKey) return;
    if (layoutKey(e)) { e.preventDefault(); return; }
    // Ctrl+1 to Ctrl+9: jump to that tab.
    if (e.ctrlKey && !e.altKey && !e.shiftKey && /^[1-9]$/.test(e.key) && S.open && S.settings.tabs.length) {
      const ids = [ALL_TAB, ...S.settings.tabs.map((t) => t.id)];
      const id = ids[Number(e.key) - 1];
      if (id) { e.preventDefault(); selectTab(id); }
      return;
    }
    if (e.key !== 'Escape') return;
    if (document.querySelector('.k-scrim')) return;   // the dialog closes itself
    if (isOpen(el.settings)) { closeSettings(); return; }
    if (isOpen(el.helpwin)) { closeHelp(); return; }
    if (isOpen(el.logwin)) { closeLog(); return; }
    if (S.replyTo) { cancelReply(); return; }
    if (S.thread !== null) { clearFilters(); return; }
    if (!e.repeat && !releaseKey) closeOnRelease('Escape');
  });

  $('btnLock').addEventListener('click', () => setLocked(true));
  $('btnLayout').addEventListener('click', () => setLocked(false));
  $('btnSearch').addEventListener('click', () => LOCAL_COMMANDS.search(''));
  $('btnSettings').addEventListener('click', () => (isOpen(el.settings) ? closeSettings() : openSettings()));
  $('btnClose').addEventListener('click', () => closeChat());
  $('btnSend').addEventListener('click', () => submitInput(false));
  $('replyClose').addEventListener('click', cancelReply);
  $('threadClose').addEventListener('click', clearFilters);
  el.newPill.addEventListener('click', () => {
    el.log.scrollTop = el.log.scrollHeight;
    el.newPill.classList.add('hidden');
    S.unseen = 0;
  });
  el.log.addEventListener('scroll', () => {
    if (nearBottom()) { el.newPill.classList.add('hidden'); S.unseen = 0; }
  });

  // Open / close -------------------------------------------------------------------------------

  function openChat() {
    releaseKey = null;
    clearTimeout(releaseTimer);
    S.open = true;
    el.chat.classList.remove('closed');
    el.log.scrollTop = el.log.scrollHeight;
    setTimeout(() => (S.settings.locked ? el.input : el.chat).focus(), 0);
  }

  // Closes the chat's windows. Each part of the page that holds focus lets it go.
  function hideAll() {
    K.closeMenu();
    for (const s of document.querySelectorAll('.k-scrim')) s.remove();
    el.settings.classList.add('hidden');
    closeLog();
    closeHelp();
    el.chat.classList.add('closed');
    el.input.blur();
    setTyping(false);
    el.log.scrollTop = el.log.scrollHeight;
    el.newPill.classList.add('hidden');
    S.unseen = 0;
  }

  function closeChat() {
    if (!S.open) return;
    S.open = false;
    hideAll();
    post('close', {});
  }

  // Windows: moving, resizing, snapping ---------------------------------------------------------
  //
  // The kit (controls.js) moves and resizes every window. Here: where they start, the snapping, and saving.

  // Edges pull the window in as it moves; the grid (if on) applies when it is let go.
  function snapRect(r, mode, end, min) {
    const vw = window.innerWidth, vh = window.innerHeight;
    const edge = S.cfg.ui.snapping.edgePx || 18;
    const grid = S.cfg.ui.snapping.gridPx || 10;
    const g = (v) => Math.round(v / grid) * grid;
    const useGrid = end && S.settings.snapGrid;
    const useEdge = S.settings.snapEdges;
    if (mode === 'move') {
      if (useGrid) { r.x = g(r.x); r.y = g(r.y); }
      if (useEdge) {
        if (r.x < edge) r.x = 0;
        if (r.y < edge) r.y = 0;
        if (vw - (r.x + r.width) < edge) r.x = vw - r.width;
        if (vh - (r.y + r.height) < edge) r.y = vh - r.height;
      }
      r.x = Math.max(0, Math.min(r.x, vw - r.width));
      r.y = Math.max(0, Math.min(r.y, vh - r.height));
      return r;
    }
    let L = r.x, T = r.y, R = r.x + r.width, B = r.y + r.height;
    const has = (c) => mode.includes(c);
    if (useGrid) {
      if (has('w')) L = g(L);
      if (has('e')) R = Math.min(vw, g(R));
      if (has('n')) T = g(T);
      if (has('s')) B = Math.min(vh, g(B));
    }
    if (useEdge) {
      if (has('w') && L < edge) L = 0;
      if (has('e') && vw - R < edge) R = vw;
      if (has('n') && T < edge) T = 0;
      if (has('s') && vh - B < edge) B = vh;
    }
    if (R - L < min.w || B - T < min.h) return r;
    return { x: L, y: T, width: R - L, height: B - T };
  }

  const CHAT_MIN = { w: 300, h: 180 };
  const TOOL_MIN = { w: 320, h: 220 };
  K.makeWindow(el.chat, {
    handle: el.head,
    rect: () => S.settings.window,
    apply: placeWindow,
    min: CHAT_MIN,
    canDrag: () => S.cfg.ui.allowCustomization && !S.settings.locked,
    snap: (r, mode, end) => snapRect(r, mode, end, CHAT_MIN),
    onChange: (r, end) => { if (end) { saveSettings(); if (S.section === 'window') refreshSettings(); } },
  });

  // Tool windows: centred at their default size until the player moves them.
  const FLOAT_SIZE = {
    logWindow: () => S.cfg.ui.helpWindow || { width: 720, height: 520 },
    helpWindow: () => S.cfg.ui.helpWindow || { width: 520, height: 440 },
    settingsWindow: () => ({ width: 880, height: 600 }),
  };
  function floatRect(key) {
    if (!S.settings[key]) {
      const size = key === 'logWindow' ? { width: 720, height: 520 } : FLOAT_SIZE[key]();
      const width = Math.min(num(size.width, 520), window.innerWidth - 20);
      const height = Math.min(num(size.height, 440), window.innerHeight - 20);
      S.settings[key] = { x: Math.round((window.innerWidth - width) / 2), y: Math.round((window.innerHeight - height) / 2), width, height };
    }
    return S.settings[key];
  }

  function placeFloating(panel, key) {
    const w = floatRect(key);
    const vw = window.innerWidth, vh = window.innerHeight;
    w.width = Math.round(Math.min(Math.max(TOOL_MIN.w, w.width), vw));
    w.height = Math.round(Math.min(Math.max(TOOL_MIN.h, w.height), vh));
    w.x = Math.round(Math.min(Math.max(0, w.x), Math.max(0, vw - w.width)));
    w.y = Math.round(Math.min(Math.max(0, w.y), Math.max(0, vh - w.height)));
    const st = panel.style;
    st.left = `${w.x}px`; st.top = `${w.y}px`; st.width = `${w.width}px`; st.height = `${w.height}px`;
  }

  const FLOATING = [[el.logwin, 'logWindow'], [el.helpwin, 'helpWindow'], [el.settings, 'settingsWindow']];
  const floatWin = new Map();
  for (const [panel, key] of FLOATING) {
    floatWin.set(panel, K.makeWindow(panel, {
      handle: panel.querySelector(':scope > .k-head'),
      rect: () => floatRect(key),
      apply: () => placeFloating(panel, key),
      min: TOOL_MIN,
      snap: (r, mode, end) => snapRect(r, mode, end, TOOL_MIN),
      onChange: (r, end) => { if (end) saveSettings(); },
    }));
  }

  function showFloating(panel, key) {
    panel.classList.remove('hidden');
    placeFloating(panel, key);
    floatWin.get(panel).raise();
  }

  window.addEventListener('resize', () => {
    if (!S.settings) return;
    placeWindow();
    for (const [panel, key] of FLOATING) if (isOpen(panel)) placeFloating(panel, key);
  });

  // Command help window (/chathelp) -----------------------------------------------------------------

  // Commands the page handles itself, listed alongside the server's.
  function windowCommands() {
    const list = [];
    if (feature('search')) list.push({ usage: '/search [text]', aliases: [], text: 'Search your chat log in a separate window.' });
    list.push({ usage: '/timestamps', aliases: ['/ts'], text: 'Turn message timestamps on or off.' });
    list.push({ usage: '/chatsettings', aliases: [], text: 'Open the chat settings.' });
    list.push({ usage: '/chatlayout', aliases: [], text: 'Unlock the chat window to move or resize it, or lock it again.' });
    return list.map((e) => Object.assign(e, { group: 'Chat window' }));
  }

  function openHelp(entries) {
    const clean = (Array.isArray(entries) ? entries : []).filter((e) => e && typeof e.usage === 'string').map((e) => ({
      group: String(e.group || 'Commands'), usage: e.usage,
      aliases: Array.isArray(e.aliases) ? e.aliases.map(String) : [], text: String(e.text || ''),
    }));
    S.helpEntries = [...clean, ...windowCommands()];
    closeLog();
    showFloating(el.helpwin, 'helpWindow');
    el.hSearch.value = '';
    renderHelp();
    el.hSearch.focus();
  }

  function closeHelp() {
    if (!isOpen(el.helpwin)) return;
    el.helpwin.classList.add('hidden');
    if (S.open) el.input.focus();
  }

  function renderHelp() {
    const q = el.hSearch.value.trim().toLowerCase();
    el.hList.textContent = '';
    let group = null;
    let count = 0;
    for (const e of S.helpEntries) {
      const hay = `${e.usage} ${e.aliases.join(' ')} ${e.text} ${e.group}`.toLowerCase();
      if (q && !hay.includes(q)) continue;
      count += 1;
      if (e.group !== group) {
        group = e.group;
        el.hList.appendChild(make('span', 'k-lbl', group));
      }
      const row = make('div', 'cmd');
      row.tabIndex = 0;
      row.setAttribute('role', 'listitem');
      row.appendChild(make('code', '', e.usage));
      if (e.aliases.length) row.appendChild(make('span', 'aliases', e.aliases.join(' ')));
      row.appendChild(make('div', 'desc', e.text));
      const use = () => {
        const name = e.usage.match(/^\/[\w-]+/);
        if (!name) return;
        el.input.value = `${name[0]} `;
        updateCounter();
        el.input.focus();
      };
      row.addEventListener('click', use);
      row.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); ev.stopPropagation(); use(); } });
      el.hList.appendChild(row);
    }
    if (!count) el.hList.appendChild(make('p', 'empty', 'No command matches.'));
  }

  el.hSearch.addEventListener('input', renderHelp);
  $('helpClose').addEventListener('click', closeHelp);

  // Chat log window (/search) -------------------------------------------------------------------
  //
  // With the local log on, it searches every line saved on this computer (the pending ones
  // are written first). With it off, it searches this session's messages.

  const lChannel = K.dropdown({ items: [{ value: '', label: 'All channels' }], value: '', label: 'Channel', width: 140,
    onChange: (v) => { S.logFilters.ch = v; renderResults(); } });
  const lSpeaker = K.dropdown({ items: [{ value: '', label: 'Everyone' }], value: '', label: 'Character', width: 140,
    onChange: (v) => { S.logFilters.speaker = v; renderResults(); } });
  $('lChannelSlot').appendChild(lChannel.el);
  $('lSpeakerSlot').appendChild(lSpeaker.el);

  function decodeLine(line) {
    const f = line.split('\t');
    if (f.length !== 10 || f[0] !== 'LCRP1') return null;
    const un = (v) => v.replace(/\\(.)/g, (_, c) => ({ '\\': '\\', t: '\t', r: '\r', n: '\n' })[c] ?? `\\${c}`);
    const ts = Number(f[2]);
    if (!Number.isFinite(ts)) return null;
    return { ts, ch: un(f[3]), sid: Number(f[4]) || null, name: un(f[7]), target: un(f[8]), text: un(f[9]) };
  }

  function flushLog() {
    if (!S.pendingLog.length) return Promise.resolve();
    const records = S.pendingLog;
    S.pendingLog = [];
    return post('appendLog', { records });
  }

  function openLog(query) {
    closeHelp();
    showFloating(el.logwin, 'logWindow');
    el.lStarred.classList.toggle('hidden', !feature('bookmarks'));
    if (!feature('bookmarks')) S.logFilters.starred = false;
    if (typeof query === 'string') el.lSearch.value = query;
    S.logFilters.text = el.lSearch.value.trim().toLowerCase();
    el.lSearch.focus();
    const useLog = S.settings.localLog && logAllowed() && IN_GAME;
    const fromSession = () => S.messages.map(recordOf);
    el.lSource.textContent = 'Loading…';
    const done = (records, source) => {
      S.logRecords = records;
      el.lSource.textContent = source;
      fillLogFilters();
      renderResults();
    };
    if (!useLog) {
      done(fromSession(), logAllowed()
        ? 'This session only. Turn on "Keep a chat log on this computer" in /chatsettings to search past sessions.'
        : 'This session only.');
      return;
    }
    flushLog().then(() => post('readLog', {})).then((r) => {
      const lines = r && Array.isArray(r.lines) ? r.lines : [];
      const records = lines.map(decodeLine).filter(Boolean);
      done(records, `This session and your saved log on this computer · ${records.length.toLocaleString()} line${records.length === 1 ? '' : 's'}`);
    });
  }

  function closeLog() {
    if (!isOpen(el.logwin)) return;
    el.logwin.classList.add('hidden');
    S.logRecords = [];
    el.lResults.textContent = '';
    if (S.open) el.input.focus();
  }

  function fillLogFilters() {
    const chans = new Set(S.logRecords.map((r) => r.ch));
    const names = new Set(S.logRecords.map((r) => r.name).filter(Boolean));
    lChannel.setItems([{ value: '', label: 'All channels' },
      ...[...chans].map((c) => ({ value: c, label: channelLabel(c) })).sort((a, b) => a.label.localeCompare(b.label))]);
    lSpeaker.setItems([{ value: '', label: 'Everyone' }, ...[...names].sort((a, b) => a.localeCompare(b)).map((n) => ({ value: n, label: n }))]);
    if (!chans.has(S.logFilters.ch)) S.logFilters.ch = '';
    if (!names.has(S.logFilters.speaker)) S.logFilters.speaker = '';
    lChannel.set(S.logFilters.ch);
    lSpeaker.set(S.logFilters.speaker);
  }

  const MAX_RESULTS = 500;

  function renderResults() {
    const f = S.logFilters;
    const source = f.starred && feature('bookmarks') ? S.bookmarks : S.logRecords;
    const found = source.filter((r) => (!f.ch || r.ch === f.ch) && (!f.speaker || r.name === f.speaker)
      && (!f.text || r.text.toLowerCase().includes(f.text)));
    found.sort((a, b) => a.ts - b.ts);
    S.lastResults = found;
    const shown = found.slice(-MAX_RESULTS);
    el.lResults.textContent = '';
    const frag = document.createDocumentFragment();
    for (const r of shown) frag.appendChild(resultRow(r, f.text));
    el.lResults.appendChild(frag);
    if (!shown.length) el.lResults.appendChild(make('p', 'empty', f.text || f.ch || f.speaker || f.starred ? 'Nothing matches.' : 'No messages yet.'));
    el.lCount.textContent = found.length > shown.length
      ? `${found.length.toLocaleString()} results, showing the newest ${shown.length}` : `${found.length} result${found.length === 1 ? '' : 's'}`;
    el.lResults.scrollTop = el.lResults.scrollHeight;
  }

  // Text with the speaker's name in bold and the matches marked: text nodes only, never HTML.
  function marked(text, name, needle) {
    const frag = document.createDocumentFragment();
    const lower = text.toLowerCase();
    const marks = [];
    if (needle) for (let i = lower.indexOf(needle); i >= 0; i = lower.indexOf(needle, i + needle.length)) marks.push([i, i + needle.length]);
    const ns = name ? text.indexOf(name) : -1;
    const ne = ns >= 0 ? ns + name.length : -1;
    const cuts = new Set([0, text.length]);
    for (const [a, b] of marks) { cuts.add(a); cuts.add(b); }
    if (ns >= 0) { cuts.add(ns); cuts.add(ne); }
    const pts = [...cuts].sort((a, b) => a - b);
    for (let k = 0; k < pts.length - 1; k += 1) {
      const a = pts[k], b = pts[k + 1];
      let node = document.createTextNode(text.slice(a, b));
      if (marks.some(([x, y]) => a >= x && b <= y)) { const m = make('mark'); m.appendChild(node); node = m; }
      if (ns >= 0 && a >= ns && b <= ne) { const bb = make('b'); bb.appendChild(node); node = bb; }
      frag.appendChild(node);
    }
    return frag;
  }

  function resultRow(r, needle) {
    const row = make('div', 'result');
    row.setAttribute('role', 'listitem');
    const d = new Date(r.ts * 1000);
    const today = new Date();
    const sameDay = d.toDateString() === today.toDateString();
    const t = make('span', 't', sameDay ? formatTime(r.ts, S.settings.timeFormat) : d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' }));
    t.title = d.toLocaleString();
    const c = make('span', 'c', channelLabel(r.ch));
    const col = channelColor(r.ch);
    if (col) c.style.setProperty('--chip', col);
    const body = make('span');
    body.appendChild(marked(r.text, r.name, needle));
    row.append(t, c, body);
    const box = make('span', 'tools');
    if (feature('bookmarks')) {
      const b = toolButton('star', isStarred(r) ? 'Remove from saved' : 'Save message', () => toggleStar(r));
      if (isStarred(r)) b.setAttribute('aria-pressed', 'true');
      box.appendChild(b);
    }
    if (feature('copy')) box.appendChild(toolButton('copy', 'Copy', () => copyText(r.text)));
    if (box.childElementCount) row.appendChild(box);
    return row;
  }

  let searchTimer = null;
  el.lSearch.addEventListener('input', () => {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(() => { S.logFilters.text = el.lSearch.value.trim().toLowerCase(); renderResults(); }, 150);
  });
  el.lSearch.addEventListener('keydown', (e) => { if (e.key === 'Enter') e.preventDefault(); });
  el.lStarred.addEventListener('click', () => {
    S.logFilters.starred = !S.logFilters.starred;
    el.lStarred.setAttribute('aria-pressed', String(S.logFilters.starred));
    renderResults();
  });
  $('logClose').addEventListener('click', closeLog);
  $('lCopy').addEventListener('click', () => copyText(exportLines(S.lastResults)));
  $('lSave').addEventListener('click', () => saveText(exportLines(S.lastResults)));

  // Settings window ---------------------------------------------------------------------------------
  //
  // One section at a time, built from the kit's controls. A change applies at once (the chat
  // and the live preview update) and is saved a moment later.

  const SECTIONS = [
    { id: 'general', label: 'General', icon: 'general' },
    { id: 'messages', label: 'Messages', icon: 'message' },
    { id: 'tabs', label: 'Tabs', icon: 'tabs', when: () => tabsAllowed(S.cfg.ui) },
    { id: 'appearance', label: 'Appearance', icon: 'palette' },
    { id: 'window', label: 'Window & layout', icon: 'layout' },
    { id: 'log', label: 'Chat log', icon: 'log', when: () => logAllowed() },
    { id: 'access', label: 'Accessibility', icon: 'access' },
    { id: 'privacy', label: 'Privacy', icon: 'shield' },
    { id: 'about', label: 'About', icon: 'info', bottom: true },
  ];

  function buildNav() {
    el.sNav.textContent = '';
    for (const sec of SECTIONS) {
      if (sec.when && !sec.when()) continue;
      const b = make('button', sec.bottom ? 'about' : '');
      b.type = 'button';
      b.dataset.section = sec.id;
      b.title = sec.label;
      b.appendChild(K.icon(sec.icon));
      b.appendChild(make('span', '', sec.bottom ? `${sec.label} · v${VERSION}` : sec.label));
      b.addEventListener('click', () => showSection(sec.id));
      el.sNav.appendChild(b);
    }
  }

  function showSection(id) {
    S.section = id;
    for (const b of el.sNav.children) {
      if (b.dataset.section === id) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current');
    }
    renderSection();
    el.sMain.scrollTop = 0;
  }

  // Re-draws the open section after a change made elsewhere (a command, the lock button),
  // unless the player is typing in one of its fields.
  function refreshSettings() {
    if (!isOpen(el.settings)) return;
    if (el.sMain.contains(document.activeElement) && document.activeElement.tagName === 'INPUT') return;
    const top = el.sMain.scrollTop;
    renderSection();
    el.sMain.scrollTop = top;
  }

  // Builders for the section content.
  function heading(title, lead) {
    el.sMain.appendChild(make('h2', '', title));
    el.sMain.appendChild(make('p', 'lead', lead));
  }
  function group(label, parent) {
    const g = make('div', 's-group');
    if (label) g.appendChild(make('span', 'k-lbl', label));
    (parent || el.sMain).appendChild(g);
    return g;
  }
  function row(parent, label, control, opts) {
    const o = opts || {};
    const r = make('div', 'k-row');
    const l = make('span', 'k-row-label');
    const first = make('span', '', label);
    if (o.cmd) first.appendChild(make('span', 'k-cmd', o.cmd));
    l.appendChild(first);
    if (o.hint) l.appendChild(make('span', 'k-hint', o.hint));
    r.appendChild(l);
    if (control) r.appendChild(control.el || control);
    if (control && control.el && control.el.tagName === 'BUTTON' && !control.el.getAttribute('aria-label')) control.el.setAttribute('aria-label', label);
    if (control && control.input) control.input.setAttribute('aria-label', label);
    parent.appendChild(r);
    return r;
  }
  const div = () => el.sMain.appendChild(make('div', 's-div'));
  const btn = (label, kind, fn) => {
    const b = make('button', `k-btn${kind ? ` ${kind}` : ''}`, label);
    b.type = 'button';
    b.addEventListener('click', fn);
    return b;
  };
  // A toggle bound to one setting.
  const sw = (key, label, rerenders, after) => K.toggle({
    value: S.settings[key], label,
    onChange: (v) => { S.settings[key] = v; changed(rerenders); if (after) after(v); },
  });

  const customOK = () => S.cfg.ui.allowCustomization;
  // Appearance and layout change only while the window is unlocked.
  const styleOK = () => customOK() && !S.settings.locked;

  function lockBanner(what) {
    if (!customOK()) {
      el.sMain.appendChild(make('div', 's-banner', `The server has fixed the chat window's ${what}.`));
      return;
    }
    if (!S.settings.locked) return;
    const b = make('div', 's-banner');
    b.appendChild(K.icon('lock'));
    b.appendChild(make('span', '', `The window is locked. Unlock it to change its ${what}.`));
    b.appendChild(btn('Unlock', 'small', () => setLocked(false, true)));
    el.sMain.appendChild(b);
  }

  const SECTION_RENDER = {
    general() {
      heading('General', 'The chat key and how times are shown.');
      const keys = group('Keys');
      const kbd = make('span', 'k-kbd', S.listeningKey ? 'Press a key…' : S.key);
      if (S.listeningKey) kbd.classList.add('listening');
      const keyBox = make('span');
      keyBox.style.cssText = 'display:flex;align-items:center;gap:8px';
      const change = btn('Change', 'small', () => {
        S.listeningKey = true;
        kbd.textContent = 'Press a key…';
        kbd.classList.add('listening');
      });
      change.disabled = !S.canRebind || !customOK();
      const reset = btn('Default', 'small ghost', () => post('setKey', { reset: true }).then((r) => {
        if (r && r.ok && r.key) { S.key = r.key; toast(`Chat key: ${r.key}`); }
        refreshSettings();
      }));
      reset.disabled = change.disabled;
      keyBox.append(kbd, change, reset);
      row(keys, 'Open chat', keyBox, {
        hint: !customOK() ? 'The server has fixed the key.'
          : (!S.canRebind ? 'Change it in the game key settings.' : 'F4–F10, Insert and ` are reserved.'),
      });
      row(keys, 'Close after sending', make('span', 'k-meta', S.cfg.ui.closeOnSend !== false ? 'On (server)' : 'Off (server)'),
        { hint: 'Enter sends and closes. Esc closes.' });

      const times = group('Timestamps');
      row(times, 'Show timestamps', sw('timestamps', 'Show timestamps', true), { cmd: '/timestamps' });
      const formats = [['HH:mm', '14:05'], ['HH:mm:ss', '14:05:09'], ['h:mm A', '2:05 PM'], ['h:mm:ss A', '2:05:09 PM']];
      if (!formats.some(([f]) => f === S.settings.timeFormat)) formats.push([S.settings.timeFormat, S.settings.timeFormat]);
      const fmt = K.dropdown({ items: formats.map(([v, l]) => ({ value: v, label: l })), value: S.settings.timeFormat, label: 'Time format',
        onChange: (v) => { S.settings.timeFormat = v; changed(true); } });
      row(times, 'Time format', fmt);
    },

    messages() {
      heading('Messages', 'How each line is laid out in the chat.');
      const look = group('Layout');
      row(look, 'Density', K.segmented({
        items: [{ value: 'comfort', label: 'Comfort' }, { value: 'compact', label: 'Compact' }], value: S.settings.density, width: 170, label: 'Density',
        onChange: (v) => { S.settings.density = v; changed(true); },
      }), { hint: 'Compact puts each message on one line.' });
      row(look, 'Channel labels', sw('channelLabels', 'Channel labels', true), { hint: 'WHISPER, SHOUT, OOC, PM… before a line.' });
      row(look, 'Speaker name colours', sw('speakerColors', 'Speaker name colours', true));
      const tint = row(look, 'Colour message text by channel', sw('tintText', 'Colour message text by channel', true), { hint: 'Off: only the label takes the channel colour.' });
      if (!customOK()) tint.classList.add('s-off');

      const shown = group(tabsAllowed(S.cfg.ui) && S.settings.tabs.length ? 'Channels shown in the All tab' : 'Channels shown in the chat window');
      const box = make('div', 's-checks');
      shown.appendChild(box);
      for (const c of allChannels()) {
        row(box, c.label, K.toggle({
          value: !S.settings.hiddenChannels[c.id], label: `Show ${c.label}`,
          onChange: (v) => { if (v) delete S.settings.hiddenChannels[c.id]; else S.settings.hiddenChannels[c.id] = true; changed(true); },
        }));
      }
    },

    tabs() {
      heading('Tabs', 'Split the chat into tabs, each showing the channels you pick. A tab you are not looking at counts its new messages.');
      const s = S.settings;
      const max = tabsMax(S.cfg.ui);
      const save = (rerenders) => { saveSettings(); renderTabs(); if (rerenders) rerender(); };

      const allG = group('All');
      allG.appendChild(make('p', 'k-note', 'Always first. It shows every channel not hidden in Messages, so a channel you give its own tab can be hidden there. System lines show on every tab.'));

      s.tabs.forEach((t, i) => {
        const g = group(`Tab ${i + 2}`);
        g.classList.add('s-tab');
        // Name
        const nameBox = make('label', 'k-field');
        const name = make('input');
        name.value = t.name;
        name.maxLength = TAB_NAME_MAX;
        name.placeholder = 'Tab name';
        name.setAttribute('aria-label', `Tab ${i + 2} name`);
        name.addEventListener('input', () => {
          const v = name.value.trim().slice(0, TAB_NAME_MAX);
          nameBox.classList.toggle('invalid', !v);
          if (v) { t.name = v; save(false); }
        });
        name.addEventListener('blur', () => { if (!name.value.trim()) name.value = t.name; nameBox.classList.remove('invalid'); });
        nameBox.appendChild(name);
        row(g, 'Name', nameBox);
        // Channel the input switches to
        const sendItems = [{ value: '', label: 'Keep the current one' }, ...selectableChannels().map((c) => ({ value: c.id, label: c.label }))];
        row(g, 'Type on', K.dropdown({ items: sendItems, value: t.send, label: 'Channel used on this tab',
          onChange: (v) => { t.send = v; save(false); if (s.activeTab === t.id && v) setChannel(v); } }),
        { hint: 'The input switches to this channel when you open the tab.' });
        // Channels
        const box = make('div', 's-checks');
        for (const c of allChannels()) {
          row(box, c.label, K.toggle({ value: !!t.channels[c.id], label: `Show ${c.label} in ${t.name}`,
            onChange: (v) => { if (v) t.channels[c.id] = true; else delete t.channels[c.id]; save(s.activeTab === t.id); } }));
        }
        g.appendChild(box);
        if (!Object.keys(t.channels).length) g.appendChild(make('p', 'k-note s-warn', 'No channels yet: this tab only shows system lines.'));
        // Order and delete
        const acts = make('div', 's-actions');
        const up = btn('Move left', 'small ghost', () => { s.tabs.splice(i - 1, 0, s.tabs.splice(i, 1)[0]); save(false); renderSection(); });
        up.disabled = i === 0;
        const down = btn('Move right', 'small ghost', () => { s.tabs.splice(i + 1, 0, s.tabs.splice(i, 1)[0]); save(false); renderSection(); });
        down.disabled = i === s.tabs.length - 1;
        const del = btn('Delete tab', 'small danger', () => {
          s.tabs.splice(i, 1);
          delete S.unread[t.id];
          if (s.activeTab === t.id) selectTab(ALL_TAB); else save(false);
          renderSection();
        });
        acts.append(up, down, del);
        g.appendChild(acts);
      });

      const acts = make('div', 's-actions');
      const add = btn('Add tab', 'primary', () => {
        const id = `t${Date.now().toString(36)}`;
        s.tabs.push({ id, name: `Tab ${s.tabs.length + 2}`, channels: {}, send: '' });
        save(false);
        renderSection();
        const fields = el.sMain.querySelectorAll('.s-tab .k-field input');
        const last = fields[fields.length - 1];
        if (last) { last.focus({ preventScroll: true }); last.select(); el.sMain.scrollTop = el.sMain.scrollHeight; }
      });
      add.prepend(K.icon('plus'));
      add.disabled = s.tabs.length >= max;
      if (add.disabled) add.title = `Up to ${max} tabs besides All.`;
      acts.appendChild(add);
      if (serverTabs(S.cfg.ui).length) {
        acts.appendChild(btn("Use the server's tabs", 'ghost', () => K.dialog({
          title: "Use the server's tabs?",
          text: 'Your tabs are replaced by the ones this server starts players with.',
          actions: [{ label: 'Cancel', focus: true }, { label: 'Replace my tabs', kind: 'primary', onClick: () => {
            s.tabs = serverTabs(S.cfg.ui);
            S.unread = {};
            selectTab(ALL_TAB);
            renderSection();
          } }],
        })));
      }
      el.sMain.appendChild(acts);
      el.sMain.appendChild(make('p', 'k-note', 'Click a tab in the chat header to open it, or use Ctrl+Tab and Ctrl+1 to Ctrl+9. Tabs only change what the window shows: /search and replies still see every message.'));
    },

    appearance() {
      heading('Appearance', 'How the chat window looks while it is open. Changes show in the preview right away.');
      lockBanner('look');
      const s = S.settings;
      const off = !styleOK();
      const grid = make('div', 's-grid');
      el.sMain.appendChild(grid);

      const win = group('Window', grid);
      const pct = (key, label) => {
        const f = K.numberField({ value: Math.round(s[key] * 100), min: 0, max: 100, step: 5, unit: '%', label,
          onInput: (v) => { s[key] = v / 100; changed(false); } });
        f.disable(off);
        row(win, label, f);
      };
      pct('surfaceAlpha', 'Surface opacity');
      pct('inputAlpha', 'Input opacity');
      const fs = K.numberField({ value: s.fontSize, min: 10, max: 24, step: 0.5, decimals: 1, unit: 'px', label: 'Text size',
        onInput: (v) => { s.fontSize = v; changed(false); } });
      row(win, 'Text size', fs, { hint: 'Always available' });
      const fade = K.numberField({ value: s.closeFadeMs, min: 0, max: 2000, step: 50, unit: 'ms', label: 'Fade out on close',
        onInput: (v) => { s.closeFadeMs = v; changed(false); } });
      row(win, 'Fade out on close', fade);

      const style = group('Style', grid);
      const theme = K.dropdown({
        items: Object.entries(S.cfg.ui.themes).map(([id, t]) => ({ value: id, label: t.label || id })), value: s.theme, label: 'Theme',
        onChange: (v) => {
          const t = S.cfg.ui.themes[v];
          if (!t) return;
          Object.assign(s, { theme: v, surfaceAlpha: num(t.surfaceAlpha, 0.62), inputAlpha: num(t.inputAlpha, 0.4), shadow: !!t.textOutline });
          s.accent = isHex(t.accent) ? t.accent : '';
          changed(true);
          refreshSettings();
        },
      });
      theme.disable(off);
      row(style, 'Theme', theme);
      const font = K.dropdown({ items: S.cfg.ui.fonts.map((f) => ({ value: f, label: f })), value: s.font, label: 'Font',
        onChange: (v) => { s.font = v; changed(false); } });
      font.disable(off);
      row(style, 'Font', font);
      const accents = ACCENTS.map(([hex, label]) => ({ value: hex, label, swatch: hex || 'var(--lc-pink)' }));
      if (!accents.some((a) => a.value.toLowerCase() === s.accent.toLowerCase())) accents.push({ value: s.accent, label: 'Custom', swatch: s.accent });
      const accent = K.dropdown({ items: accents, value: accents.find((a) => a.value.toLowerCase() === s.accent.toLowerCase()).value, label: 'Accent',
        onChange: (v) => { s.accent = v; changed(false); } });
      accent.disable(off);
      row(style, 'Accent', accent);
      const outline = sw('shadow', 'Text outline', false);
      outline.disable(off);
      row(style, 'Text outline', outline, { hint: 'For the Clear theme' });

      div();
      const colours = group('Channel colours');
      colours.appendChild(make('p', 'k-note', 'The colour of each channel\'s label, such as SHOUT or PM. With "Colour message text by channel" on, the text takes it too.'));
      const list = make('div', 's-colors');
      if (off) list.classList.add('s-off');
      colours.appendChild(list);
      for (const c of [...allChannels(), { id: 'system', label: 'System' }]) {
        const sample = chipNode(c.id === S.cfg.defaultChannel ? c.label : (c.id === 'system' ? 'System' : chipText({ ch: c.id, style: c.style, prefix: c.prefix || '', segs: [], kind: '' }) || c.label), channelColor(c.id));
        const hexBox = make('label', 'k-field');
        const hex = make('input');
        hex.value = (channelColor(c.id) || '#E8EAF0').toUpperCase();
        hex.maxLength = 7;
        hex.setAttribute('aria-label', `${c.label} colour (hex)`);
        hexBox.appendChild(hex);
        const pick = make('input');
        pick.type = 'color';
        pick.value = (channelColor(c.id) || '#e8eaf0').toLowerCase();
        pick.setAttribute('aria-label', `${c.label} colour`);
        const reset = make('button', 'k-link', 'Default');
        reset.type = 'button';
        reset.disabled = !s.channelColors[c.id];
        const setCol = (v) => {
          s.channelColors[c.id] = v;
          sample.style.setProperty('--chip', v);
          pick.value = v.toLowerCase();
          reset.disabled = false;
          changed(true);
        };
        hex.addEventListener('input', () => {
          const v = hex.value.trim();
          const ok = isHex(v);
          hexBox.classList.toggle('invalid', !ok);
          if (ok) setCol(v);
        });
        hex.addEventListener('blur', () => { hex.value = (channelColor(c.id) || '#E8EAF0').toUpperCase(); hexBox.classList.remove('invalid'); });
        pick.addEventListener('input', () => { setCol(pick.value); hex.value = pick.value.toUpperCase(); });
        reset.addEventListener('click', () => { delete s.channelColors[c.id]; changed(true); refreshSettings(); });
        list.append(sample, hexBox, pick, reset);
      }
      const actions = make('div', 's-actions');
      const resetAll = btn('Reset appearance', '', () => {
        const d = defaults(S.cfg.ui);
        for (const k of ['theme', 'font', 'accent', 'surfaceAlpha', 'inputAlpha', 'shadow', 'fontSize', 'closeFadeMs']) s[k] = d[k];
        s.channelColors = {};
        changed(true);
        refreshSettings();
      });
      resetAll.disabled = off;
      actions.appendChild(resetAll);
      el.sMain.appendChild(actions);
    },

    window() {
      heading('Window & layout', 'Where the chat window sits and how big it is.');
      const s = S.settings;
      const lock = group('Layout');
      const state = make('span', 'k-meta', s.locked ? 'Locked' : 'Unlocked: drag the top bar, edges and corners');
      const lockBtn = btn(s.locked ? 'Unlock' : 'Lock', s.locked ? '' : 'primary', () => setLocked(!s.locked, true));
      lockBtn.disabled = !customOK();
      const box = make('span');
      box.style.cssText = 'display:flex;align-items:center;gap:10px';
      box.append(state, lockBtn);
      row(lock, 'Window', box, { cmd: '/chatlayout', hint: 'Unlocked, arrows move it and Shift+arrows resize it.' });
      const off = !styleOK();

      const place = group('Position and size');
      const grid = make('div', 's-grid');
      place.appendChild(grid);
      const field = (key, label, min, max) => {
        const f = K.numberField({ value: s.window[key], min, max, step: 10, unit: 'px', label,
          onInput: (v) => { s.window[key] = v; placeWindow(); saveSettings(); } });
        f.disable(off);
        row(grid, label, f);
      };
      field('x', 'From left', 0, window.innerWidth);
      field('y', 'From top', 0, window.innerHeight);
      field('width', 'Width', CHAT_MIN.w, window.innerWidth);
      field('height', 'Height', CHAT_MIN.h, window.innerHeight);

      const snapping = group('Snapping');
      const se = sw('snapEdges', 'Snap to screen edges', false);
      se.disable(!customOK());
      row(snapping, 'Snap to screen edges', se);
      const sg = sw('snapGrid', 'Snap to grid', false);
      sg.disable(!customOK());
      row(snapping, 'Snap to a grid when let go', sg, { hint: `${S.cfg.ui.snapping.gridPx || 10} px` });
      const actions = make('div', 's-actions');
      const reset = btn('Reset position and size', '', () => { s.window = { ...S.cfg.ui.window }; changed(false); refreshSettings(); });
      reset.disabled = !customOK();
      actions.appendChild(reset);
      el.sMain.appendChild(actions);
    },

    log() {
      heading('Chat log', 'A record of your chat kept on this computer, for searching and saving later.');
      const g = group('');
      row(g, 'Keep a chat log on this computer', sw('localLog', 'Keep a chat log on this computer', false, (v) => {
        S.settings.localLog = v && logAllowed();
        if (!S.settings.localLog) S.pendingLog = [];
        toast(S.settings.localLog ? 'Chat log on: new messages are saved on this computer.' : 'Chat log off. Lines already saved stay until you delete them.', 'info');
      }));
      g.appendChild(make('p', 'k-note',
        `Saved in vimp-kvp-lcore-rpchat.txt in your VI:MP mods folder (beside vimp.asi), up to ${(S.cfg.ui.localLog && S.cfg.ui.localLog.maxLines) || 5000} lines; the oldest go first. `
        + 'New lines are written about every five seconds. tools/logsearch.lua from this resource reads the file outside the game.'));
      const actions = make('div', 's-actions');
      if (feature('search')) actions.appendChild(btn('Search chat log', '', () => openLog('')));
      actions.appendChild(btn('Delete my chat log', 'danger', () => K.dialog({
        title: 'Delete your chat log?',
        text: 'Every line kept on this computer will be removed. This can\'t be undone.',
        actions: [{ label: 'Cancel', focus: true }, { label: 'Delete log', kind: 'danger solid', onClick: () => {
          S.pendingLog = [];
          post('clearLog', {});
          toast('Your chat log on this computer was deleted.');
        } }],
      })));
      el.sMain.appendChild(actions);
    },

    access() {
      heading('Accessibility', 'Reading and hearing the chat.');
      const s = S.settings;
      const g = group('Reading');
      row(g, 'Text size', K.numberField({ value: s.fontSize, min: 10, max: 24, step: 0.5, decimals: 1, unit: 'px', label: 'Text size',
        onInput: (v) => { s.fontSize = v; changed(false); } }));
      row(g, 'High contrast', sw('contrast', 'High contrast', true), { hint: 'Solid black, white text, yellow names.' });

      const t = group('Read messages aloud');
      const tts = sw('tts', 'Read messages aloud', false, (v) => {
        if (!v && hasSpeech) window.speechSynthesis.cancel();
        refreshSettings();
      });
      tts.disable(!S.cfg.ui.ttsAllowed);
      row(t, 'Read messages aloud', tts, {
        hint: !S.cfg.ui.ttsAllowed ? 'Turned off on this server.'
          : hasSpeech ? 'Uses the voices installed in Windows.'
            : 'No speech engine here; a server resource can provide one (lcore-rpchat:tts).',
      });
      if (!s.tts) return;
      row(t, 'Speed', K.numberField({ value: s.ttsRate, min: 0.5, max: 2, step: 0.1, decimals: 1, unit: '×', label: 'Speed',
        onInput: (v) => { s.ttsRate = v; changed(false); } }));
      if (hasSpeech) {
        const voices = window.speechSynthesis.getVoices();
        row(t, 'Voice', K.dropdown({
          items: [{ value: '', label: 'Default' }, ...voices.map((v) => ({ value: v.name, label: v.name, hint: v.lang }))],
          value: s.ttsVoice, label: 'Voice', width: 220, onChange: (v) => { s.ttsVoice = v; changed(false); },
        }));
      }
      const which = group('Channels read aloud');
      const box = make('div', 's-checks');
      which.appendChild(box);
      for (const c of [...allChannels(), { id: 'system', label: 'System' }]) {
        row(box, c.label, K.toggle({ value: ttsChannelOn(c.id), label: `Read ${c.label} aloud`,
          onChange: (v) => { s.ttsChannels[c.id] = v; changed(false); } }));
      }
    },

    privacy() {
      heading('Privacy', 'What other players see of you.');
      const g = group('');
      const share = sw('shareTyping', 'Show when I am typing', false, (v) => { if (!v) setTyping(false); });
      share.disable(!S.cfg.typingEnabled);
      row(g, 'Show nearby players when I am typing', share, { hint: S.cfg.typingEnabled ? '' : 'Turned off on this server.' });
    },

    about() {
      heading('LCore RPChat', `Version ${VERSION}`);
      const g = group('');
      g.appendChild(make('p', 'k-note', 'Roleplay text chat for VI:MP. Type /chathelp for every command you can use, or /search to look through your chat.'));
      const actions = make('div', 's-actions');
      actions.appendChild(btn('Show commands', '', () => { post('send', { text: '/chathelp', channel: S.channel }); }));
      if (feature('search')) actions.appendChild(btn('Search chat log', '', () => openLog('')));
      el.sMain.appendChild(actions);
    },
  };

  function allChannels() { return S.cfg.channels.filter((c) => c.id !== 'system'); }

  function renderSection() {
    K.closeMenu();
    el.sMain.textContent = '';
    const fn = SECTION_RENDER[S.section] || SECTION_RENDER.general;
    fn();
    el.sPreview.classList.toggle('hidden', S.section !== 'appearance' && S.section !== 'messages' && S.section !== 'general');
    renderPreview();
  }

  // Live preview: the newest messages (or samples) drawn with the current settings, over a
  // hole in the settings window so the game shows behind it as it does behind the chat.
  function renderPreview() {
    if (el.sPreview.classList.contains('hidden')) return;
    const box = el.previewChat;
    box.textContent = '';
    const head = make('div', 'p-head');
    head.append(make('span', 'chan-dot'), document.createTextNode(channelLabel(S.channel || S.cfg.defaultChannel)));
    const log = make('div', 'p-log');
    let list = S.messages.filter((m) => visible(m)).slice(-3);
    if (!list.length) list = sampleMessages();
    for (const m of list) log.appendChild(renderRow(m, false));
    box.append(head, log, make('div', 'p-input', 'Type a message…'));
  }

  function sampleMessages() {
    const now = Math.floor(Date.now() / 1000);
    const local = S.cfg.defaultChannel;
    return [
      normalise({ ch: local, style: 'speech', sid: 1, name: 'Marcus Hale', ts: now - 90,
        segs: [{ t: 'name', v: 'Marcus Hale' }, { t: 'fmt', v: ' says: ' }, { t: 'text', v: 'Anyone around the dealership?' }] }),
      normalise({ ch: local, style: 'speech', sid: 2, name: 'Dana Ruiz', ts: now - 60,
        segs: [{ t: 'name', v: 'Dana Ruiz' }, { t: 'fmt', v: ' says: ' }, { t: 'text', v: 'Pulling into the lot now.' }] }),
      normalise({ ch: 'me', style: 'action', sid: 1, name: 'Marcus Hale', ts: now - 30,
        segs: [{ t: 'fmt', v: '* ' }, { t: 'name', v: 'Marcus Hale' }, { t: 'fmt', v: ' ' }, { t: 'text', v: 'waves.' }] }),
    ];
  }

  function openSettings() {
    closeLog();
    closeHelp();
    buildNav();
    showFloating(el.settings, 'settingsWindow');
    showSection(S.section);
    // Focus stays in the page (for Esc) without drawing a ring on a nav button.
    el.sMain.tabIndex = -1;
    el.sMain.focus({ preventScroll: true });
  }

  function closeSettings() {
    if (!isOpen(el.settings)) return;
    K.closeMenu();
    S.listeningKey = false;
    el.settings.classList.add('hidden');
    if (S.open) (S.settings.locked ? el.input : el.chat).focus();
  }

  $('settingsClose').addEventListener('click', closeSettings);

  // keepSettings: locking or unlocking from inside settings keeps the panel open.
  function setLocked(on, keepSettings) {
    if (!customOK()) { toast('The server has fixed the chat window layout.', 'warn'); return; }
    S.settings.locked = !!on;
    changed(false);
    if (!on && !keepSettings) {
      closeSettings();
      // Keyboard layout mode: the window takes the keys, so no mouse is needed.
      el.input.blur();
      el.chat.focus();
    }
    if (on && S.open && !isOpen(el.settings)) el.input.focus();
    refreshSettings();
    toast(on ? 'Chat window locked.' : 'Unlocked: drag the top bar, edges and corners. Arrows move, Shift+arrows resize, Enter locks.', 'info');
  }

  // Moving and resizing from the keyboard while unlocked. Arrows move, Shift+arrows resize,
  // Ctrl makes the step one pixel, Enter locks, Tab or a click on the input goes back to typing.
  function layoutKey(e) {
    if (!S.settings || S.settings.locked || !S.open || S.listeningKey) return false;
    const a = document.activeElement;
    if (a && a !== document.body && a !== el.chat) return false;
    if (isOpen(el.settings) || isOpen(el.helpwin) || isOpen(el.logwin)) return false;
    const dirs = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
    if (e.key === 'Enter') { setLocked(true); return true; }
    if (e.key === 'Tab') { el.input.focus(); return true; }
    const d = dirs[e.key];
    if (!d) return false;
    const step = e.ctrlKey ? 1 : (S.cfg.ui.snapping.gridPx || 10);
    const w = S.settings.window;
    if (e.shiftKey) { w.width += d[0] * step; w.height += d[1] * step; } else { w.x += d[0] * step; w.y += d[1] * step; }
    placeWindow();
    saveSettings();
    return true;
  }

  function changed(needsRerender) {
    applySettings();
    saveSettings();
    if (needsRerender) rerender(); else renderPreview();
  }

  // Key picker: the next key pressed becomes the chat key (validated again in Lua).
  window.addEventListener('keydown', (e) => {
    if (!S.listeningKey) return;
    e.preventDefault();
    e.stopPropagation();
    S.listeningKey = false;
    if (e.key === 'Escape') { refreshSettings(); return; }
    post('setKey', { code: e.keyCode }).then((r) => {
      if (r && r.ok && r.key) { S.key = r.key; toast(`Chat key: ${r.key}`); }
      else toast((r && r.message) || 'That key cannot be used.', 'warn');
      refreshSettings();
    });
  }, true);

  if (hasSpeech) window.speechSynthesis.onvoiceschanged = () => { if (S.settings && S.section === 'access') refreshSettings(); };

  // Local log saving (batched) ---------------------------------------------------------------------

  setInterval(flushLog, 5000);

  // Messages from the client script ----------------------------------------------------------------

  // What covers the screen: the kit's stylesheets loaded or not, and the element at the
  // centre and corners of the screen. Sent to the server window (lcore-core trace).
  function screenCheck(when) {
    const root = getComputedStyle(document.documentElement);
    const probe = document.createElement('div');
    probe.className = 'hidden';
    document.body.appendChild(probe);
    const controls = getComputedStyle(probe).display === 'none';
    probe.remove();
    const at = (x, y) => {
      const e = document.elementFromPoint(x, y);
      if (!e || e === document.documentElement || e === document.body) return 'nothing';
      const r = e.getBoundingClientRect();
      const s = getComputedStyle(e);
      return `${e.tagName.toLowerCase()}#${e.id}.${String(e.className && e.className.baseVal !== undefined ? e.className.baseVal : e.className).slice(0, 40)} ${Math.round(r.width)}x${Math.round(r.height)} bg ${s.backgroundColor} op ${s.opacity} vis ${s.visibility}`;
    };
    const w = innerWidth, h = innerHeight;
    post('uiTrace', { text: `${when}: kit ${root.getPropertyValue('--lc-pink').trim() ? 'yes' : 'NO'}, controls ${controls ? 'yes' : 'NO'}, window ${w}x${h}` });
    const paint = (e) => { const c = getComputedStyle(e); return `bg ${c.backgroundColor}${c.backgroundImage !== 'none' ? ' +image' : ''} shadow ${c.boxShadow === 'none' ? 'none' : 'yes'} filter ${c.backdropFilter || 'none'} scheme ${c.colorScheme}`; };
    post('uiTrace', { text: `${when}: html ${paint(document.documentElement)} | body ${paint(document.body)}` });
    // Anything big and visible, including layers the mouse passes through.
    const big = [...document.body.querySelectorAll('*')].filter((e) => {
      const r = e.getBoundingClientRect();
      const c = getComputedStyle(e);
      return r.width * r.height > w * h * 0.25 && c.display !== 'none' && c.visibility !== 'hidden' && Number(c.opacity) > 0;
    }).slice(0, 6);
    for (const e of big) {
      const r = e.getBoundingClientRect();
      post('uiTrace', { text: `${when}: big ${e.tagName.toLowerCase()}#${e.id}.${String(e.className && e.className.baseVal !== undefined ? e.className.baseVal : e.className).slice(0, 40)} ${Math.round(r.width)}x${Math.round(r.height)} ${paint(e)} op ${getComputedStyle(e).opacity}` });
    }
    if (!big.length) post('uiTrace', { text: `${when}: no big visible elements` });
    post('uiTrace', { text: `${when}: centre ${at(w / 2, h / 2)}` });
    post('uiTrace', { text: `${when}: top-left ${at(20, 20)} | bottom-right ${at(w - 20, h - 20)}` });
  }

  function init(p) {
    if (!S.cfg) setTimeout(() => screenCheck('after start'), 3000);
    const first = !S.cfg;
    S.cfg = p.config;
    S.myId = Number(p.config.you);
    S.canRebind = p.canRebind !== false;
    S.key = p.key || p.config.ui.openKey;
    S.settings = mergeSettings(defaults(p.config.ui), p.settings, p.config.ui.allowCustomization);
    if (first) S.bookmarks = loadBookmarks(p.bookmarks);
    applySettings();
    buildChannels();
    S.unread = {};
    renderTabs();
    { const t = tabById(S.settings.activeTab); if (t && t.send) setChannel(t.send); }
    if (!logAllowed() && S.section === 'log') S.section = 'general';
    if (!tabsAllowed(p.config.ui) && S.section === 'tabs') S.section = 'general';
    $('btnSearch').classList.toggle('hidden', !feature('search'));
    $('btnLayout').classList.toggle('hidden', !customOK());
    rerender();
    if (isOpen(el.settings)) { buildNav(); showSection(S.section); }
  }

  window.addEventListener('message', (event) => {
    const data = event.data;
    if (!data || typeof data !== 'object') return;
    const p = data.payload || {};
    switch (data.type) {
      case 'init': init(p); break;
      case 'msg': if (S.cfg) addMessage(p, false); break;
      case 'open': if (S.cfg) openChat(); break;
      case 'close':
        if (S.open) { S.open = false; hideAll(); }
        break;
      case 'presence': onPresence(p); break;
      case 'help': if (S.cfg) openHelp(p.entries); break;
      case 'screenCheck': screenCheck('asked'); break;
      case 'state':
        S.frequency = p.frequency || null;
        if (S.cfg) updatePlaceholder();
        break;
      default: break;
    }
  });

  post('ready', {});

  // Demo data for styling in a normal browser ----------------------------------------------------------

  if (!IN_GAME) {
    document.body.style.background = 'radial-gradient(ellipse at 70% 20%, #3a4a66 0%, #1b2231 45%, #0c0f15 100%)';
    const ch = (id, label, style, color, extra) => Object.assign({ id, label, style, color, prefix: '', selectable: false, tts: false }, extra || {});
    const demo = {
      you: 2, defaultChannel: 'local', maxLength: 300, typingEnabled: true, afkEnabled: true,
      channels: [
        ch('local', 'Local', 'speech', '#F6F3FF', { selectable: true, tts: true }),
        ch('whisper', 'Whisper', 'whisper', '#8FD3FF', { selectable: true }),
        ch('shout', 'Shout', 'shout', '#FFD49A', { selectable: true }),
        ch('ooc', 'OOC', 'ooc', '#B3ACCD', { selectable: true, prefix: '[OOC]' }),
        ch('radio', 'Radio', 'radio', '#8FD3FF', { selectable: true }),
        ch('me', '/me', 'action', '#FFB3D4'),
        ch('private', 'Private', 'private', '#FF7EB6', { prefix: '[PM]' }),
      ],
      ui: {
        openKey: 'T', allowCustomization: true, timestamps: { enabled: true, format: 'HH:mm' },
        closeFadeMs: 300, maxScrollback: 600, localLog: { allowed: true, defaultOn: false, maxLines: 5000 },
        startLocked: true, closeOnSend: true, density: 'comfort', fontSize: 13.5,
        features: { replies: true, threads: true, bookmarks: true, copy: true, search: true },
        helpWindow: { width: 520, height: 440 },
        maxQueued: 10, snapping: { edgePx: 18, gridPx: 10 }, defaultTheme: 'glass',
        fonts: ['Inter', 'Segoe UI', 'Arial', 'Verdana', 'Consolas'],
        themes: {
          glass: { label: 'Glass', surfaceAlpha: 0.62, inputAlpha: 0.4, textOutline: false },
          solid: { label: 'Solid', surfaceAlpha: 0.97, inputAlpha: 0.7, textOutline: false },
          clear: { label: 'Clear', surfaceAlpha: 0, inputAlpha: 0.45, textOutline: true },
        },
        font: 'Inter', window: { x: 28, y: 340, width: 480, height: 430 },
        ttsAllowed: true, systemColor: '#FFD49A', errorColor: '#FF8A9A',
        tabs: { enabled: true, max: 6, defaults: [
          { name: 'Radio', channels: ['radio'], send: 'radio' },
          { name: 'OOC', channels: ['ooc', 'private'], send: 'ooc' },
        ] },
      },
    };
    init({ config: demo, settings: {}, history: [], bookmarks: [], key: 'T', canRebind: true });
    const now = Math.floor(Date.now() / 1000);
    const msgs = [
      { id: 1, ch: 'local', style: 'speech', sid: 1, name: 'Marcus Hale', thread: 1, ts: now - 160,
        segs: [{ t: 'name', v: 'Marcus Hale' }, { t: 'fmt', v: ' says: ' }, { t: 'text', v: 'Anyone around the dealership?' }] },
      { id: 2, ch: 'local', style: 'speech', sid: 3, name: 'Dana Ruiz', thread: 1, ts: now - 140,
        reply: { id: 1, name: 'Marcus Hale', excerpt: 'Anyone around the dealership?' },
        segs: [{ t: 'name', v: 'Dana Ruiz' }, { t: 'fmt', v: ' says: ' }, { t: 'text', v: 'Yeah, just pulling into the lot now.' }] },
      { id: 3, ch: 'me', style: 'action', sid: 1, name: 'Marcus Hale', thread: 3, ts: now - 120,
        segs: [{ t: 'fmt', v: '* ' }, { t: 'name', v: 'Marcus Hale' }, { t: 'fmt', v: ' ' }, { t: 'text', v: 'waves toward the blue coupe.' }] },
      { id: 4, ch: 'whisper', style: 'whisper', sid: 3, name: 'Dana Ruiz', thread: 4, ts: now - 100,
        segs: [{ t: 'name', v: 'Dana Ruiz' }, { t: 'fmt', v: ' whispers: ' }, { t: 'text', v: 'Don\'t look now, he\'s back.' }] },
      { id: 5, ch: 'shout', style: 'shout', sid: 4, name: 'Theo Brandt', thread: 5, ts: now - 80,
        segs: [{ t: 'name', v: 'Theo Brandt' }, { t: 'fmt', v: ' shouts: ' }, { t: 'text', v: 'Hey! Get away from my car!' }] },
      { id: 6, ch: 'ooc', style: 'ooc', prefix: '[OOC]', sid: 5, name: 'Jules', thread: 6, ts: now - 60,
        segs: [{ t: 'fmt', v: '(( ' }, { t: 'name', v: 'Jules' }, { t: 'fmt', v: ' [' }, { t: 'meta', v: '14' }, { t: 'fmt', v: ']: ' }, { t: 'text', v: 'brb 2 min, grabbing a drink' }, { t: 'fmt', v: ' ))' }] },
      { id: 7, ch: 'radio', style: 'radio', sid: 6, name: 'Unit 12', thread: 7, ts: now - 45,
        segs: [{ t: 'fmt', v: '[' }, { t: 'meta', v: '142.5' }, { t: 'fmt', v: ' MHz] ' }, { t: 'name', v: 'Unit 12' }, { t: 'fmt', v: ': ' }, { t: 'text', v: 'Copy, two minutes out.' }] },
      { id: 8, ch: 'private', style: 'private', prefix: '[PM]', sid: 4, name: 'Theo Brandt', thread: 8, ts: now - 30, to: { id: 2, name: 'You' },
        segs: [{ t: 'name', v: 'Theo Brandt' }, { t: 'fmt', v: ' [' }, { t: 'meta', v: '4' }, { t: 'fmt', v: ']: ' }, { t: 'text', v: 'You still owe me for the repairs.' }] },
      { id: 0, ch: 'system', style: 'system', ts: now - 10, segs: [{ t: 'text', v: 'Radio tuned to 142.5 MHz.' }] },
    ];
    for (const m of msgs) addMessage(m, false);
    onPresence({ type: 'typing', sid: 3, name: 'Dana Ruiz', on: true });
    openChat();
  }
})();
