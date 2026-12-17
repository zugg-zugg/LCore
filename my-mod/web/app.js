// my-mod web UI. Talks to client Lua via NUI messages (in) and fetch callbacks (out).
// User-supplied text is only ever inserted with textContent, never as HTML.
// Opened directly in a browser (no GetParentResourceName), it runs with mock data so the
// look can be styled without the game.
(() => {
  'use strict';

  const RESOURCE = typeof window.GetParentResourceName === 'function' ? window.GetParentResourceName() : null;
  const DEV = !RESOURCE;

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function h(tag, props, ...children) {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(props || {})) {
      if (v === null || v === undefined || v === false) continue;
      if (k === 'class') el.className = v;
      else if (k === 'text') el.textContent = v;
      else if (k.startsWith('on')) el.addEventListener(k.slice(2).toLowerCase(), v);
      else el.setAttribute(k, v === true ? '' : v);
    }
    for (const c of children.flat()) {
      if (c === null || c === undefined || c === false) continue;
      el.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return el;
  }

  async function post(name, data) {
    if (DEV) return Mock.post(name, data);
    try {
      const res = await fetch(`https://${RESOURCE}/${name}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(data ?? {}),
      });
      return await res.json();
    } catch (e) {
      return { ok: false, error: 'network', message: 'Could not reach the game client.' };
    }
  }

  const rpc = (name, payload) => post('rpc', { name, payload: payload ?? {} });

  const state = {
    config: null,
    stage: 'boot',
    select: null,
    panel: null,
    hud: {},
    hudHidden: false,
    settings: {},
    allowRegistration: true,
    authMode: 'login',
    createSex: null,
  };

  // ---------------------------------------------------------------- theme

  const kebab = (s) => s.replace(/[A-Z]/g, (m) => '-' + m.toLowerCase());

  function applyTheme() {
    const ui = state.config?.ui;
    if (!ui) return;
    const root = document.documentElement.style;
    for (const [key, value] of Object.entries(ui.theme || {})) root.setProperty('--' + kebab(key), value);
    const s = state.settings || {};
    if (ui.allowPlayerCustomization) {
      if (s.accent) root.setProperty('--accent', s.accent);
      root.setProperty('--scale', String(s.scale || 1));
    }
    $('#brand-title').textContent = ui.branding?.title || state.config.serverName || '';
    $('#brand-tagline').textContent = ui.branding?.tagline || '';
    $('#brand-footer').textContent = ui.branding?.footer || '';
    renderHud();
  }

  const money = (n) => (state.config?.currency || '$') + Number(n || 0).toLocaleString('en-US');

  // ---------------------------------------------------------------- toasts

  function toast(message, kind = 'info') {
    if (!message) return;
    const el = h('div', { class: 'toast ' + kind, text: message });
    $('#toasts').append(el);
    setTimeout(() => el.remove(), state.config?.ui?.toastMs || 4500);
  }

  // ---------------------------------------------------------------- screens

  function showScreen(name) {
    $('#screen').classList.toggle('hidden', !name);
    for (const v of $$('#screen .view')) v.classList.toggle('active', v.id === 'view-' + name);
    if (name) closePanel(true);
  }

  // ---------------------------------------------------------------- auth

  function setAuthMode(mode) {
    state.authMode = mode;
    for (const t of $$('.tab')) t.classList.toggle('active', t.dataset.tab === mode);
    for (const el of $$('.register-only')) el.classList.toggle('hidden', mode !== 'register');
    $('#auth-submit').textContent = mode === 'register' ? 'Create account' : 'Log in';
    $('#auth-password').setAttribute('autocomplete', mode === 'register' ? 'new-password' : 'current-password');
    setMsg('#auth-msg', '');
  }

  function setMsg(sel, text, ok = false) {
    const el = $(sel);
    el.textContent = text || '';
    el.classList.toggle('ok', ok);
  }

  function rulesText() {
    const v = state.config?.validation;
    if (!v) return '';
    return `Username ${v.username.min}-${v.username.max} characters (letters, numbers, _). ` +
      `Password ${v.password.min}+ characters with a letter and a number.`;
  }

  function checkCredentials(username, password, confirm) {
    const v = state.config.validation;
    if (username.length < v.username.min || username.length > v.username.max || !/^[A-Za-z0-9_]+$/.test(username)) {
      return `Username must be ${v.username.min}-${v.username.max} letters, numbers or underscores.`;
    }
    if (password.length < v.password.min) return `Password must be at least ${v.password.min} characters.`;
    if (v.password.requireLetter && !/[A-Za-z]/.test(password)) return 'Password must contain a letter.';
    if (v.password.requireDigit && !/[0-9]/.test(password)) return 'Password must contain a number.';
    if (password !== confirm) return 'Passwords do not match.';
    return null;
  }

  async function submitAuth(ev) {
    ev.preventDefault();
    const username = $('#auth-username').value.trim();
    const password = $('#auth-password').value;
    if (!username || !password) return setMsg('#auth-msg', 'Enter your username and password.');
    if (state.authMode === 'register') {
      const problem = checkCredentials(username, password, $('#auth-confirm').value);
      if (problem) return setMsg('#auth-msg', problem);
    }
    const btn = $('#auth-submit');
    btn.disabled = true;
    setMsg('#auth-msg', state.authMode === 'register' ? 'Creating account...' : 'Checking...', true);
    const res = await rpc(state.authMode === 'register' ? 'auth:register' : 'auth:login', { username, password });
    btn.disabled = false;
    if (!res.ok) {
      let text = res.message || 'Login failed.';
      if (res.details && typeof res.details.attemptsLeft === 'number') text += ` (${res.details.attemptsLeft} attempts left)`;
      setMsg('#auth-msg', text);
      $('#auth-password').value = '';
      $('#auth-confirm').value = '';
      return;
    }
    setMsg('#auth-msg', 'Loading characters...', true);
    $('#auth-password').value = '';
    $('#auth-confirm').value = '';
  }

  function showAuth(payload) {
    state.stage = 'auth';
    state.allowRegistration = payload?.allowRegistration !== false;
    $('.tab[data-tab=register]').classList.toggle('hidden', !state.allowRegistration);
    setAuthMode('login');
    $('#auth-rules').textContent = rulesText();
    showScreen('auth');
    if (payload?.message) setMsg('#auth-msg', payload.message);
    setTimeout(() => $('#auth-username').focus(), 50);
  }

  // ---------------------------------------------------------------- character select

  function formatDate(seconds) {
    if (!seconds) return 'Never played';
    return 'Last played ' + new Date(seconds * 1000).toLocaleDateString();
  }

  function sexLabel(id) {
    const option = (state.config?.sexes || []).find((s) => s.id === id);
    return option ? option.label : id;
  }

  function renderSelect(data) {
    state.select = data;
    const list = $('#char-list');
    list.replaceChildren();
    $('#select-sub').textContent = `${data.characters.length} of ${data.max} character slots used`;
    for (const c of data.characters) {
      list.append(h('div', { class: 'card char-card' },
        h('h3', { text: c.fullName }),
        h('div', { class: 'meta', text: [`${c.age}`, sexLabel(c.sex), c.job && `${c.job}${c.jobGrade ? ' - ' + c.jobGrade : ''}`].filter(Boolean).join(' · ') }),
        c.cash !== undefined && h('div', { class: 'money' },
          h('span', {}, h('b', { text: money(c.cash) }), ' cash'),
          h('span', {}, h('b', { text: money(c.bank) }), ' bank')),
        h('div', { class: 'story', text: c.backstory || '' }),
        h('div', { class: 'meta', text: formatDate(c.lastPlayedAt) }),
        h('div', { class: 'actions' },
          h('button', { class: 'btn primary', type: 'button', text: 'Play', onclick: (e) => playCharacter(c, e.currentTarget) }),
          data.allowDelete && h('button', { class: 'btn danger', type: 'button', text: 'Delete', onclick: () => confirmDelete(c) })),
      ));
    }
    if (data.canCreate) {
      list.append(h('div', { class: 'card char-card new', onclick: showCreate },
        h('div', { class: 'plus', text: '+' }),
        h('div', { text: 'Create a character' })));
    }
  }

  async function playCharacter(c, btn) {
    btn.disabled = true;
    const res = await rpc('characters:select', { id: c.id });
    btn.disabled = false;
    if (!res.ok) return toast(res.message, 'error');
    showScreen('spawning');
  }

  function confirmDelete(c) {
    openModal({
      title: `Delete ${c.fullName}?`,
      text: `This cannot be undone. Type "${c.fullName}" to confirm.`,
      onConfirm: async (value) => {
        const res = await rpc('characters:delete', { id: c.id, confirmName: value });
        if (!res.ok) return res.message;
        renderSelect(res.data.screen);
        toast(`${c.fullName} was deleted.`, 'success');
        return null;
      },
    });
  }

  // ---------------------------------------------------------------- character creation

  function storyCount() {
    const v = state.config.validation.backstory;
    const len = [...$('#create-form [name=backstory]').value.trim()].length;
    $('#story-count').textContent = `${len} / ${v.max} (min ${v.min})`;
  }

  function showCreate() {
    const form = $('#create-form');
    form.reset();
    const age = state.config.validation.age;
    form.age.min = age.min;
    form.age.max = age.max;
    form.age.placeholder = `${age.min}-${age.max}`;
    state.createSex = null;
    const seg = $('#sex-options');
    seg.replaceChildren(...(state.config.sexes || []).map((s) => h('button', {
      type: 'button', text: s.label, 'data-id': s.id,
      onclick: () => {
        state.createSex = s.id;
        for (const b of $$('button', seg)) b.classList.toggle('active', b.dataset.id === s.id);
        setFieldError('sex', '');
      },
    })));
    for (const f of $$('.field', form)) f.classList.remove('invalid');
    for (const e of $$('.field-error', form)) e.textContent = '';
    setMsg('#create-msg', '');
    storyCount();
    showScreen('create');
    setTimeout(() => form.firstName.focus(), 50);
  }

  function setFieldError(name, text) {
    const form = $('#create-form');
    let errEl;
    if (name === 'sex') {
      errEl = $('.field-error[data-for=sex]', form);
    } else {
      const input = form[name];
      if (!input) return;
      errEl = $('.field-error', input.closest('.field'));
      input.closest('.field').classList.toggle('invalid', !!text);
    }
    if (errEl) errEl.textContent = text || '';
  }

  // Mirrors shared/validation.lua for instant feedback; the server re-checks everything.
  function checkNamePart(value, label) {
    const r = state.config.validation.namePart;
    const s = value.trim();
    if (!s) return `${label} is required.`;
    if (/\s/.test(s)) return `${label} cannot contain spaces.`;
    if (s.length < r.min || s.length > r.max) return `${label} must be ${r.min}-${r.max} characters.`;
    if (/[^A-Za-z'-]/.test(s)) return `${label} may only contain letters, hyphens and apostrophes.`;
    if (/^['-]|['-]$|['-]['-]/.test(s)) return `${label}: hyphens and apostrophes must sit between letters.`;
    if ((s.match(/['-]/g) || []).length > r.maxSeparators) return `${label} has too many hyphens or apostrophes.`;
    return null;
  }

  function validateCreate() {
    const form = $('#create-form');
    const v = state.config.validation;
    const errors = {};
    errors.firstName = checkNamePart(form.firstName.value, 'First name');
    errors.lastName = checkNamePart(form.lastName.value, 'Last name');
    const age = Number(form.age.value);
    if (!Number.isInteger(age) || age < v.age.min || age > v.age.max) errors.age = `Age must be ${v.age.min}-${v.age.max}.`;
    if (!state.createSex) errors.sex = 'Choose one.';
    const storyLen = [...form.backstory.value.trim()].length;
    if (storyLen < v.backstory.min || storyLen > v.backstory.max) {
      errors.backstory = `Write ${v.backstory.min}-${v.backstory.max} characters.`;
    }
    for (const k of ['firstName', 'lastName', 'age', 'sex', 'backstory']) setFieldError(k, errors[k]);
    return !Object.values(errors).some(Boolean);
  }

  async function submitCreate(ev) {
    ev.preventDefault();
    if (!validateCreate()) return;
    const form = $('#create-form');
    const btn = $('#create-submit');
    btn.disabled = true;
    setMsg('#create-msg', 'Creating...', true);
    const res = await rpc('characters:create', {
      firstName: form.firstName.value,
      lastName: form.lastName.value,
      age: Number(form.age.value),
      sex: state.createSex,
      backstory: form.backstory.value,
    });
    btn.disabled = false;
    if (!res.ok) {
      setMsg('#create-msg', res.message || 'Could not create the character.');
      if (res.details?.field) setFieldError(res.details.field, res.message);
      return;
    }
    renderSelect(res.data.screen);
    showScreen('select');
    toast(`${res.data.character.fullName} has arrived in the city.`, 'success');
  }

  // ---------------------------------------------------------------- modal

  let modalHandler = null;

  function openModal({ title, text, onConfirm }) {
    $('#modal-title').textContent = title;
    $('#modal-text').textContent = text;
    $('#modal-input').value = '';
    setMsg('#modal-msg', '');
    modalHandler = onConfirm;
    $('#modal').classList.remove('hidden');
    setTimeout(() => $('#modal-input').focus(), 50);
  }

  function closeModal() {
    $('#modal').classList.add('hidden');
    modalHandler = null;
  }

  async function confirmModal() {
    if (!modalHandler) return closeModal();
    const btn = $('#modal-confirm');
    btn.disabled = true;
    const problem = await modalHandler($('#modal-input').value);
    btn.disabled = false;
    if (problem) setMsg('#modal-msg', problem);
    else closeModal();
  }

  // ---------------------------------------------------------------- panels

  const panels = {
    inventory: { title: 'Inventory', render: renderInventory },
    shop: { title: 'Shop', render: renderShop },
    settings: { title: 'Settings', render: renderSettings },
  };

  function openPanel(name, data) {
    const p = panels[name];
    if (!p || state.stage !== 'playing') return;
    state.panel = name;
    $('#panel-title').textContent = data?.label || p.title;
    $('#panel').classList.remove('hidden');
    $('#panel-body').replaceChildren(h('div', { class: 'empty', text: 'Loading...' }));
    p.render(data);
  }

  function closePanel(silent) {
    if (!state.panel) return;
    state.panel = null;
    $('#panel').classList.add('hidden');
    if (!silent) post('close');
  }

  async function renderInventory() {
    const res = await rpc('inventory:get');
    if (state.panel !== 'inventory') return;
    const body = $('#panel-body');
    if (!res.ok) return body.replaceChildren(h('div', { class: 'empty', text: res.message }));
    const inv = res.data;
    const rows = inv.items.map((it) => h('div', { class: 'list-row' },
      h('div', { class: 'grow' },
        h('div', { text: `${it.label} × ${it.count}` }),
        h('div', { class: 'sub', text: it.description })),
      it.usable && h('button', { class: 'btn small', type: 'button', text: 'Use', onclick: () => itemAction('inventory:use', { item: it.name }) }),
      h('button', { class: 'btn small ghost', type: 'button', text: 'Discard', onclick: () => itemAction('inventory:discard', { item: it.name, count: 1 }) })));
    const pct = Math.min(100, Math.round((inv.weight / inv.maxWeight) * 100));
    body.replaceChildren(
      rows.length ? h('div', { class: 'list' }, rows) : h('div', { class: 'empty', text: 'Your pockets are empty.' }),
      h('div', { class: 'stat-line' }, h('span', { text: 'Weight' }), h('span', { text: `${(inv.weight / 1000).toFixed(1)} / ${(inv.maxWeight / 1000).toFixed(1)} kg` })),
      h('div', { class: 'bar' }, h('i', { style: `width:${pct}%` })));
  }

  async function itemAction(name, payload) {
    const res = await rpc(name, payload);
    if (!res.ok) return toast(res.message, 'error');
    if (res.data?.message) toast(res.data.message, 'success');
    if (state.panel === 'inventory') renderInventory();
  }

  function renderShop(shop) {
    if (!shop) return;
    const body = $('#panel-body');
    const pay = shop.payWith === 'bank' ? 'bank' : 'cash';
    const rows = shop.items.map((it) => {
      const qty = h('input', { type: 'number', min: '1', max: '100', value: '1' });
      const count = () => Math.max(1, Math.min(100, parseInt(qty.value, 10) || 1));
      const owned = shop.owned?.[it.item] || 0;
      return h('div', { class: 'list-row' },
        h('div', { class: 'grow' },
          h('div', { text: it.label }),
          h('div', { class: 'sub', text: [it.buy && `Buy ${money(it.buy)}`, it.sell && `Sell ${money(it.sell)}`, `You have ${owned}`].filter(Boolean).join(' · ') })),
        qty,
        it.buy && h('button', { class: 'btn small primary', type: 'button', text: 'Buy', onclick: () => trade('shops:buy', shop.id, it.item, count()) }),
        it.sell && h('button', { class: 'btn small', type: 'button', text: 'Sell', disabled: owned < 1, onclick: () => trade('shops:sell', shop.id, it.item, count()) }));
    });
    body.replaceChildren(
      h('div', { class: 'stat-line' }, h('span', { text: `Paying with ${pay}` }), h('span', { text: `${money(shop.balance?.[pay])} available` })),
      h('div', { class: 'list' }, rows));
  }

  async function trade(name, shopId, item, count) {
    const res = await rpc(name, { shopId, item, count });
    if (!res.ok) return toast(res.message, 'error');
    toast(res.data.message, 'success');
    if (state.panel === 'shop' && res.data.shop) renderShop(res.data.shop);
  }

  function renderSettings() {
    const body = $('#panel-body');
    const s = { scale: 1, hudPosition: state.config.ui.hud.position, hudVisible: true, accent: state.config.ui.theme.accent, ...state.settings };
    const sections = [];

    if (state.config.ui.allowPlayerCustomization) {
      const scale = h('input', { type: 'range', min: '0.75', max: '1.5', step: '0.05', value: String(s.scale) });
      const scaleLabel = h('em', { class: 'muted', text: `${Math.round(s.scale * 100)}%` });
      scale.addEventListener('input', () => { scaleLabel.textContent = `${Math.round(scale.value * 100)}%`; });
      const position = h('select', {}, ['top-left', 'top-right', 'bottom-left', 'bottom-right'].map((p) =>
        h('option', { value: p, selected: p === s.hudPosition, text: p.replace('-', ' ') })));
      const visible = h('select', {}, h('option', { value: '1', text: 'Shown', selected: s.hudVisible !== false }), h('option', { value: '0', text: 'Hidden', selected: s.hudVisible === false }));
      const accent = h('input', { type: 'color', value: s.accent });
      sections.push(h('div', { class: 'panel-section' },
        h('h3', { text: 'Interface' }),
        h('label', { class: 'field' }, h('span', {}, 'Scale ', scaleLabel), scale),
        h('div', { class: 'row' },
          h('label', { class: 'field' }, h('span', { text: 'HUD corner' }), position),
          h('label', { class: 'field' }, h('span', { text: 'HUD' }), visible)),
        h('label', { class: 'field' }, h('span', { text: 'Accent colour' }), accent),
        h('div', { class: 'row' },
          h('button', { class: 'btn primary', type: 'button', text: 'Save', onclick: () => saveSettings({ scale: Number(scale.value), hudPosition: position.value, hudVisible: visible.value === '1', accent: accent.value }) }),
          h('button', { class: 'btn ghost', type: 'button', text: 'Reset', onclick: () => saveSettings({}) }))));
    }

    const current = h('input', { type: 'password', maxlength: '72' });
    const next = h('input', { type: 'password', maxlength: '72' });
    const pwMsg = h('p', { class: 'msg' });
    sections.push(h('div', { class: 'panel-section' },
      h('h3', { text: 'Account' }),
      h('label', { class: 'field' }, h('span', { text: 'Current password' }), current),
      h('label', { class: 'field' }, h('span', { text: 'New password' }), next),
      pwMsg,
      h('button', {
        class: 'btn', type: 'button', text: 'Change password',
        onclick: async () => {
          pwMsg.classList.remove('ok');
          pwMsg.textContent = 'Saving...';
          const res = await rpc('auth:changePassword', { currentPassword: current.value, newPassword: next.value });
          pwMsg.textContent = res.ok ? 'Password changed.' : res.message;
          pwMsg.classList.toggle('ok', !!res.ok);
          if (res.ok) { current.value = ''; next.value = ''; }
        },
      })));

    sections.push(h('div', { class: 'panel-section' },
      h('h3', { text: 'Character' }),
      h('button', {
        class: 'btn', type: 'button', text: 'Switch character',
        onclick: async () => {
          const res = await rpc('characters:switch');
          if (!res.ok) toast(res.message, 'error');
        },
      })));

    body.replaceChildren(...sections);
  }

  function saveSettings(next) {
    state.settings = next;
    post('settings', next);
    document.documentElement.style.setProperty('--accent', next.accent || state.config.ui.theme.accent);
    applyTheme();
    toast('Settings saved.', 'success');
  }

  // ---------------------------------------------------------------- HUD

  function renderHud() {
    const cfg = state.config?.ui?.hud;
    const hud = $('#hud');
    if (!cfg) return;
    const show = cfg.enabled && state.stage === 'playing' && state.settings.hudVisible !== false && !state.hudHidden;
    hud.classList.toggle('hidden', !show);
    hud.className = hud.className.replace(/\b(top|bottom)-(left|right)\b/g, '').trim() + ' ' + (state.settings.hudPosition || cfg.position);
    const d = state.hud;
    $('#hud-name').textContent = cfg.showName ? (d.name || '') : '';
    $('#hud-job').textContent = cfg.showJob && d.job ? `${d.job}${d.jobGrade ? ' - ' + d.jobGrade : ''}` : '';
    $('#hud-duty').className = d.onDuty ? 'on' : '';
    $('#hud-duty').classList.toggle('hidden', !cfg.showJob || !d.job);
    $('#hud-cash').textContent = cfg.showCash && d.cash !== undefined ? money(d.cash) : '';
    $('#hud-bank').textContent = cfg.showBank && d.bank !== undefined ? 'Bank ' + money(d.bank) : '';
  }

  // ---------------------------------------------------------------- messages from Lua

  const handlers = {
    'init': (p) => {
      state.config = p;
      state.settings = p.settings || {};
      applyTheme();
    },
    'auth:show': showAuth,
    'characters:show': (p) => {
      state.stage = 'select';
      state.hud = {};
      renderSelect(p);
      showScreen('select');
    },
    'characters:spawning': () => showScreen('spawning'),
    'characters:hide': () => {
      state.stage = 'playing';
      showScreen(null);
      renderHud();
    },
    'panel:open': (p) => openPanel(p.panel, p.data),
    'panel:close': () => closePanel(true),
    'hud:update': (p) => { Object.assign(state.hud, p); renderHud(); },
    'hud:visible': () => renderHud(),
    'hud:toggle': () => { state.hudHidden = !state.hudHidden; renderHud(); },
    'toast': (p) => toast(p.message, p.kind),
    'inventory:refresh': () => { if (state.panel === 'inventory') renderInventory(); },
  };

  window.addEventListener('message', (ev) => {
    const msg = ev.data;
    if (!msg || typeof msg !== 'object' || !handlers[msg.type]) return;
    if (msg.type !== 'init' && !state.config) return;
    handlers[msg.type](msg.payload || {});
  });

  // ---------------------------------------------------------------- wiring

  for (const t of $$('.tab')) t.addEventListener('click', () => setAuthMode(t.dataset.tab));
  $('#auth-form').addEventListener('submit', submitAuth);
  $('#create-form').addEventListener('submit', submitCreate);
  $('#create-form [name=backstory]').addEventListener('input', storyCount);
  $('#btn-create-back').addEventListener('click', () => showScreen('select'));
  $('#btn-logout').addEventListener('click', () => rpc('auth:logout'));
  $('#panel-close').addEventListener('click', () => closePanel());
  $('#modal-cancel').addEventListener('click', closeModal);
  $('#modal-confirm').addEventListener('click', confirmModal);
  $('#modal-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') confirmModal(); });

  window.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return;
    if (!$('#modal').classList.contains('hidden')) return closeModal();
    if (state.panel) return closePanel();
    if (state.stage === 'select' && $('#view-create').classList.contains('active')) showScreen('select');
  });

  // ---------------------------------------------------------------- dev mock

  const Mock = {
    chars: [
      { id: 1, firstName: 'Ava', lastName: 'Morales', fullName: 'Ava Morales', age: 29, sex: 'female', job: 'Police Department', jobGrade: 'Officer', cash: 420, bank: 8150, backstory: 'Grew up in the eastern projects and joined the academy to change things from the inside.', lastPlayedAt: 1765843200 },
    ],
    emit(type, payload, delay = 150) { setTimeout(() => window.postMessage({ type, payload }, '*'), delay); },
    screen() { return { characters: this.chars, max: 3, canCreate: this.chars.length < 3, allowDelete: true }; },
    async post(name, data) {
      if (name !== 'rpc') return { ok: true };
      const p = data.payload || {};
      switch (data.name) {
        case 'auth:login':
        case 'auth:register':
          this.emit('characters:show', this.screen(), 400);
          return { ok: true, data: { username: p.username } };
        case 'auth:logout': this.emit('auth:show', {}); return { ok: true };
        case 'characters:create': {
          const c = { id: Date.now(), firstName: p.firstName, lastName: p.lastName, fullName: `${p.firstName} ${p.lastName}`, age: p.age, sex: p.sex, backstory: p.backstory, job: 'Unemployed', jobGrade: 'Civilian', cash: 500, bank: 2500, lastPlayedAt: 0 };
          this.chars.push(c);
          return { ok: true, data: { character: c, screen: this.screen() } };
        }
        case 'characters:delete':
          this.chars = this.chars.filter((c) => c.id !== p.id);
          return { ok: true, data: { screen: this.screen() } };
        case 'characters:select': {
          const c = this.chars.find((x) => x.id === p.id);
          this.emit('characters:hide', {}, 900);
          this.emit('hud:update', { name: c.fullName, job: c.job, jobGrade: c.jobGrade, cash: c.cash, bank: c.bank, onDuty: true }, 950);
          this.emit('toast', { message: 'Dev mode: open panels with the buttons in the corner.', kind: 'info' }, 1200);
          setTimeout(() => Mock.devBar(), 1000);
          return { ok: true, data: c };
        }
        case 'characters:switch': this.emit('characters:show', this.screen()); return { ok: true };
        case 'inventory:get':
          return { ok: true, data: { items: [{ name: 'bread', label: 'Bread', count: 3, weight: 250, usable: true, description: 'A fresh loaf.' }, { name: 'phone', label: 'Phone', count: 1, weight: 200, usable: false, description: 'A prepaid smartphone.' }], weight: 950, maxWeight: 25000 } };
        case 'inventory:use': return { ok: true, data: { message: 'Used item.' } };
        case 'shops:buy': case 'shops:sell': return { ok: true, data: { message: 'Done (mock).' } };
        default: return { ok: true, data: {} };
      }
    },
    devBar() {
      if ($('#devbar')) return;
      const bar = h('div', { id: 'devbar', style: 'position:absolute;left:18px;top:18px;display:flex;gap:6px' },
        ['inventory', 'shop', 'settings'].map((p) => h('button', {
          class: 'btn small', type: 'button', text: p,
          onclick: () => handlers['panel:open']({ panel: p, data: p === 'shop' ? { id: 'general', label: '24/7 Supermarket', payWith: 'cash', balance: { cash: 420, bank: 8150 }, owned: { bread: 3 }, items: [{ item: 'bread', label: 'Bread', buy: 6, sell: 2 }, { item: 'coffee', label: 'Coffee', buy: 5 }] } : null }),
        })));
      $('#app').append(bar);
    },
    boot() {
      document.body.style.background = 'linear-gradient(135deg, #3a4357, #1d2230)';
      this.emit('init', {
        serverName: 'My Roleplay Server', currency: '$', settings: {},
        ui: {
          branding: { title: 'My Roleplay Server', tagline: 'A text-driven roleplay community', footer: 'Dev preview - mock data' },
          theme: {}, hud: { enabled: true, position: 'bottom-right', showName: true, showJob: true, showCash: true, showBank: true },
          allowPlayerCustomization: true, toastMs: 4500,
        },
        validation: { username: { min: 3, max: 20 }, password: { min: 8, max: 72, requireLetter: true, requireDigit: true }, namePart: { min: 2, max: 16, maxSeparators: 2 }, age: { min: 18, max: 90 }, backstory: { min: 30, max: 1500 } },
        sexes: [{ id: 'male', label: 'Male' }, { id: 'female', label: 'Female' }],
      }, 0);
      this.emit('auth:show', { allowRegistration: true }, 50);
    },
  };

  if (DEV) Mock.boot();
  else post('ready');
})();
