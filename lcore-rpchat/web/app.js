// LCore RPChat: chat window.
// Security: every piece of message text is inserted with textContent, never as HTML.
// Opened in a normal browser (no GetParentResourceName), the page runs on demo data so
// it can be styled without the game.
'use strict';

(() => {
  const IN_GAME = typeof GetParentResourceName === 'function';
  const RES = IN_GAME ? GetParentResourceName() : 'lcore-rpchat';
  const $ = (id) => document.getElementById(id);
  const root = document.documentElement;

  const el = {
    chat: $('chat'), bar: $('bar'), log: $('log'), newPill: $('newPill'), presence: $('presence'),
    threadBar: $('threadBar'), threadText: $('threadText'), replyBar: $('replyBar'), replyText: $('replyText'),
    queue: $('queue'), channel: $('channel'), input: $('input'), counter: $('counter'),
    settings: $('settings'), toast: $('toast'), snapGuide: $('snapGuide'),
    copyModal: $('copyModal'), copyText: $('copyText'),
    helpwin: $('helpwin'), hSearch: $('hSearch'), hList: $('hList'),
    logwin: $('logwin'), lSearch: $('lSearch'), lChannel: $('lChannel'), lSpeaker: $('lSpeaker'),
    lStarred: $('lStarred'), lSource: $('lSource'), lResults: $('lResults'), lCount: $('lCount'),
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
    unfaded: [],
    unseen: 0,
    canRebind: true,
    key: 'T',
    listeningKey: false,
  };

  function post(name, data) {
    if (!IN_GAME) return Promise.resolve({ ok: true, mock: true });
    return fetch(`https://${RES}/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=UTF-8' },
      body: JSON.stringify(data || {}),
    }).then((r) => r.json()).catch(() => ({ ok: false }));
  }

  let toastTimer = null;
  function toast(text) {
    el.toast.textContent = text;
    el.toast.classList.remove('hidden');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.toast.classList.add('hidden'), 2600);
  }

  // Settings ---------------------------------------------------------------------------------

  const CUSTOM_KEYS = ['theme', 'font', 'bg', 'bgAlpha', 'text', 'accent', 'inputBg', 'inputAlpha',
    'shadow', 'speakerColors', 'channelColors', 'snapEdges', 'snapGrid', 'window', 'locked',
    'logWindow', 'helpWindow'];
  const FLOAT_KEYS = ['logWindow', 'helpWindow'];

  function defaults(ui) {
    const theme = ui.themes[ui.defaultTheme] || Object.values(ui.themes)[0] || {};
    return {
      theme: ui.defaultTheme,
      font: ui.font,
      fontScale: ui.fontScale,
      bg: theme.background || '#0e1016', bgAlpha: num(theme.backgroundAlpha, 0.6),
      text: theme.text || '#e8e8ec', accent: theme.accent || '#7c9cff',
      inputBg: theme.inputBackground || '#161a22', inputAlpha: num(theme.inputAlpha, 0.9),
      shadow: true,
      speakerColors: true,
      channelColors: {},
      hiddenChannels: {},
      timestamps: ui.timestamps.enabled,
      timeFormat: ui.timestamps.format,
      lifetime: ui.messageLifetimeSec,
      contrast: false,
      tts: false, ttsRate: 1, ttsVoice: '', ttsChannels: {},
      shareTyping: true,
      localLog: !!(ui.localLog && ui.localLog.allowed && ui.localLog.defaultOn),
      locked: ui.startLocked !== false,
      snapEdges: true, snapGrid: true,
      window: { x: ui.window.x, y: ui.window.y, width: ui.window.width, height: ui.window.height },
      logWindow: null,   // null: centred at the server's helpWindow size until moved
      helpWindow: null,
    };
  }

  function num(v, d) { return typeof v === 'number' && Number.isFinite(v) ? v : d; }
  const isHex = (s) => typeof s === 'string' && /^#[0-9a-fA-F]{6}$/.test(s);

  // Saved settings are merged key by key and type-checked; anything odd falls back.
  function mergeSettings(def, saved, allowCustom) {
    const out = JSON.parse(JSON.stringify(def));
    if (!saved || typeof saved !== 'object') return out;
    for (const k of Object.keys(def)) {
      if (!allowCustom && CUSTOM_KEYS.includes(k)) continue;
      const v = saved[k];
      if (v === undefined || v === null) continue;
      if (k === 'window') {
        if (typeof v === 'object') for (const w of ['x', 'y', 'width', 'height']) out.window[w] = num(v[w], out.window[w]);
      } else if (FLOAT_KEYS.includes(k)) {
        if (typeof v === 'object' && ['x', 'y', 'width', 'height'].every((w) => Number.isFinite(v[w]))) {
          out[k] = { x: v.x, y: v.y, width: v.width, height: v.height };
        }
      } else if (k === 'channelColors' || k === 'ttsChannels' || k === 'hiddenChannels') {
        if (typeof v === 'object') for (const [ck, cv] of Object.entries(v)) {
          if (k === 'channelColors' ? isHex(cv) : typeof cv === 'boolean') out[k][ck] = cv;
        }
      } else if (typeof v === typeof def[k] || (def[k] === null)) {
        out[k] = v;
      }
    }
    for (const c of ['bg', 'text', 'accent', 'inputBg']) if (!isHex(out[c])) out[c] = def[c];
    out.fontScale = Math.min(2, Math.max(0.75, num(out.fontScale, 1)));
    out.lifetime = Math.min(600, Math.max(0, num(out.lifetime, def.lifetime)));
    if (!S.cfg.ui.fonts.includes(out.font)) out.font = def.font;
    if (!logAllowed()) out.localLog = false;
    if (!S.cfg.ui.allowCustomization) out.locked = true;
    return out;
  }

  function rgba(hex, a) {
    const n = parseInt(hex.slice(1), 16);
    return `rgba(${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}, ${Math.min(1, Math.max(0, a))})`;
  }

  let saveTimer = null;
  function saveSettings() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => post('saveSettings', { settings: S.settings }), 400);
  }

  function applySettings() {
    const s = S.settings;
    root.style.setProperty('--font', `'${s.font}', 'Segoe UI', system-ui, sans-serif`);
    root.style.setProperty('--scale', String(s.fontScale));
    root.style.setProperty('--bg', rgba(s.bg, s.bgAlpha));
    root.style.setProperty('--text', s.text);
    root.style.setProperty('--muted', rgba(s.text, 0.6));
    root.style.setProperty('--accent', s.accent);
    root.style.setProperty('--input-bg', rgba(s.inputBg, s.inputAlpha));
    root.style.setProperty('--fade', `${num(S.cfg.ui.fadeSec, 2)}s`);
    document.body.classList.toggle('contrast', !!s.contrast);
    document.body.classList.toggle('shadow', !!s.shadow);
    el.chat.classList.toggle('locked', !!s.locked);
    placeWindow();
  }

  function placeWindow() {
    const w = S.settings.window;
    const vw = window.innerWidth, vh = window.innerHeight;
    w.width = Math.min(Math.max(300, w.width), vw);
    w.height = Math.min(Math.max(160, w.height), vh);
    w.x = Math.min(Math.max(0, w.x), Math.max(0, vw - w.width));
    w.y = Math.min(Math.max(0, w.y), Math.max(0, vh - w.height));
    Object.assign(el.chat.style, { left: `${w.x}px`, top: `${w.y}px`, width: `${w.width}px`, height: `${w.height}px` });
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

  // Stable, readable colour per speaker (golden-angle hue spread).
  function speakerColor(sid) {
    const hue = (Number(sid) * 137.508) % 360;
    return S.settings.contrast ? null : `hsl(${hue}, 70%, ${S.settings.bg && luminance(S.settings.bg) > 0.5 ? 32 : 72}%)`;
  }
  function luminance(hex) {
    const n = parseInt(hex.slice(1), 16);
    return (0.299 * ((n >> 16) & 255) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255)) / 255;
  }

  function channelColor(m) {
    return S.settings.channelColors[m.ch] || m.color || null;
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
    const m = {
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
    return m;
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
    if (!fromHistory) {
      if (S.settings.localLog && logAllowed()) S.pendingLog.push(recordOf(m));
      speak(m);
    }
    return m;
  }

  function visible(m) {
    if (S.settings.hiddenChannels[m.ch]) return false;
    if (S.thread !== null && (m.session !== S.session || m.thread !== S.thread)) return false;
    return true;
  }

  function renderRow(m) {
    const row = document.createElement('div');
    row.className = `msg st-${m.style}${m.kind ? ` kind-${m.kind}` : ''}`;
    row.dataset.key = m.key;
    const col = channelColor(m);
    if (col) row.style.setProperty('--msg-color', col);
    const toYou = m.to && m.to.id === S.myId && m.session === S.session;
    if (toYou) row.classList.add('to-you');
    if (feature('bookmarks') && isStarred(recordOf(m))) row.classList.add('starred');

    if (m.reply && feature('replies')) {
      const q = document.createElement('span');
      q.className = 'quote';
      q.textContent = `↪ ${m.reply.name}: ${m.reply.excerpt}`;
      q.title = 'Show the message this replies to';
      q.addEventListener('click', () => jumpTo(m.reply.id));
      row.appendChild(q);
    }
    if (S.settings.timestamps && m.ts) {
      const ts = document.createElement('span');
      ts.className = 'ts';
      ts.textContent = formatTime(m.ts, S.settings.timeFormat);
      ts.title = new Date(m.ts * 1000).toLocaleString();
      row.appendChild(ts);
    }
    if (m.prefix) {
      const pr = document.createElement('span');
      pr.className = 'prefix';
      pr.textContent = m.prefix;
      row.appendChild(pr);
    }
    for (const seg of m.segs) {
      const s = document.createElement('span');
      s.className = `s-${seg.t}`;
      s.textContent = seg.v;
      if (seg.t === 'name' && S.settings.speakerColors && m.sid !== null && m.ch !== 'system') {
        const c = speakerColor(m.sid);
        if (c) s.style.color = c;
      }
      if (seg.t === 'target' && toYou) s.title = 'Addressed to you';
      row.appendChild(s);
    }
    row.appendChild(actionsFor(m));
    return row;
  }

  function actionsFor(m) {
    const box = document.createElement('span');
    box.className = 'actions';
    const add = (label, title, fn) => {
      const b = document.createElement('button');
      b.textContent = label;
      b.title = title;
      b.addEventListener('click', (e) => { e.stopPropagation(); fn(); });
      box.appendChild(b);
    };
    const live = m.id > 0 && m.session === S.session && m.ch !== 'system';
    if (live && feature('replies')) add('↩', 'Reply', () => startReply(m));
    if (live && m.thread !== null && feature('threads')) add('🧵', 'Show this conversation', () => showThread(m));
    const rec = recordOf(m);
    if (feature('bookmarks')) add(isStarred(rec) ? '★' : '☆', 'Save message', () => toggleStar(rec));
    if (feature('copy')) add('⧉', 'Copy', () => copyText(rec.text));
    if (!box.childElementCount) box.classList.add('hidden');
    return box;
  }

  function appendRow(m, live) {
    const nearBottom = el.log.scrollHeight - el.log.scrollTop - el.log.clientHeight < 40;
    const row = renderRow(m);
    if (live) {
      row.dataset.arrived = String(Date.now());
      S.unfaded.push(row);
    } else {
      row.classList.add('faded');
    }
    el.log.appendChild(row);
    if (!S.open || nearBottom) {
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
    S.unfaded = [];
    for (const m of S.messages.filter(visible)) {
      const row = renderRow(m);
      row.classList.add('faded');
      el.log.appendChild(row);
    }
    el.log.scrollTop = el.log.scrollHeight;
    el.newPill.classList.add('hidden');
    S.unseen = 0;
  }

  // Fading: unfocused, live lines fade after the lifetime. One cheap timer for all rows.
  setInterval(() => {
    if (S.open || !S.settings) return;
    const life = S.settings.lifetime * 1000;
    if (life <= 0) return;
    const now = Date.now();
    S.unfaded = S.unfaded.filter((row) => {
      if (!row.isConnected) return false;
      if (now - Number(row.dataset.arrived) > life) {
        row.classList.add('faded');
        return false;
      }
      return true;
    });
  }, 500);

  function jumpTo(serverId) {
    const m = S.byServerId.get(serverId);
    if (!m) { toast('That message is no longer in your window.'); return; }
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
    el.replyText.textContent = `Replying to ${m.name || 'message'}: ${plain(m).slice(0, 90)}`;
    el.replyBar.classList.remove('hidden');
    el.input.focus();
  }

  function cancelReply() {
    S.replyTo = null;
    el.replyBar.classList.add('hidden');
  }

  function showThread(m) {
    S.thread = m.thread;
    const root = S.byServerId.get(m.thread);
    const count = S.messages.filter((x) => x.session === S.session && x.thread === m.thread).length;
    el.threadText.textContent = `Conversation${root ? ` started by ${root.name}` : ''}: ${count} message${count === 1 ? '' : 's'}`;
    el.threadBar.classList.remove('hidden');
    rerender();
  }

  function toggleStar(r) {
    const key = starKey(r);
    const i = S.bookmarks.findIndex((b) => b.key === key);
    if (i >= 0) {
      S.bookmarks.splice(i, 1);
      toast('Removed from saved messages');
    } else {
      S.bookmarks.push({ key, ts: r.ts, ch: r.ch, sid: r.sid, name: r.name, target: r.target, text: r.text });
      toast('Saved. Find it with /search and ★.');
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
      if (ok) toast('Copied');
      else showCopyModal(text);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(() => toast('Copied'), fallback);
    } else {
      fallback();
    }
  }

  function showCopyModal(text) {
    el.copyText.value = text;
    el.copyModal.classList.remove('hidden');
    el.copyText.focus();
    el.copyText.select();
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
      toast(`Saving ${name}… If no file appears, use "Copy results".`);
    } catch (e) {
      showCopyModal(text);
    }
  }

  // Text-to-speech ----------------------------------------------------------------------------

  const hasSpeech = 'speechSynthesis' in window && typeof window.SpeechSynthesisUtterance === 'function';

  function ttsChannelOn(ch) {
    const own = S.settings.ttsChannels[ch];
    if (typeof own === 'boolean') return own;
    const def = S.cfg.channels.find((c) => c.id === ch);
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
    for (const a of S.afkNearby) parts.push(`${a.name} (AFK)`);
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
    const ch = S.cfg.channels.find((c) => c.id === el.channel.value);
    const col = ch && (S.settings.channelColors[ch.id] || ch.color);
    if (col) el.channel.style.setProperty('--channel-color', col); else el.channel.style.removeProperty('--channel-color');
    if (ch && ch.id === 'radio') {
      el.input.placeholder = S.frequency ? `Radio ${S.frequency} MHz…` : 'Tune in first: /radio <frequency>';
    } else {
      el.input.placeholder = `${ch ? ch.label : 'Say'}… (/ for commands)`;
    }
  }

  // Commands the window handles itself. They never reach the server.
  const LOCAL_COMMANDS = {
    search: (rest) => {
      if (!feature('search')) { toast('Chat search is turned off on this server.'); return; }
      openLog(rest);
    },
    timestamps: () => {
      S.settings.timestamps = !S.settings.timestamps;
      changed(true);
      toast(`Timestamps ${S.settings.timestamps ? 'on' : 'off'}`);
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

  // Returns true when the line went to the server, false for nothing or a command of the page
  // itself (/chatlayout, /search...), which opens something in the chat.
  function send(text) {
    text = text.trim();
    if (!text) return false;
    if (localCommand(text)) {
      S.inputHistory.push(text);
      if (S.inputHistory.length > 50) S.inputHistory.shift();
      S.historyPos = -1;
      return false;
    }
    post('send', { text, channel: el.channel.value, replyTo: S.replyTo && feature('replies') ? S.replyTo.id : null });
    S.inputHistory.push(text);
    if (S.inputHistory.length > 50) S.inputHistory.shift();
    S.historyPos = -1;
    cancelReply();
    return true;
  }

  function renderQueue() {
    el.queue.textContent = '';
    S.queue.forEach((text, i) => {
      const li = document.createElement('li');
      const span = document.createElement('span');
      span.textContent = text;
      span.title = 'Click to edit';
      span.addEventListener('click', () => {
        el.input.value = text;
        S.queue.splice(i, 1);
        renderQueue();
        el.input.focus();
        updateCounter();
      });
      const del = document.createElement('button');
      del.textContent = '✕';
      del.title = 'Remove';
      del.addEventListener('click', () => { S.queue.splice(i, 1); renderQueue(); });
      li.append(span, ' ', del);
      el.queue.appendChild(li);
    });
    el.queue.classList.toggle('hidden', S.queue.length === 0);
    el.input.placeholder = S.queue.length ? `Enter sends the next queued line (${S.queue.length} waiting)` : el.input.placeholder;
    if (!S.queue.length) updatePlaceholder();
  }

  function queueCurrent() {
    const text = el.input.value.trim();
    if (!text) return;
    if (S.queue.length >= (S.cfg.ui.maxQueued || 10)) { toast('The speech queue is full.'); return; }
    S.queue.push(text);
    el.input.value = '';
    updateCounter();
    setTyping(false);
    renderQueue();
  }

  // Enter: sends the line (or, with an empty box, the next queued one). With ui.closeOnSend the
  // chat then closes, as does Enter on an empty box with nothing queued, so the player is back
  // in the game at once; T opens it again. A command of the page itself keeps it open.
  function submitInput() {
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
    if ((sent || nothing) && S.cfg.ui.closeOnSend !== false) closeChat();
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
      if (e.shiftKey) queueCurrent(); else submitInput();
    } else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
      if (!S.inputHistory.length) return;
      if (e.key === 'ArrowUp') S.historyPos = S.historyPos < 0 ? S.inputHistory.length - 1 : Math.max(0, S.historyPos - 1);
      else S.historyPos = S.historyPos < 0 ? -1 : S.historyPos + 1;
      if (S.historyPos >= S.inputHistory.length) S.historyPos = -1;
      el.input.value = S.historyPos < 0 ? '' : S.inputHistory[S.historyPos];
      e.preventDefault();
      updateCounter();
    } else if (e.key === 'Tab') {
      e.preventDefault();
      const opts = [...el.channel.options];
      const i = opts.findIndex((o) => o.value === el.channel.value);
      el.channel.value = opts[(i + (e.shiftKey ? opts.length - 1 : 1)) % opts.length].value;
      updatePlaceholder();
    }
  });

  document.addEventListener('keydown', (e) => {
    if (S.listeningKey) return;
    if (layoutKey(e)) { e.preventDefault(); return; }
    if (e.key !== 'Escape') return;
    if (!el.copyModal.classList.contains('hidden')) { el.copyModal.classList.add('hidden'); return; }
    if (!el.settings.classList.contains('hidden')) { el.settings.classList.add('hidden'); return; }
    if (!el.helpwin.classList.contains('hidden')) { closeHelp(); return; }
    if (!el.logwin.classList.contains('hidden')) { closeLog(); return; }
    if (S.replyTo) { cancelReply(); return; }
    if (S.thread !== null) { clearFilters(); return; }
    closeChat();
  });

  $('btnLock').addEventListener('click', () => setLocked(true));
  $('replyClose').addEventListener('click', cancelReply);
  $('threadClose').addEventListener('click', clearFilters);
  $('copyClose').addEventListener('click', () => el.copyModal.classList.add('hidden'));
  el.channel.addEventListener('change', () => { updatePlaceholder(); el.input.focus(); });
  el.newPill.addEventListener('click', () => {
    el.log.scrollTop = el.log.scrollHeight;
    el.newPill.classList.add('hidden');
    S.unseen = 0;
  });
  el.log.addEventListener('scroll', () => {
    if (el.log.scrollHeight - el.log.scrollTop - el.log.clientHeight < 40) {
      el.newPill.classList.add('hidden');
      S.unseen = 0;
    }
  });

  // Open / close -------------------------------------------------------------------------------

  function openChat() {
    S.open = true;
    el.chat.classList.remove('idle');
    el.log.scrollTop = el.log.scrollHeight;
    setTimeout(() => el.input.focus(), 0);
  }

  function closeChat() {
    if (!S.open) return;
    S.open = false;
    el.settings.classList.add('hidden');
    closeLog();
    closeHelp();
    el.chat.classList.add('idle');
    el.input.blur();
    setTyping(false);
    // Lines already read do not pop back up when the window goes idle.
    for (const row of el.log.children) row.classList.add('faded');
    S.unfaded = [];
    el.log.scrollTop = el.log.scrollHeight;
    post('close', {});
  }

  // Dragging, resizing, snapping ----------------------------------------------------------------
  //
  // One routine moves and resizes every window. `mode` is 'move' or a corner: nw, ne, sw, se.
  // A box is { rect(): the stored {x, y, width, height}, place(), minW, minH, snap, canDrag() }.

  function snap(w, mode) {
    const vw = window.innerWidth, vh = window.innerHeight;
    const grid = S.cfg.ui.snapping.gridPx || 10;
    const edge = S.cfg.ui.snapping.edgePx || 18;
    const round = (v) => Math.round(v / grid) * grid;
    if (mode === 'move') {
      if (S.settings.snapGrid) { w.x = round(w.x); w.y = round(w.y); }
      if (S.settings.snapEdges) {
        if (Math.abs(w.x) < edge) w.x = 0;
        if (Math.abs(w.y) < edge) w.y = 0;
        if (Math.abs(vw - (w.x + w.width)) < edge) w.x = vw - w.width;
        if (Math.abs(vh - (w.y + w.height)) < edge) w.y = vh - w.height;
      }
      return w;
    }
    const right = w.x + w.width, bottom = w.y + w.height;
    if (S.settings.snapGrid) {
      if (mode.includes('e')) w.width = round(right) - w.x;
      if (mode.includes('s')) w.height = round(bottom) - w.y;
      if (mode.includes('w')) { w.x = round(w.x); w.width = right - w.x; }
      if (mode.includes('n')) { w.y = round(w.y); w.height = bottom - w.y; }
    }
    if (S.settings.snapEdges) {
      if (mode.includes('e') && Math.abs(vw - (w.x + w.width)) < edge) w.width = vw - w.x;
      if (mode.includes('s') && Math.abs(vh - (w.y + w.height)) < edge) w.height = vh - w.y;
      if (mode.includes('w') && Math.abs(w.x) < edge) { w.width += w.x; w.x = 0; }
      if (mode.includes('n') && Math.abs(w.y) < edge) { w.height += w.y; w.y = 0; }
    }
    return w;
  }

  function dragRect(r0, mode, dx, dy, minW, minH) {
    const r = { ...r0 };
    if (mode === 'move') { r.x += dx; r.y += dy; return r; }
    if (mode.includes('e')) r.width = r0.width + dx;
    if (mode.includes('s')) r.height = r0.height + dy;
    if (mode.includes('w')) { r.width = r0.width - dx; r.x = r0.x + dx; }
    if (mode.includes('n')) { r.height = r0.height - dy; r.y = r0.y + dy; }
    // At the minimum size the opposite edge stays where it was.
    if (r.width < minW) { if (mode.includes('w')) r.x = r0.x + r0.width - minW; r.width = minW; }
    if (r.height < minH) { if (mode.includes('n')) r.y = r0.y + r0.height - minH; r.height = minH; }
    return r;
  }

  function beginDrag(e, box, mode) {
    if (e.button !== 0 || (box.canDrag && !box.canDrag())) return;
    if (mode === 'move' && e.target.closest('button, input, select')) return;
    e.preventDefault();
    const r0 = { ...box.rect() };
    const mx = e.clientX, my = e.clientY;
    const target = e.currentTarget;
    target.setPointerCapture(e.pointerId);
    const move = (ev) => {
      Object.assign(box.rect(), dragRect(r0, mode, ev.clientX - mx, ev.clientY - my, box.minW, box.minH));
      if (box.snap) {
        const preview = snap({ ...box.rect() }, mode);
        Object.assign(el.snapGuide.style, { left: `${preview.x}px`, top: `${preview.y}px`, width: `${preview.width}px`, height: `${preview.height}px` });
        el.snapGuide.classList.remove('hidden');
      }
      box.place();
    };
    const up = () => {
      target.removeEventListener('pointermove', move);
      target.removeEventListener('pointerup', up);
      target.removeEventListener('pointercancel', up);
      el.snapGuide.classList.add('hidden');
      if (box.snap) Object.assign(box.rect(), snap({ ...box.rect() }, mode));
      box.place();
      saveSettings();
    };
    target.addEventListener('pointermove', move);
    target.addEventListener('pointerup', up);
    target.addEventListener('pointercancel', up);
  }

  function attachDrag(container, handle, box) {
    handle.addEventListener('pointerdown', (e) => beginDrag(e, box, 'move'));
    for (const c of container.querySelectorAll(':scope > .rz')) {
      c.addEventListener('pointerdown', (e) => beginDrag(e, box, c.dataset.mode));
    }
  }

  attachDrag(el.chat, el.bar, {
    rect: () => S.settings.window, place: placeWindow, minW: 300, minH: 160, snap: true,
    canDrag: () => S.cfg.ui.allowCustomization && !S.settings.locked,
  });

  // Floating windows: their own position and size, centred until the player moves them.
  function floatRect(key) {
    if (!S.settings[key]) {
      const size = S.cfg.ui.helpWindow || {};
      const width = Math.min(num(size.width, 520), window.innerWidth - 20);
      const height = Math.min(num(size.height, 440), window.innerHeight - 20);
      S.settings[key] = { x: Math.round((window.innerWidth - width) / 2), y: Math.round((window.innerHeight - height) / 2), width, height };
    }
    return S.settings[key];
  }

  function placeFloating(panel, key) {
    const w = floatRect(key);
    const vw = window.innerWidth, vh = window.innerHeight;
    w.width = Math.min(Math.max(320, w.width), vw);
    w.height = Math.min(Math.max(220, w.height), vh);
    w.x = Math.min(Math.max(0, w.x), Math.max(0, vw - w.width));
    w.y = Math.min(Math.max(0, w.y), Math.max(0, vh - w.height));
    Object.assign(panel.style, { left: `${w.x}px`, top: `${w.y}px`, width: `${w.width}px`, height: `${w.height}px` });
  }

  for (const [panel, key] of [[el.logwin, 'logWindow'], [el.helpwin, 'helpWindow']]) {
    attachDrag(panel, panel.querySelector('.panel-head'), {
      rect: () => floatRect(key), place: () => placeFloating(panel, key), minW: 320, minH: 220, snap: false,
    });
  }

  window.addEventListener('resize', () => {
    if (!S.settings) return;
    placeWindow();
    if (!el.logwin.classList.contains('hidden')) placeFloating(el.logwin, 'logWindow');
    if (!el.helpwin.classList.contains('hidden')) placeFloating(el.helpwin, 'helpWindow');
  });

  // Command help window (/chathelp) -----------------------------------------------------------------

  // Commands the page handles itself, listed alongside the server's.
  function windowCommands() {
    const list = [];
    if (feature('search')) list.push({ usage: '/search [text]', aliases: [], text: 'Search your chat log in a separate window.' });
    list.push({ usage: '/timestamps', aliases: ['/ts'], text: 'Turn message timestamps on or off.' });
    list.push({ usage: '/chatsettings', aliases: [], text: 'Open the chat settings.' });
    list.push({ usage: '/chatlayout', aliases: [], text: 'Unlock the chat window to move, resize or restyle it, or lock it again.' });
    return list.map((e) => Object.assign(e, { group: 'Chat window' }));
  }

  function openHelp(entries) {
    const clean = (Array.isArray(entries) ? entries : []).filter((e) => e && typeof e.usage === 'string').map((e) => ({
      group: String(e.group || 'Commands'), usage: e.usage,
      aliases: Array.isArray(e.aliases) ? e.aliases.map(String) : [], text: String(e.text || ''),
    }));
    S.helpEntries = [...clean, ...windowCommands()];
    el.settings.classList.add('hidden');
    closeLog();
    el.helpwin.classList.remove('hidden');
    placeFloating(el.helpwin, 'helpWindow');
    el.hSearch.value = '';
    renderHelp();
    el.hSearch.focus();
  }

  function closeHelp() {
    if (el.helpwin.classList.contains('hidden')) return;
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
        const h = document.createElement('div');
        h.className = 'group-head';
        h.textContent = group;
        el.hList.appendChild(h);
      }
      const row = document.createElement('div');
      row.className = 'cmd';
      row.tabIndex = 0;
      row.setAttribute('role', 'listitem');
      const code = document.createElement('code');
      code.textContent = e.usage;
      row.appendChild(code);
      if (e.aliases.length) {
        const al = document.createElement('span');
        al.className = 'aliases';
        al.textContent = `also ${e.aliases.join(', ')}`;
        row.appendChild(al);
      }
      const d = document.createElement('div');
      d.className = 'desc';
      d.textContent = e.text;
      row.appendChild(d);
      const use = () => {
        const name = e.usage.match(/^\/[\w-]+/);
        if (!name) return;
        el.input.value = `${name[0]} `;
        updateCounter();
        el.input.focus();
      };
      row.addEventListener('click', use);
      row.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); use(); } });
      el.hList.appendChild(row);
    }
    if (!count) {
      const none = document.createElement('p');
      none.className = 'note';
      none.textContent = 'No command matches.';
      el.hList.appendChild(none);
    }
  }

  el.hSearch.addEventListener('input', renderHelp);
  $('helpClose').addEventListener('click', closeHelp);

  // Channel menu -----------------------------------------------------------------------------

  function channelLabel(id) {
    if (id === 'system') return 'System';
    const c = S.cfg.channels.find((x) => x.id === id);
    return c ? c.label : id;
  }

  function buildChannels() {
    el.channel.textContent = '';
    const selectable = S.cfg.channels.filter((c) => c.selectable);
    selectable.sort((a, b) => (a.id === S.cfg.defaultChannel ? -1 : b.id === S.cfg.defaultChannel ? 1 : a.label.localeCompare(b.label)));
    for (const c of selectable) {
      const o = document.createElement('option');
      o.value = c.id;
      o.textContent = c.label;
      el.channel.appendChild(o);
    }
    el.channel.value = S.cfg.defaultChannel;
    updatePlaceholder();
  }

  // Chat log window (/search) -------------------------------------------------------------------
  //
  // With the local log on, it searches every line saved on this computer (the pending ones
  // are written first). With it off, it searches this session's messages.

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
    el.settings.classList.add('hidden');
    el.logwin.classList.remove('hidden');
    placeFloating(el.logwin, 'logWindow');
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
        ? 'Searching this session only. Turn on "Keep a chat log on this computer" in /chatsettings to search past sessions.'
        : 'Searching this session only.');
      return;
    }
    flushLog().then(() => post('readLog', {})).then((r) => {
      const lines = r && Array.isArray(r.lines) ? r.lines : [];
      const records = lines.map(decodeLine).filter(Boolean);
      done(records, `Searching ${records.length} line${records.length === 1 ? '' : 's'} saved on this computer.`);
    });
  }

  function closeLog() {
    el.logwin.classList.add('hidden');
    S.logRecords = [];
    el.lResults.textContent = '';
    if (S.open) el.input.focus();
  }

  function fillLogFilters() {
    const chans = new Set(S.logRecords.map((r) => r.ch));
    const names = new Set(S.logRecords.map((r) => r.name).filter(Boolean));
    const keepCh = el.lChannel.value, keepName = el.lSpeaker.value;
    fillSelect(el.lChannel, [['', 'All channels'], ...[...chans].map((c) => [c, channelLabel(c)]).sort((a, b) => a[1].localeCompare(b[1]))]);
    fillSelect(el.lSpeaker, [['', 'Everyone'], ...[...names].sort((a, b) => a.localeCompare(b)).map((n) => [n, n])]);
    el.lChannel.value = chans.has(keepCh) ? keepCh : '';
    el.lSpeaker.value = names.has(keepName) ? keepName : '';
    S.logFilters.ch = el.lChannel.value;
    S.logFilters.speaker = el.lSpeaker.value;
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
    for (const r of shown) el.lResults.appendChild(resultRow(r, f.text));
    el.lCount.textContent = found.length > shown.length
      ? `${found.length} matches, showing the newest ${shown.length}` : `${found.length} match${found.length === 1 ? '' : 'es'}`;
    el.lResults.scrollTop = el.lResults.scrollHeight;
  }

  function resultRow(r, needle) {
    const row = document.createElement('div');
    row.className = 'result';
    row.setAttribute('role', 'listitem');
    const def = S.cfg.channels.find((c) => c.id === r.ch);
    const col = S.settings.channelColors[r.ch] || (def && def.color) || (r.ch === 'system' ? S.cfg.ui.systemColor : null);
    if (col) row.style.setProperty('--msg-color', col);
    const ts = document.createElement('span');
    ts.className = 'ts';
    const d = new Date(r.ts * 1000);
    ts.textContent = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${formatTime(r.ts, S.settings.timeFormat)}`;
    const chan = document.createElement('span');
    chan.className = 'chan';
    chan.textContent = `[${channelLabel(r.ch)}]`;
    row.append(ts, chan);
    // Highlight matches with text nodes and <mark>, never HTML.
    const text = r.text;
    const lower = text.toLowerCase();
    let at = 0;
    if (needle) {
      for (let i = lower.indexOf(needle); i >= 0; i = lower.indexOf(needle, at)) {
        row.append(text.slice(at, i));
        const mk = document.createElement('mark');
        mk.textContent = text.slice(i, i + needle.length);
        row.append(mk);
        at = i + needle.length;
      }
    }
    row.append(text.slice(at));
    const box = document.createElement('span');
    box.className = 'actions';
    const add = (label, title, fn) => {
      const b = document.createElement('button');
      b.textContent = label;
      b.title = title;
      b.addEventListener('click', (e) => { e.stopPropagation(); fn(); });
      box.appendChild(b);
    };
    if (feature('bookmarks')) add(isStarred(r) ? '★' : '☆', 'Save message', () => toggleStar(r));
    if (feature('copy')) add('⧉', 'Copy', () => copyText(r.text));
    if (box.childElementCount) row.appendChild(box);
    return row;
  }

  let searchTimer = null;
  el.lSearch.addEventListener('input', () => {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(() => { S.logFilters.text = el.lSearch.value.trim().toLowerCase(); renderResults(); }, 150);
  });
  el.lSearch.addEventListener('keydown', (e) => { if (e.key === 'Enter') e.preventDefault(); });
  el.lChannel.addEventListener('change', () => { S.logFilters.ch = el.lChannel.value; renderResults(); });
  el.lSpeaker.addEventListener('change', () => { S.logFilters.speaker = el.lSpeaker.value; renderResults(); });
  el.lStarred.addEventListener('click', () => {
    S.logFilters.starred = !S.logFilters.starred;
    el.lStarred.setAttribute('aria-pressed', String(S.logFilters.starred));
    renderResults();
  });
  $('logClose').addEventListener('click', closeLog);
  $('lCopy').addEventListener('click', () => copyText(exportLines(S.lastResults)));
  $('lSave').addEventListener('click', () => saveText(exportLines(S.lastResults)));

  // Settings panel --------------------------------------------------------------------------------

  const ctl = (id) => $(id);

  function fillSelect(sel, items) {
    sel.textContent = '';
    for (const [value, label] of items) {
      const o = document.createElement('option');
      o.value = value;
      o.textContent = label;
      sel.appendChild(o);
    }
  }

  function buildSettingsPanel() {
    const ui = S.cfg.ui;
    const s = S.settings;
    fillSelect(ctl('sTheme'), Object.entries(ui.themes).map(([id, t]) => [id, t.label || id]));
    fillSelect(ctl('sFont'), ui.fonts.map((f) => [f, f]));
    ctl('sLogSet').classList.toggle('hidden', !logAllowed());
    ctl('sOpenLog').classList.toggle('hidden', !feature('search'));
    ctl('sLogNote').textContent = 'Saved on this computer in vimp-kvp-lcore-rpchat.txt (in your VI:MP mods folder, beside vimp.asi), up to '
      + `${(ui.localLog && ui.localLog.maxLines) || 5000} lines. ${feature('search') ? 'Search it with /search. ' : ''}`
      + 'Outside the game, tools/logsearch.lua from this resource can read that file.';
    ctl('keyNote').textContent = !ui.allowCustomization ? 'The server has fixed the layout, colours and key.'
      : (!S.canRebind ? 'Change this key in the game key settings.' : 'Reserved keys (F4-F10, Insert, `) cannot be used.');
    ctl('sKeyChange').disabled = !S.canRebind || !ui.allowCustomization;

    const cc = ctl('sChannelColors');
    cc.textContent = '';
    const shown = ctl('sShown');
    shown.textContent = '';
    const ttsBox = ctl('sTtsChannels');
    ttsBox.textContent = '';
    for (const c of [...S.cfg.channels, { id: 'system', label: 'System', color: ui.systemColor, style: 'system' }]) {
      // Channel colours: name, picker, a sample line in that colour, reset.
      const name = document.createElement('span');
      name.textContent = c.label;
      const input = document.createElement('input');
      input.type = 'color';
      input.dataset.ch = c.id;
      input.setAttribute('aria-label', `${c.label} colour`);
      const sample = document.createElement('span');
      sample.className = `sample st-${c.style || 'speech'}`;
      sample.textContent = c.id === 'system' ? 'A server notice' : `${c.label}: a sample line`;
      const reset = document.createElement('button');
      reset.className = 'link';
      reset.type = 'button';
      reset.textContent = 'Default';
      const paint = () => {
        const col = (s.channelColors[c.id] || c.color || '#ffffff').slice(0, 7);
        input.value = col;
        sample.style.color = col;
        reset.disabled = !s.channelColors[c.id];
      };
      paint();
      input.addEventListener('input', () => { s.channelColors[c.id] = input.value; paint(); changed(true); });
      reset.addEventListener('click', () => { delete s.channelColors[c.id]; paint(); changed(true); });
      cc.append(name, input, sample, reset);

      const sl = document.createElement('label');
      const sc = document.createElement('input');
      sc.type = 'checkbox';
      sc.checked = !s.hiddenChannels[c.id];
      sc.addEventListener('change', () => {
        if (sc.checked) delete s.hiddenChannels[c.id]; else s.hiddenChannels[c.id] = true;
        changed(true);
      });
      sl.append(sc, ' ', c.label);
      shown.appendChild(sl);

      const tl = document.createElement('label');
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = ttsChannelOn(c.id);
      cb.addEventListener('change', () => { s.ttsChannels[c.id] = cb.checked; changed(false); });
      tl.append(cb, ' ', c.label);
      ttsBox.appendChild(tl);
    }
    ctl('ttsNote').textContent = !ui.ttsAllowed ? 'Text-to-speech is turned off on this server.'
      : hasSpeech ? 'Uses the voices installed in Windows.'
        : 'No speech engine is available here. A server resource can provide one through the lcore-rpchat:tts event.';
    ctl('sTts').disabled = !ui.ttsAllowed;
    fillVoices();
    syncControls();
  }

  function fillVoices() {
    if (!hasSpeech) return;
    const sel = ctl('sTtsVoice');
    const voices = window.speechSynthesis.getVoices();
    fillSelect(sel, [['', 'Default'], ...voices.map((v) => [v.name, `${v.name} (${v.lang})`])]);
    sel.value = S.settings.ttsVoice;
  }
  if (hasSpeech) window.speechSynthesis.onvoiceschanged = () => { if (S.settings) fillVoices(); };

  function syncControls() {
    const s = S.settings;
    ctl('sTheme').value = s.theme;
    ctl('sFont').value = s.font;
    ctl('sBg').value = s.bg; ctl('sBgAlpha').value = s.bgAlpha;
    ctl('sText').value = s.text; ctl('sAccent').value = s.accent;
    ctl('sInputBg').value = s.inputBg; ctl('sInputAlpha').value = s.inputAlpha;
    ctl('sSpeakerColors').checked = s.speakerColors;
    ctl('sShadow').checked = s.shadow;
    ctl('sLocalLog').checked = s.localLog;
    ctl('sLockState').textContent = s.locked ? '🔒 The window is locked.' : '🔓 The window is unlocked: drag its top bar to move it.';
    ctl('sLockToggle').textContent = s.locked ? 'Unlock' : 'Lock';
    ctl('sLockToggle').disabled = !S.cfg.ui.allowCustomization;
    for (const fs of document.querySelectorAll('fieldset[data-custom]')) fs.disabled = !S.cfg.ui.allowCustomization || s.locked;
    ctl('sTimestamps').checked = s.timestamps;
    ctl('sTimeFormat').value = s.timeFormat;
    if (ctl('sTimeFormat').value !== s.timeFormat) {
      fillSelect(ctl('sTimeFormat'), [...[...ctl('sTimeFormat').options].map((o) => [o.value, o.textContent]), [s.timeFormat, s.timeFormat]]);
      ctl('sTimeFormat').value = s.timeFormat;
    }
    ctl('sLifetime').value = s.lifetime;
    ctl('sScale').value = s.fontScale;
    ctl('sScaleOut').textContent = `${Math.round(s.fontScale * 100)}%`;
    ctl('sContrast').checked = s.contrast;
    ctl('sTts').checked = s.tts;
    ctl('sTtsRate').value = s.ttsRate;
    ctl('ttsOptions').classList.toggle('hidden', !s.tts);
    ctl('sShareTyping').checked = s.shareTyping;
    ctl('sSnapEdges').checked = s.snapEdges;
    ctl('sSnapGrid').checked = s.snapGrid;
    ctl('sKey').textContent = S.key;
  }

  function openSettings() {
    closeLog();
    closeHelp();
    el.settings.classList.remove('hidden');
    syncControls();
  }

  // keepSettings: unlocking from inside settings keeps the panel open.
  function setLocked(on, keepSettings) {
    if (!S.cfg.ui.allowCustomization) { toast('The server has fixed the chat window layout.'); return; }
    S.settings.locked = !!on;
    changed(false);
    if (!on && !keepSettings) {
      el.settings.classList.add('hidden');
      // Keyboard layout mode: the window takes the keys, so no mouse is needed.
      el.input.blur();
      el.chat.focus();
    }
    if (on && S.open) el.input.focus();
    toast(on ? 'Chat window locked.' : 'Unlocked: arrows move, Shift+arrows resize, Enter locks. Or drag the bar and corners.');
  }

  // Moving and resizing from the keyboard while unlocked. Arrows move, Shift+arrows resize,
  // Ctrl makes the step one pixel, Enter locks, Tab or a click on the input goes back to typing.
  function layoutKey(e) {
    if (S.settings.locked || !S.open || S.listeningKey) return false;
    const a = document.activeElement;
    if (a && a !== document.body && a !== el.chat) return false;
    if (!el.settings.classList.contains('hidden') || !el.helpwin.classList.contains('hidden')
      || !el.logwin.classList.contains('hidden')) return false;
    const dirs = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
    if (e.key === 'Enter') { setLocked(true); return true; }
    if (e.key === 'Tab') { el.input.focus(); return true; }
    const d = dirs[e.key];
    if (!d) return false;
    const step = e.ctrlKey ? 1 : (S.settings.snapGrid ? (S.cfg.ui.snapping.gridPx || 10) : 10);
    const w = S.settings.window;
    if (e.shiftKey) { w.width += d[0] * step; w.height += d[1] * step; } else { w.x += d[0] * step; w.y += d[1] * step; }
    placeWindow();
    saveSettings();
    return true;
  }

  function changed(needsRerender) {
    applySettings();
    syncControls();
    saveSettings();
    if (needsRerender) rerender();
  }

  const bind = (id, ev, fn) => ctl(id).addEventListener(ev, fn);
  bind('sTheme', 'change', () => {
    const t = S.cfg.ui.themes[ctl('sTheme').value];
    if (!t) return;
    Object.assign(S.settings, {
      theme: ctl('sTheme').value, bg: t.background, bgAlpha: t.backgroundAlpha, text: t.text,
      accent: t.accent, inputBg: t.inputBackground, inputAlpha: t.inputAlpha,
    });
    changed(true);
  });
  bind('sFont', 'change', () => { S.settings.font = ctl('sFont').value; changed(false); });
  bind('sBg', 'input', () => { S.settings.bg = ctl('sBg').value; changed(false); });
  bind('sBgAlpha', 'input', () => { S.settings.bgAlpha = Number(ctl('sBgAlpha').value); changed(false); });
  bind('sText', 'input', () => { S.settings.text = ctl('sText').value; changed(false); });
  bind('sAccent', 'input', () => { S.settings.accent = ctl('sAccent').value; changed(false); });
  bind('sInputBg', 'input', () => { S.settings.inputBg = ctl('sInputBg').value; changed(false); });
  bind('sInputAlpha', 'input', () => { S.settings.inputAlpha = Number(ctl('sInputAlpha').value); changed(false); });
  bind('sShadow', 'change', () => { S.settings.shadow = ctl('sShadow').checked; changed(false); });
  bind('sSpeakerColors', 'change', () => { S.settings.speakerColors = ctl('sSpeakerColors').checked; changed(true); });
  bind('sResetColors', 'click', () => { S.settings.channelColors = {}; buildSettingsPanel(); changed(true); });
  bind('sTimestamps', 'change', () => { S.settings.timestamps = ctl('sTimestamps').checked; changed(true); });
  bind('sTimeFormat', 'change', () => { S.settings.timeFormat = ctl('sTimeFormat').value; changed(true); });
  bind('sLifetime', 'change', () => {
    S.settings.lifetime = Math.min(600, Math.max(0, Math.floor(Number(ctl('sLifetime').value) || 0)));
    changed(false);
  });
  bind('sScale', 'input', () => { S.settings.fontScale = Number(ctl('sScale').value); changed(false); });
  bind('sContrast', 'change', () => { S.settings.contrast = ctl('sContrast').checked; changed(true); });
  bind('sTts', 'change', () => {
    S.settings.tts = ctl('sTts').checked;
    if (!S.settings.tts && hasSpeech) window.speechSynthesis.cancel();
    changed(false);
  });
  bind('sTtsRate', 'input', () => { S.settings.ttsRate = Number(ctl('sTtsRate').value); changed(false); });
  bind('sTtsVoice', 'change', () => { S.settings.ttsVoice = ctl('sTtsVoice').value; changed(false); });
  bind('sShareTyping', 'change', () => {
    S.settings.shareTyping = ctl('sShareTyping').checked;
    if (!S.settings.shareTyping) setTyping(false);
    changed(false);
  });
  bind('sSnapEdges', 'change', () => { S.settings.snapEdges = ctl('sSnapEdges').checked; changed(false); });
  bind('sSnapGrid', 'change', () => { S.settings.snapGrid = ctl('sSnapGrid').checked; changed(false); });
  bind('sResetLayout', 'click', () => { S.settings.window = { ...S.cfg.ui.window }; changed(false); });
  bind('sLocalLog', 'change', () => {
    S.settings.localLog = ctl('sLocalLog').checked && logAllowed();
    if (!S.settings.localLog) S.pendingLog = [];
    changed(false);
    toast(S.settings.localLog ? 'Chat log on: new messages are saved on this computer.' : 'Chat log off. Lines already saved stay until you delete them.');
  });
  bind('sOpenLog', 'click', () => openLog(''));
  bind('sClearLog', 'click', () => {
    if (ctl('sClearLog').dataset.confirm !== '1') {
      ctl('sClearLog').dataset.confirm = '1';
      ctl('sClearLog').textContent = 'Click again to delete';
      setTimeout(() => { ctl('sClearLog').dataset.confirm = ''; ctl('sClearLog').textContent = 'Delete my chat log'; }, 4000);
      return;
    }
    ctl('sClearLog').dataset.confirm = '';
    ctl('sClearLog').textContent = 'Delete my chat log';
    S.pendingLog = [];
    post('clearLog', {});
    toast('Your chat log on this computer was deleted.');
  });
  bind('sLockToggle', 'click', () => setLocked(!S.settings.locked, true));
  for (const b of document.querySelectorAll('legend .unlock')) b.addEventListener('click', () => setLocked(false, true));
  bind('btnSettings', 'click', () => {
    if (el.settings.classList.contains('hidden')) openSettings(); else el.settings.classList.add('hidden');
  });
  bind('settingsClose', 'click', () => el.settings.classList.add('hidden'));

  // Key picker: the next key pressed becomes the chat key (validated again in Lua).
  bind('sKeyChange', 'click', () => {
    S.listeningKey = true;
    ctl('sKey').textContent = 'Press a key…';
    ctl('sKey').classList.add('listening');
  });
  bind('sKeyReset', 'click', () => {
    post('setKey', { reset: true }).then((r) => {
      if (r && r.ok && r.key) { S.key = r.key; toast(`Chat key: ${r.key}`); }
      syncControls();
    });
  });
  window.addEventListener('keydown', (e) => {
    if (!S.listeningKey) return;
    e.preventDefault();
    e.stopPropagation();
    S.listeningKey = false;
    ctl('sKey').classList.remove('listening');
    if (e.key === 'Escape') { syncControls(); return; }
    post('setKey', { code: e.keyCode }).then((r) => {
      if (r && r.ok && r.key) { S.key = r.key; toast(`Chat key: ${r.key}`); }
      else toast((r && r.message) || 'That key cannot be used.');
      syncControls();
    });
  }, true);

  // Local log saving (batched) ---------------------------------------------------------------------

  setInterval(flushLog, 5000);

  // Messages from the client script ----------------------------------------------------------------

  function init(p) {
    const first = !S.cfg;
    S.cfg = p.config;
    S.myId = Number(p.config.you);
    S.canRebind = p.canRebind !== false;
    S.key = p.key || p.config.ui.openKey;
    S.settings = mergeSettings(defaults(p.config.ui), p.settings, p.config.ui.allowCustomization);
    if (first) S.bookmarks = loadBookmarks(p.bookmarks);
    applySettings();
    buildChannels();
    buildSettingsPanel();
    rerender();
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
        if (S.open) {
          S.open = false;
          el.settings.classList.add('hidden');
          closeLog();
          closeHelp();
          el.chat.classList.add('idle');
          setTyping(false);
        }
        break;
      case 'presence': onPresence(p); break;
      case 'help': if (S.cfg) openHelp(p.entries); break;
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
    const ch = (id, label, style, color, extra) => Object.assign({ id, label, style, color, prefix: '', selectable: false, tts: false }, extra || {});
    const demo = {
      you: 2, defaultChannel: 'local', maxLength: 300, typingEnabled: true, afkEnabled: true,
      channels: [
        ch('local', 'Local', 'speech', '#E8E8E8', { selectable: true, tts: true }),
        ch('whisper', 'Whisper', 'whisper', '#B9B9C8', { selectable: true }),
        ch('shout', 'Shout', 'shout', '#FFFFFF', { selectable: true }),
        ch('ooc', 'OOC', 'ooc', '#8FB8DE', { selectable: true, prefix: '[OOC]' }),
        ch('radio', 'Radio', 'radio', '#7FD4A8', { selectable: true }),
        ch('me', '/me', 'action', '#C2A2F2'),
        ch('private', 'Private', 'private', '#F5A3E1', { prefix: '[PM]' }),
      ],
      ui: {
        openKey: 'T', allowCustomization: true, timestamps: { enabled: false, format: 'HH:mm' },
        messageLifetimeSec: 15, fadeSec: 2, maxScrollback: 600, localLog: { allowed: true, defaultOn: false, maxLines: 5000 },
        startLocked: true,
        features: { replies: true, threads: true, bookmarks: true, copy: true, search: true },
        helpWindow: { width: 520, height: 440 },
        maxQueued: 10, snapping: { edgePx: 18, gridPx: 10 }, defaultTheme: 'clear',
        fonts: ['Segoe UI', 'Arial', 'Verdana', 'Consolas'],
        themes: {
          midnight: { label: 'Midnight', background: '#0E1016', backgroundAlpha: 0.62, text: '#E8E8EC', accent: '#7C9CFF', inputBackground: '#161A22', inputAlpha: 0.9 },
          clear: { label: 'Clear', background: '#000000', backgroundAlpha: 0, text: '#FFFFFF', accent: '#FFFFFF', inputBackground: '#000000', inputAlpha: 0.35 },
          paper: { label: 'Paper', background: '#F4F1EA', backgroundAlpha: 0.88, text: '#1E1E1E', accent: '#9B4D2E', inputBackground: '#FFFFFF', inputAlpha: 0.95 },
        },
        font: 'Segoe UI', fontScale: 1, window: { x: 24, y: 260, width: 560, height: 320 },
        ttsAllowed: true, systemColor: '#F2C46B', errorColor: '#FF7B7B',
      },
    };
    init({ config: demo, settings: {}, history: [], bookmarks: [], key: 'T', canRebind: true });
    const now = Math.floor(Date.now() / 1000);
    const msgs = [
      { id: 1, ch: 'local', style: 'speech', color: '#E8E8E8', sid: 1, name: 'John Smith', thread: 1, ts: now - 60,
        segs: [{ t: 'name', v: 'John Smith' }, { t: 'fmt', v: ' says: ' }, { t: 'text', v: 'Nice evening for it.' }] },
      { id: 2, ch: 'me', style: 'action', color: '#C2A2F2', sid: 3, name: 'Ana Ruiz', thread: 2, ts: now - 50,
        segs: [{ t: 'fmt', v: '* ' }, { t: 'name', v: 'Ana Ruiz' }, { t: 'fmt', v: ' ' }, { t: 'text', v: 'leans on the railing.' }] },
      { id: 3, ch: 'local', style: 'speech', color: '#E8E8E8', sid: 3, name: 'Ana Ruiz', thread: 1, ts: now - 40,
        to: { id: 2, name: 'Lucia Vega' }, reply: { id: 1, name: 'John Smith', excerpt: 'Nice evening for it.' },
        segs: [{ t: 'name', v: 'Ana Ruiz' }, { t: 'fmt', v: ' says (to ' }, { t: 'target', v: 'Lucia Vega' }, { t: 'fmt', v: '): ' }, { t: 'text', v: 'Did you hear that?' }] },
      { id: 4, ch: 'shout', style: 'shout', color: '#FFFFFF', sid: 1, name: 'John Smith', thread: 4, ts: now - 30,
        segs: [{ t: 'name', v: 'John Smith' }, { t: 'fmt', v: ' shouts: ' }, { t: 'text', v: 'Over here!' }] },
      { id: 5, ch: 'ooc', style: 'ooc', color: '#8FB8DE', prefix: '[OOC]', sid: 3, name: 'AnaPlayer', thread: 5, ts: now - 20,
        segs: [{ t: 'fmt', v: '(( ' }, { t: 'name', v: 'AnaPlayer' }, { t: 'fmt', v: ' [' }, { t: 'meta', v: '3' }, { t: 'fmt', v: ']: ' }, { t: 'text', v: 'brb 2 min' }, { t: 'fmt', v: ' ))' }] },
      { id: 0, ch: 'system', style: 'system', color: '#F2C46B', ts: now - 10, segs: [{ t: 'text', v: 'Radio tuned to 101.1 MHz.' }] },
    ];
    for (const m of msgs) addMessage(m, false);
    onPresence({ type: 'typing', sid: 1, name: 'John Smith', on: true });
    onPresence({ type: 'afk', list: [{ sid: 4, name: 'Marco Diaz' }] });
    openChat();
  }
})();
