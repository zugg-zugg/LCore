// lcore-core web UI. Talks to client Lua via NUI messages (in) and fetch callbacks (out).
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
    const title = ui.branding?.title || state.config.serverName || '';
    $('#brand-title').textContent = title;
    // A logo replaces the title text (the title stays as its alt text).
    const logo = $('#brand-logo');
    if (ui.branding?.logo) {
      logo.src = ui.branding.logo;
      logo.alt = title;
    }
    logo.classList.toggle('hidden', !ui.branding?.logo);
    $('#brand-title').classList.toggle('hidden', !!ui.branding?.logo);
    $('#brand-tagline').textContent = ui.branding?.tagline || '';
    $('#brand-kicker').textContent = ui.branding?.kicker || '';
    $('#brand-intro').textContent = ui.branding?.intro || '';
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

  // Every loading/login screen change is written to F8 (client/nui.lua 'uiLog') to trace
  // what the page did and why.
  function uiLog(text) { if (!DEV) post('uiLog', { text: String(text).slice(0, 200) }); }

  function showScreen(name) {
    uiLog(`screen ${$('#screen').dataset.view || 'none'} -> ${name || 'none'} (stage ${state.stage || '?'})`);
    $('#screen').classList.toggle('hidden', !name);
    $('#screen').dataset.view = name || '';
    for (const v of $$('#screen .view')) v.classList.toggle('active', v.id === 'view-' + name);
    if (name) closePanel(true);
  }

  // ---------------------------------------------------------------- auth

  function setAuthMode(mode) {
    state.authMode = mode;
    for (const t of $$('.tab')) t.classList.toggle('active', t.dataset.tab === mode);
    for (const el of $$('.register-only')) el.classList.toggle('hidden', mode !== 'register');
    $('#auth-submit').textContent = mode === 'register' ? 'Create account' : 'Log in';
    $('#auth-heading').textContent = mode === 'register' ? 'Create your account' : 'Welcome back';
    const sw = $('#auth-switch');
    if (state.allowRegistration) {
      const other = mode === 'register' ? 'login' : 'register';
      sw.replaceChildren(
        mode === 'register' ? 'Already have an account? ' : 'New here? ',
        h('button', { type: 'button', class: 'link', text: mode === 'register' ? 'Log in' : 'Create an account', onclick: () => setAuthMode(other) }),
      );
    } else {
      sw.replaceChildren();
    }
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
    saveRememberedUsername(username);
    $('#auth-password').value = '';
    $('#auth-confirm').value = '';
  }

  // "Remember username": only the name is kept, on this computer (client KVP via Lua).
  function rememberEnabled() { return !!state.config?.ui?.login?.rememberUsername; }

  function saveRememberedUsername(username) {
    if (!rememberEnabled()) return;
    const remember = $('#auth-remember').checked;
    state.rememberedUsername = remember ? username : null;
    post('rememberUsername', { username, remember });
  }

  function setReveal(on) {
    const btn = $('#auth-reveal');
    $('#auth-password').type = on ? 'text' : 'password';
    btn.setAttribute('aria-pressed', String(on));
    btn.setAttribute('aria-label', on ? 'Hide password' : 'Show password');
  }

  function showAuth(payload) {
    state.stage = 'auth';
    state.allowRegistration = payload?.allowRegistration !== false;
    $('.tab[data-tab=register]').classList.toggle('hidden', !state.allowRegistration);
    setAuthMode('login');
    $('#auth-rules').textContent = rulesText();
    setReveal(false);
    const remembered = rememberEnabled() ? state.rememberedUsername : null;
    $('#auth-remember-row').classList.toggle('hidden', !rememberEnabled());
    $('#auth-remember').checked = remembered ? true : state.config?.ui?.login?.rememberByDefault !== false;
    if (remembered) $('#auth-username').value = remembered;
    showScreen('auth');
    if (payload?.message) setMsg('#auth-msg', payload.message);
    setTimeout(() => $(remembered ? '#auth-password' : '#auth-username').focus(), 50);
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
      const status = c.status || 'active';
      list.append(h('div', { class: 'card char-card' },
        h('h3', { text: c.fullName }),
        status !== 'active' && h('div', { class: `status ${status}`, text: status === 'pending' ? 'Waiting for approval' : 'Denied' }),
        status === 'denied' && c.reviewNote && h('div', { class: 'note', text: c.reviewNote }),
        h('div', { class: 'meta', text: [`${c.age}`, sexLabel(c.sex), c.job && `${c.job}${c.jobGrade ? ' - ' + c.jobGrade : ''}`].filter(Boolean).join(' · ') }),
        c.cash !== undefined && h('div', { class: 'money' },
          h('span', {}, h('b', { text: money(c.cash) }), ' cash'),
          h('span', {}, h('b', { text: money(c.bank) }), ' bank')),
        h('div', { class: 'story', text: c.backstory || '' }),
        h('div', { class: 'meta', text: formatDate(c.lastPlayedAt) }),
        h('div', { class: 'actions' },
          h('button', { class: 'btn primary', type: 'button', text: 'Play', disabled: status !== 'active', onclick: (e) => playCharacter(c, e.currentTarget) }),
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
    showScreen('spawning');
    const res = await rpc('characters:select', { id: c.id });
    btn.disabled = false;
    if (!res.ok) {
      if (state.stage !== 'playing') showScreen('select');
      return toast(res.message, 'error');
    }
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

  // Identity details, descriptions and marks (from Dashing's dashing_characters). A part that
  // config/core.lua switches off is hidden and not sent.
  const charCfg = () => state.config.characters || {};
  const partOn = (key) => { const p = charCfg()[key]; return !!p && p.enabled !== false; };

  function textCount(name) {
    const p = charCfg()[name];
    const el = $(`[data-count=${name}]`);
    if (!p || !el) return;
    el.textContent = `${[...$('#create-form')[name].value.trim()].length} / ${p.max}`;
  }

  function attrCount() {
    const a = charCfg().attributes;
    const n = $$('#attr-list .attr-row').length;
    $('#attr-count').textContent = a ? `${n} / ${a.max}` : '';
    $('#btn-attr-add').disabled = !a || n >= a.max;
  }

  function addAttribute(at = {}) {
    const a = charCfg().attributes;
    if (!a || $$('#attr-list .attr-row').length >= a.max) return null;
    const kind = h('select', { name: 'attrKind' }, ...a.kinds.map((k) => h('option', { value: k, text: k })));
    if (at.kind) kind.value = at.kind;
    const row = h('div', { class: 'attr-row' },
      kind,
      h('input', { name: 'attrLocation', maxlength: a.locationMax, placeholder: 'Where', value: at.location || '' }),
      h('input', { name: 'attrText', maxlength: a.textMax, placeholder: 'What people notice', value: at.text || '' }),
      h('label', { class: 'check', title: 'Shown on /examine' },
        h('input', { type: 'checkbox', name: 'attrVisible', checked: at.visible !== false }), 'Visible'),
      h('button', { class: 'remove', type: 'button', title: 'Remove', text: '×', onclick: () => { row.remove(); attrCount(); } }));
    $('#attr-list').append(row);
    attrCount();
    return row;
  }

  function readAttributes() {
    return $$('#attr-list .attr-row').map((r) => ({
      kind: $('[name=attrKind]', r).value,
      location: $('[name=attrLocation]', r).value,
      text: $('[name=attrText]', r).value,
      visible: $('[name=attrVisible]', r).checked,
    })).filter((a) => a.text.trim() !== '');
  }

  function setupParts(form) {
    const cc = charCfg();
    for (const el of $$('[data-part]', form)) {
      const part = el.dataset.part;
      const on = part === 'looks'
        ? ['shortDescription', 'longDescription', 'attributes'].some(partOn)
        : partOn(part);
      el.classList.toggle('hidden-part', !on);
    }
    if (partOn('nationality')) {
      const n = cc.nationality;
      form.nationality.replaceChildren(
        h('option', { value: '', text: n.required ? 'Choose...' : 'Not given' }),
        ...n.options.map((o) => h('option', { value: o, text: o })));
    }
    for (const key of ['height', 'weight']) {
      if (!partOn(key)) continue;
      const m = cc[key];
      form[key].min = m.min;
      form[key].max = m.max;
      form[key].value = m.default ?? '';
      $('.unit', form[key].closest('.field')).textContent = m.unit;
    }
    for (const key of ['shortDescription', 'longDescription']) {
      if (partOn(key)) form[key].maxLength = cc[key].max;
    }
    $('#attr-list').replaceChildren();
    attrCount();
    textCount('shortDescription');
    textCount('longDescription');
  }

  // Creating a character goes step by step; after the last one the look is chosen in the
  // world (lcore-appearance's creator), before the character is let loose.
  const CREATE_STEPS = [['identity', 'Identity', 'Who they are'], ['looks', 'Looks', 'What others notice'], ['story', 'Story', 'Where they come from']];
  const STEP_FIELDS = {
    identity: ['firstName', 'lastName', 'age', 'sex', 'nationality', 'height', 'weight'],
    looks: ['shortDescription', 'longDescription', 'attributes'],
    story: ['backstory'],
  };

  function createSteps() {
    return CREATE_STEPS.filter(([id]) => id !== 'looks' || ['shortDescription', 'longDescription', 'attributes'].some(partOn));
  }

  function goStep(i) {
    const steps = createSteps();
    state.createStep = Math.max(0, Math.min(steps.length - 1, i));
    const [id, , sub] = steps[state.createStep];
    for (const el of $$('.create-step')) el.classList.toggle('active', el.dataset.step === id);
    $('#create-steps').replaceChildren(...steps.map(([sid, label], n) => h('button', {
      type: 'button', text: `${n + 1}. ${label}`,
      class: [n === state.createStep ? 'active' : '', n < state.createStep ? 'done' : ''].join(' ').trim(),
      onclick: () => { if (n < state.createStep || validateCreate(steps[state.createStep][0])) goStep(n); },
    })));
    $('#create-step-sub').textContent = `Step ${state.createStep + 1} of ${steps.length} \u00B7 ${sub}`;
    const last = state.createStep === steps.length - 1;
    $('#create-prev').style.visibility = state.createStep === 0 ? 'hidden' : 'visible';
    $('#create-next').classList.toggle('hidden', last);
    $('#create-submit').classList.toggle('hidden', !last);
    setMsg('#create-msg', '');
    $('#create-form').scrollTop = 0;
  }

  function nextStep() {
    const steps = createSteps();
    if (!validateCreate(steps[state.createStep][0])) return;
    goStep(state.createStep + 1);
  }

  function showCreate() {
    const form = $('#create-form');
    form.reset();
    setupParts(form);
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
    goStep(0);
    showScreen('create');
    setTimeout(() => form.firstName.focus(), 50);
  }

  function setFieldError(name, text) {
    const form = $('#create-form');
    let errEl;
    if (name === 'sex' || name === 'attributes') {
      errEl = $(`.field-error[data-for=${name}]`, form);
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

  // stepId: check only that step's fields (the server re-checks everything).
  function validateCreate(stepId) {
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
    const cc = charCfg();
    if (partOn('nationality') && cc.nationality.required && !form.nationality.value) errors.nationality = 'Choose one.';
    for (const key of ['height', 'weight']) {
      if (!partOn(key)) continue;
      const m = cc[key];
      const n = Number(form[key].value);
      if (!Number.isInteger(n) || n < m.min || n > m.max) errors[key] = `${m.min}-${m.max} ${m.unit}.`;
    }
    for (const key of ['shortDescription', 'longDescription']) {
      if (partOn(key) && [...form[key].value.trim()].length > cc[key].max) errors[key] = `At most ${cc[key].max} characters.`;
    }
    const keys = stepId ? STEP_FIELDS[stepId] : Object.values(STEP_FIELDS).flat();
    for (const k of keys) setFieldError(k, errors[k]);
    if (!stepId) {
      const steps = createSteps();
      const bad = steps.findIndex(([id]) => STEP_FIELDS[id].some((k) => errors[k]));
      if (bad >= 0) { goStep(bad); for (const k of STEP_FIELDS[steps[bad][0]]) setFieldError(k, errors[k]); return false; }
      return true;
    }
    return !keys.some((k) => errors[k]);
  }

  async function submitCreate(ev) {
    ev.preventDefault();
    if (state.createStep < createSteps().length - 1) return nextStep();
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
      nationality: partOn('nationality') ? form.nationality.value || undefined : undefined,
      height: partOn('height') ? Number(form.height.value) : undefined,
      weight: partOn('weight') ? Number(form.weight.value) : undefined,
      shortDescription: partOn('shortDescription') ? form.shortDescription.value : undefined,
      longDescription: partOn('longDescription') ? form.longDescription.value : undefined,
      attributes: partOn('attributes') ? readAttributes() : undefined,
      backstory: form.backstory.value,
    });
    btn.disabled = false;
    if (!res.ok) {
      setMsg('#create-msg', res.message || 'Could not create the character.');
      if (res.details?.field) {
        const steps = createSteps();
        const at = steps.findIndex(([id]) => STEP_FIELDS[id].includes(res.details.field));
        if (at >= 0) goStep(at);
        setFieldError(res.details.field, res.message);
        setMsg('#create-msg', res.message || 'Could not create the character.');
      }
      return;
    }
    renderSelect(res.data.screen);
    if (res.data.character.status === 'pending') {
      showScreen('select');
      toast(`${res.data.character.fullName} is waiting for staff approval.`, 'info');
      return;
    }
    // Straight on to choosing their look.
    showScreen('spawning');
    const play = await rpc('characters:select', { id: res.data.character.id });
    if (!play.ok && state.stage !== 'playing') {
      showScreen('select');
      toast(play.message || 'Could not load the character.', 'error');
    }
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
    const s = { scale: 1, hudPosition: state.config.ui.hud.position, hudVisible: true, accent: themeAccent(), ...state.settings };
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
          h('button', { class: 'btn primary', type: 'button', text: 'Save', onclick: () => saveSettings({ scale: Number(scale.value), hudPosition: position.value, hudVisible: visible.value === '1', accent: accent.value.toLowerCase() === themeAccent().toLowerCase() ? undefined : accent.value }) }),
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

  // The accent the page starts from: the server's (config/ui.lua theme.accent), else the
  // kit's pink for the current light/dark theme.
  function themeAccent() {
    const fromConfig = state.config.ui.theme?.accent;
    if (/^#[0-9a-f]{6}$/i.test(fromConfig || '')) return fromConfig;
    const pink = getComputedStyle(document.documentElement).getPropertyValue('--lc-pink').trim();
    return /^#[0-9a-f]{6}$/i.test(pink) ? pink : '#ff7eb6';
  }

  function saveSettings(next) {
    state.settings = next;
    post('settings', next);
    const root = document.documentElement.style;
    root.removeProperty('--accent');
    if (state.config.ui.theme?.accent) root.setProperty('--accent', state.config.ui.theme.accent);
    applyTheme();
    toast('Settings saved.', 'success');
  }

  // ---------------------------------------------------------------- HUD

  function renderHud() {
    const cfg = state.config?.ui?.hud;
    const hud = $('#hud');
    if (!cfg) return;
    const show = cfg.enabled && state.stage === 'playing' && state.settings.hudVisible !== false && !state.hudHidden && !state.creatorOpen;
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

  // ---------------------------------------------------------------- appearance creator
  // The menu only keeps the choices; client/appearance.lua dresses the ped and moves the
  // camera, and the server checks everything again when the look is saved.

  const CAMERAS = [['face', 'Face'], ['upper', 'Upper body'], ['legs', 'Legs'], ['feet', 'Feet'], ['full', 'Full body']];

  const cr = {
    open: false,
    opts: null,
    section: null,
    model: null,     // chosen person (model key), null = the current person
    choices: {},     // slot hex -> item hash, 0 = none; a missing slot keeps the person's own
    past: [],
    future: [],
    misfit: new Set(),
    busy: false,
    angle: 0,
    previewTimer: null,
    filter: { age: 'all', build: 'all' },
    body: {},
    bodyNames: null,
    dragging: false,
  };

  const AGES = [['all', 'Any age'], ['young', 'Young'], ['middle', 'Middle-aged'], ['older', 'Older'], ['adult', 'Adult']];
  const BUILDS = [['all', 'Any build'], ['average', 'Average'], ['heavy', 'Heavy'], ['athletic', 'Athletic']];
  const labelOf = (list, id) => (list.find(([k]) => k === id) || [id, id])[1];

  const creatorPost = (action, data) => post('creator', { action, ...(data || {}) });

  function crSections() {
    const list = [];
    if (cr.opts.people.length) list.push({ id: 'person', label: 'Person' });
    if (cr.opts.body) list.push({ id: 'body', label: 'Body' });
    return list.concat(cr.opts.sections);
  }

  function crSnapshot() { return { model: cr.model, choices: { ...cr.choices }, body: { ...cr.body } }; }

  // Body sliders go to the game straight away (at most every 60 ms), without a full preview.
  let bodySent = 0, bodyTimer = null;
  function crBody() {
    const send = () => { bodySent = performance.now(); bodyTimer = null; creatorPost('body', { body: cr.body }); };
    const wait = 60 - (performance.now() - bodySent);
    if (wait <= 0) { clearTimeout(bodyTimer); send(); } else if (!bodyTimer) bodyTimer = setTimeout(send, wait);
  }

  function crReroll() {
    const other = cr.opts.people.find((p) => p.key !== cr.model);
    creatorPost('reroll', { model: cr.model, choices: cr.choices, other: other ? other.key : undefined });
  }

  function crChange(fn) {
    cr.past.push(crSnapshot());
    if (cr.past.length > 100) cr.past.shift();
    cr.future = [];
    fn();
    crAfterChange();
  }

  function crAfterChange() {
    renderCreator();
    crBody();
    clearTimeout(cr.previewTimer);
    // Wait for the clicking to settle: the game takes a moment to dress the character.
    cr.previewTimer = setTimeout(() => creatorPost('preview', { model: cr.model, choices: cr.choices }), 250);
  }

  function crUndo() {
    if (!cr.past.length) return;
    cr.future.push(crSnapshot());
    Object.assign(cr, cr.past.pop());
    crAfterChange();
  }

  function crRedo() {
    if (!cr.future.length) return;
    cr.past.push(crSnapshot());
    Object.assign(cr, cr.future.pop());
    crAfterChange();
  }

  // One row of choices: the arrows step through `values`, the grid jumps to one.
  // `nowText` labels the current value when it is not among `values` (filtered out).
  function crPicker({ title, values, current, onPick, misfit, nowText }) {
    const found = values.findIndex((v) => v.value === current);
    const step = (d) => {
      if (!values.length) return;
      const from = found < 0 ? (d > 0 ? -1 : 0) : found;
      onPick(values[(from + d + values.length) % values.length].value);
    };
    const now = found >= 0 ? (values[found].long || values[found].label) : (nowText || '');
    return h('div', { class: 'cr-slot' },
      h('div', { class: 'cr-slot-head' },
        h('h3', { text: title }),
        h('button', { type: 'button', class: 'cr-step', text: '\u2039', 'aria-label': 'Previous', onclick: () => step(-1) }),
        h('span', { class: 'now', text: now }),
        h('button', { type: 'button', class: 'cr-step', text: '\u203A', 'aria-label': 'Next', onclick: () => step(1) })),
      misfit ? h('p', { class: 'cr-misfit', text: 'This does not fit this person, so it is not shown. Pick another.' }) : null,
      h('div', { class: 'cr-grid' }, values.map((v) => h('button', {
        type: 'button',
        class: [v.value === current ? 'active' : '', v.wide ? 'wide' : ''].join(' ').trim(),
        text: v.label,
        title: v.long || v.label,
        onclick: () => onPick(v.value),
      }))));
  }

  function renderCreator() {
    if (!cr.open) return;
    $('#cr-undo').disabled = !cr.past.length;
    $('#cr-redo').disabled = !cr.future.length;
    const sections = crSections();
    if (!sections.some((s) => s.id === cr.section)) cr.section = sections[0]?.id;
    $('#cr-rail').replaceChildren(...sections.map((s) => h('button', {
      type: 'button', class: s.id === cr.section ? 'active' : '', text: s.label,
      onclick: () => { cr.section = s.id; renderCreator(); },
    })));
    const section = sections.find((s) => s.id === cr.section);
    $('#cr-title').textContent = section ? section.label : 'Appearance';
    const body = $('#cr-body');
    if (!section) {
      body.replaceChildren(h('p', { class: 'cr-note', text: 'Nothing to choose yet: the server has no appearance data. An admin can collect it with /lab dump.' }));
      return;
    }
    if (section.id === 'body') {
      const b = cr.opts.body;
      const pct = (v) => Math.round((v || 0) * 100);
      const groups = b.groups.map((g) => {
        const rows = g.controls.filter(([name]) => !cr.bodyNames || cr.bodyNames[name]).map(([name, label]) => {
          const out = h('span', { class: 'now', text: `${pct(cr.body[name]) > 0 ? '+' : ''}${pct(cr.body[name])}` });
          const input = h('input', {
            type: 'range', min: pct(b.min), max: pct(b.max), step: 1, value: pct(cr.body[name]), 'aria-label': label,
            onpointerdown: () => {
              if (cr.dragging) return;
              cr.dragging = true;
              cr.past.push(crSnapshot());
              if (cr.past.length > 100) cr.past.shift();
              cr.future = [];
              $('#cr-undo').disabled = false;
            },
            oninput: (e) => {
              const v = Number(e.target.value) / 100;
              if (v) cr.body[name] = v; else delete cr.body[name];
              out.textContent = `${v > 0 ? '+' : ''}${e.target.value}`;
              crBody();
            },
          });
          return h('label', { class: 'cr-body-row' }, h('span', { text: label }), input, out);
        });
        return rows.length ? h('div', { class: 'cr-slot' }, h('div', { class: 'cr-slot-head' }, h('h3', { text: g.label })), rows) : null;
      });
      body.replaceChildren(
        h('p', { class: 'cr-note', text: 'Height and weight from your character already shape the body. These go on top.' }),
        ...groups.filter(Boolean),
        h('button', { type: 'button', class: 'btn ghost small', text: 'Reset body', onclick: () => crChange(() => { cr.body = {}; }) }));
      return;
    }
    if (section.id === 'person') {
      const people = cr.opts.people;
      const describe = (p) => `${p.label} \u00B7 ${labelOf(AGES, p.age)}${p.build !== 'average' ? ' \u00B7 ' + labelOf(BUILDS, p.build) : ''}`;
      const shown = people.filter((p) => (cr.filter.age === 'all' || p.age === cr.filter.age)
        && (cr.filter.build === 'all' || p.build === cr.filter.build));
      const values = shown.map((p) => ({ value: p.key, label: p.label.replace(/^Person /, ''), long: describe(p) }));
      const chosen = people.find((p) => p.key === cr.model);
      // Filter chips: only the ages and builds this list has.
      const chips = (list, key) => h('div', { class: 'segmented cr-chips' }, list
        .filter(([id]) => id === 'all' || people.some((p) => p[key] === id))
        .map(([id, label]) => h('button', {
          type: 'button', class: cr.filter[key] === id ? 'active' : '', text: label,
          onclick: () => { cr.filter[key] = id; renderCreator(); },
        })));
      body.replaceChildren(
        h('p', { class: 'cr-note', text: 'Face, skin and build come with the person. Hair, eyes and clothes are chosen on top. Changing person takes a few seconds.' }),
        cr.model ? h('button', { type: 'button', class: 'btn ghost small cr-reroll', text: 'New face for this person', title: 'The game picks another face, skin and outfit for the same person', onclick: crReroll }) : null,
        chips(AGES, 'age'),
        chips(BUILDS, 'build'),
        values.length
          ? crPicker({ title: `People (${values.length})`, values, current: cr.model, nowText: chosen ? describe(chosen) : '',
              onPick: (v) => crChange(() => { cr.model = v; }) })
          : h('p', { class: 'cr-note', text: 'Nobody matches these filters.' }));
      return;
    }
    body.replaceChildren(...section.slots.map((s) => {
      const values = [{ value: undefined, label: 'Own', long: 'Person\'s own', wide: true }];
      if (s.optional) values.push({ value: 0, label: 'None', long: 'None', wide: true });
      s.items.forEach((hash, i) => values.push({ value: hash, label: String(i + 1), long: `${i + 1} of ${s.items.length}` }));
      return crPicker({
        title: s.label, values, current: cr.choices[s.slot], misfit: cr.misfit.has(s.slot),
        onPick: (v) => crChange(() => {
          if (v === undefined) delete cr.choices[s.slot]; else cr.choices[s.slot] = v;
        }),
      });
    }));
  }

  function crShuffle() {
    const section = crSections().find((s) => s.id === cr.section);
    if (!section) return;
    const pick = (list) => list[Math.floor(Math.random() * list.length)];
    crChange(() => {
      if (section.id === 'person') { cr.model = pick(cr.opts.people).key; return; }
      if (section.id === 'body') {
        cr.body = {};
        for (const g of cr.opts.body.groups) for (const [name] of g.controls) {
          if (cr.bodyNames && !cr.bodyNames[name]) continue;
          if (Math.random() < 0.3) cr.body[name] = Math.round((Math.random() * (cr.opts.body.max - cr.opts.body.min) + cr.opts.body.min) * 20) / 20;
        }
        return;
      }
      for (const s of section.slots) {
        const pool = s.optional ? s.items.concat([0]) : s.items;
        cr.choices[s.slot] = pick(pool);
      }
    });
  }

  function openCreator(p) {
    // The creator is in the world: never under the loading screen.
    if (state.stage !== 'select') showScreen(null);
    Object.assign(cr, {
      open: true, opts: { people: p.people || [], sections: p.sections || [], body: p.body || null }, section: null,
      model: p.current?.model || null, choices: { ...(p.current?.choices || {}) },
      body: { ...(p.current?.body || {}) }, bodyNames: null, dragging: false,
      past: [], future: [], misfit: new Set(), angle: 0, filter: { age: 'all', build: 'all' },
    });
    $('#cr-cams').classList.remove('hidden');
    $('.cr-zoom').classList.remove('hidden');
    $('#cr-hint').textContent = 'Drag to rotate \u00B7 Scroll to zoom \u00B7 Ctrl+Z to undo';
    state.creatorOpen = true;
    closePanel(true);
    $('#cr-zoom').value = 1;
    $('#cr-cams').replaceChildren(...CAMERAS.map(([id, label]) => h('button', {
      type: 'button', class: id === 'full' ? 'active' : '', text: label, 'data-cam': id,
      onclick: (e) => {
        $$('#cr-cams button').forEach((b) => b.classList.toggle('active', b === e.currentTarget));
        creatorPost('camera', { preset: id });
      },
    })));
    $('#creator').classList.remove('hidden');
    renderCreator();
    renderHud();
  }

  function closeCreator() {
    cr.open = false;
    state.creatorOpen = false;
    $('#creator').classList.add('hidden');
    renderHud();
  }

  function creatorStatus(p) {
    cr.busy = !!p.busy;
    $('#cr-busy').classList.toggle('hidden', !cr.busy);
    let redraw = false;
    if (p.misfit) { cr.misfit = new Set(p.misfit); redraw = true; }
    if (p.bodyNames && JSON.stringify(Object.keys(p.bodyNames).sort()) !== JSON.stringify(Object.keys(cr.bodyNames || {}).sort())) {
      cr.bodyNames = p.bodyNames;
      if (cr.section === 'body') redraw = true;
    }
    if (redraw && !cr.dragging) renderCreator();
    if (p.failed) toast('Could not change to that person. Try another.', 'error');
    if (p.camera === false) {
      // No preview camera in this game build: dragging turns the character instead.
      $('#cr-cams').classList.add('hidden');
      $('.cr-zoom').classList.add('hidden');
      $('#cr-hint').textContent = 'Drag to turn your character \u00B7 Ctrl+Z to undo';
    }
  }

  async function crFinish() {
    const btn = $('#cr-finish');
    btn.disabled = true;
    const res = await creatorPost('finish', { model: cr.model, choices: cr.choices, body: cr.body });
    btn.disabled = false;
    if (!res || !res.ok) toast(res?.message || 'Could not save your appearance.', 'error');
  }

  // Drag anywhere outside the menu to turn the camera around the character; scroll to zoom.
  (() => {
    const drag = $('#cr-drag');
    let from = null;
    let sent = 0;
    drag.addEventListener('mousedown', (e) => { from = { x: e.clientX, angle: cr.angle }; drag.classList.add('dragging'); });
    window.addEventListener('mouseup', () => { from = null; drag.classList.remove('dragging'); });
    window.addEventListener('pointerup', () => { if (cr.dragging) { cr.dragging = false; renderCreator(); } });
    window.addEventListener('mousemove', (e) => {
      if (!from || !cr.open) return;
      cr.angle = (from.angle - (e.clientX - from.x) * 0.4 + 360) % 360;
      const now = performance.now();
      if (now - sent > 40) { sent = now; creatorPost('orbit', { angle: cr.angle }); }
    });
    drag.addEventListener('wheel', (e) => {
      const zoom = $('#cr-zoom');
      zoom.value = Math.min(2, Math.max(0.5, Number(zoom.value) + (e.deltaY > 0 ? 0.1 : -0.1)));
      creatorPost('zoom', { value: Number(zoom.value) });
    }, { passive: true });
  })();

  // ---------------------------------------------------------------- messages from Lua

  const handlers = {
    'init': (p) => {
      state.config = p;
      state.settings = p.settings || {};
      state.rememberedUsername = typeof p.rememberedUsername === 'string' ? p.rememberedUsername : null;
      applyTheme();
    },
    'auth:show': showAuth,
    'characters:show': (p) => {
      state.stage = 'select';
      state.hud = {};
      renderSelect(p);
      showScreen('select');
    },
    // Staff reviewed a character: redraw the cards without leaving the current view.
    'characters:refresh': (p) => { if (state.stage === 'select') renderSelect(p); },
    // A spawn numbered at or below the last one already in the world never brings the
    // loading screen back (messages and request replies can arrive in either order).
    'characters:spawning': (p) => {
      const seq = Number(p.seq) || 0;
      if (seq && seq <= (state.enteredSeq || 0)) return;
      showScreen('spawning');
    },
    'characters:hide': (p) => {
      state.stage = 'playing';
      state.enteredSeq = Math.max(state.enteredSeq || 0, Number(p.seq) || 0);
      showScreen(null);
      try { renderHud(); } catch (e) { console.error(e); }
    },
    'creator:open': openCreator,
    'creator:status': creatorStatus,
    'creator:close': closeCreator,
    'panel:open': (p) => { if (!state.creatorOpen) openPanel(p.panel, p.data); },
    'panel:close': () => closePanel(true),
    'hud:update': (p) => { Object.assign(state.hud, p); renderHud(); },
    'hud:visible': () => renderHud(),
    'hud:toggle': () => { state.hudHidden = !state.hudHidden; renderHud(); },
    'toast': (p) => toast(p.message, p.kind),
  };

  window.addEventListener('message', (ev) => {
    const msg = ev.data;
    if (!msg || typeof msg !== 'object' || !handlers[msg.type]) return;
    if (msg.type !== 'init' && !state.config) return uiLog(`ignored ${msg.type}: no init yet`);
    if (/^(characters:|creator:open|creator:close)/.test(msg.type)) uiLog(`got ${msg.type}${msg.payload && msg.payload.seq ? ' #' + msg.payload.seq : ''}`);
    try { handlers[msg.type](msg.payload || {}); } catch (e) { uiLog(`${msg.type} failed: ${e && e.message}`); }
  });
  window.addEventListener('error', (e) => uiLog(`page error: ${e.message} at ${e.lineno}`));

  // ---------------------------------------------------------------- wiring

  for (const t of $$('.tab')) t.addEventListener('click', () => setAuthMode(t.dataset.tab));
  $('#auth-form').addEventListener('submit', submitAuth);
  $('#auth-reveal').addEventListener('click', () => setReveal($('#auth-password').type === 'password'));
  $('#create-form').addEventListener('submit', submitCreate);
  $('#create-next').addEventListener('click', nextStep);
  $('#create-prev').addEventListener('click', () => goStep(state.createStep - 1));
  $('#create-form [name=backstory]').addEventListener('input', storyCount);
  $('#create-form [name=shortDescription]').addEventListener('input', () => textCount('shortDescription'));
  $('#create-form [name=longDescription]').addEventListener('input', () => textCount('longDescription'));
  $('#btn-attr-add').addEventListener('click', () => { const r = addAttribute(); if (r) $('[name=attrText]', r).focus(); });
  $('#btn-create-back').addEventListener('click', () => showScreen('select'));
  $('#btn-logout').addEventListener('click', () => rpc('auth:logout'));
  $('#panel-close').addEventListener('click', () => closePanel());
  $('#modal-cancel').addEventListener('click', closeModal);
  $('#modal-confirm').addEventListener('click', confirmModal);
  $('#modal-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') confirmModal(); });

  $('#cr-undo').addEventListener('click', crUndo);
  $('#cr-redo').addEventListener('click', crRedo);
  $('#cr-finish').addEventListener('click', crFinish);
  $('#cr-shuffle').addEventListener('click', crShuffle);
  $('#cr-reset-view').addEventListener('click', () => {
    cr.angle = 0;
    $('#cr-zoom').value = 1;
    creatorPost('resetView');
  });
  $('#cr-zoom').addEventListener('input', (e) => creatorPost('zoom', { value: Number(e.target.value) }));

  window.addEventListener('keydown', (e) => {
    if (cr.open) {
      const key = e.key.toLowerCase();
      if (e.ctrlKey && key === 'z') { e.preventDefault(); return e.shiftKey ? crRedo() : crUndo(); }
      if (e.ctrlKey && key === 'y') { e.preventDefault(); return crRedo(); }
      return; // Escape does not leave the creator: Finish does.
    }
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
      if (name === 'creator') {
        if (data.action === 'preview') {
          this.emit('creator:status', { busy: true }, 0);
          this.emit('creator:status', { busy: false, misfit: data.choices?.D49A5421 === 3735928559 ? ['D49A5421'] : [] }, 700);
        }
        if (data.action === 'finish') {
          this.emit('creator:close', {}, 100);
          this.emit('toast', { message: 'Appearance saved (mock).', kind: 'success' }, 150);
        }
        return { ok: true };
      }
      if (name === 'rememberUsername') {
        if (data.remember) localStorage.setItem('mock:username', data.username); else localStorage.removeItem('mock:username');
        return { ok: true };
      }
      if (name !== 'rpc') return { ok: true };
      const p = data.payload || {};
      switch (data.name) {
        case 'auth:login':
        case 'auth:register':
          this.emit('characters:show', this.screen(), 400);
          return { ok: true, data: { username: p.username } };
        case 'auth:logout': this.emit('auth:show', {}); return { ok: true };
        case 'characters:create': {
          const c = { id: Date.now(), firstName: p.firstName, lastName: p.lastName, fullName: `${p.firstName} ${p.lastName}`, age: p.age, sex: p.sex, backstory: p.backstory, status: 'active', job: 'Unemployed', jobGrade: 'Civilian', cash: 500, bank: 2500, lastPlayedAt: 0 };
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
        case 'shops:buy': case 'shops:sell': return { ok: true, data: { message: 'Done (mock).' } };
        default: return { ok: true, data: {} };
      }
    },
    devBar() {
      if ($('#devbar')) return;
      const bar = h('div', { id: 'devbar', style: 'position:absolute;left:18px;top:18px;display:flex;gap:6px' },
        h('button', { class: 'btn small', type: 'button', text: 'creator', onclick: () => handlers['creator:open'](this.creatorData()) }),
        ['shop', 'settings'].map((p) => h('button', {
          class: 'btn small', type: 'button', text: p,
          onclick: () => handlers['panel:open']({ panel: p, data: p === 'shop' ? { id: 'general', label: '24/7 Supermarket', payWith: 'cash', balance: { cash: 420, bank: 8150 }, owned: { bread: 3 }, items: [{ item: 'bread', label: 'Bread', buy: 6, sell: 2 }, { item: 'coffee', label: 'Coffee', buy: 5 }] } : null }),
        })));
      $('#app').append(bar);
    },
    creatorData() {
      const items = (n, seed) => Array.from({ length: n }, (_, i) => (seed + i * 7919) >>> 0);
      return {
        people: Array.from({ length: 40 }, (_, i) => ({
          key: '0x' + (0xA0000000 + i).toString(16).toUpperCase().padStart(16, '0'),
          label: `Person ${i + 1}`,
          age: ['adult', 'young', 'older', 'adult', 'middle'][i % 5],
          build: i % 9 === 0 ? 'heavy' : i % 13 === 0 ? 'athletic' : 'average',
        })),
        sections: [
          { id: 'hair', label: 'Hair', slots: [
            { slot: '864B03AE', label: 'Hair style', items: items(20, 1000) },
            { slot: '83BC550A', label: 'Hair colour', items: items(16, 2000) },
            { slot: '44D2709F', label: 'Facial hair', optional: true, items: items(10, 3000) }] },
          { id: 'details', label: 'Details', slots: [{ slot: 'F87BA513', label: 'Eyes', items: items(2, 4000) }] },
          { id: 'clothing', label: 'Clothing', slots: [
            { slot: 'B7174333', label: 'Top', items: items(12, 5000) },
            { slot: '917311A8', label: 'Trousers', items: items(15, 6000) },
            { slot: 'D7C6BADD', label: 'Shoes', optional: true, items: items(18, 7000) }] },
          { id: 'accessories', label: 'Accessories', slots: [
            { slot: '9925C067', label: 'Hat', optional: true, items: items(11, 8000) },
            { slot: 'D49A5421', label: 'Glasses', optional: true, items: items(12, 9000) },
            { slot: '284F1925', label: 'Necklace', optional: true, items: items(12, 10000) }] },
        ],
        body: { min: -0.5, max: 0.5, groups: [
          { label: 'Arms', controls: [['biceps', 'Biceps'], ['triceps', 'Triceps'], ['shoulder_muscle', 'Shoulder muscle']] },
          { label: 'Legs', controls: [['hip_width', 'Hip width'], ['thigh_muscle', 'Thigh muscle'], ['breast_size', 'Breast size']] }] },
        current: { model: '0x00000000A0000000', choices: {}, body: { biceps: 0.2 } },
      };
    },
    boot() {
      document.body.style.background = 'linear-gradient(135deg, #3a4357, #1d2230)';
      this.emit('init', {
        serverName: 'My Roleplay Server', currency: '$', settings: {}, rememberedUsername: localStorage.getItem('mock:username'),
        ui: {
          branding: { title: 'My Roleplay Server', logo: 'img/logo.png', tagline: 'A text-driven roleplay community', kicker: 'After dark, the city talks', intro: 'Neon nights, ocean air and stories written one line at a time. Log in to pick up where your character left off.', footer: 'Dev preview - mock data' },
          login: { rememberUsername: true, rememberByDefault: true },
          theme: {}, hud: { enabled: true, position: 'bottom-right', showName: true, showJob: true, showCash: true, showBank: true },
          allowPlayerCustomization: true, toastMs: 4500,
        },
        validation: { username: { min: 3, max: 20 }, password: { min: 8, max: 72, requireLetter: true, requireDigit: true }, namePart: { min: 2, max: 16, maxSeparators: 2 }, age: { min: 18, max: 90 }, backstory: { min: 30, max: 1500 } },
        sexes: [{ id: 'male', label: 'Male' }, { id: 'female', label: 'Female' }],
        characters: {
          nationality: { enabled: true, required: false, options: ['American', 'Cuban', 'Haitian', 'Mexican', 'Other'] },
          height: { enabled: true, min: 150, max: 210, default: 175, unit: 'cm' },
          weight: { enabled: true, min: 45, max: 160, default: 75, unit: 'kg' },
          shortDescription: { enabled: true, max: 160 },
          longDescription: { enabled: true, max: 2000 },
          attributes: { enabled: true, max: 12, textMax: 120, locationMax: 32, kinds: ['Scar', 'Tattoo', 'Build', 'Voice', 'Accent', 'Other'] },
        },
      }, 0);
      this.emit('auth:show', { allowRegistration: true }, 50);
    },
  };

  if (DEV) Mock.boot();
  else post('ready');
})();
