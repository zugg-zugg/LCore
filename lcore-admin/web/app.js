const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'lcore-admin';
const $ = id => document.getElementById(id);
const arr = x => Array.isArray(x) ? x : (x && typeof x === 'object' ? Object.values(x) : []);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const S = {
    ctx: null, tab: null, timer: null,
    players: [], player: null, playerId: null, filter: '',
    queue: [], ticket: null, ticketId: null, mine: [], newTicket: false,
    pages: [], page: null, pageId: null, editing: false,
    log: [], logSearch: '', toggles: {},
};

async function nui(name, data) {
    try {
        const r = await fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data || {}) });
        return await r.json();
    } catch (e) {
        return { ok: false, msg: 'No answer from the game' };
    }
}

const call = (name, ...args) => nui('call', { name, args });
const can = perm => !!(S.ctx && S.ctx.allowed && S.ctx.allowed[perm]);

function toast(msg, ok) {
    if (!msg) return;
    const t = $('toast');
    t.textContent = msg;
    t.className = 'toast show ' + (ok ? 'ok' : 'err');
    clearTimeout(toast.t);
    toast.t = setTimeout(() => { t.className = 'toast'; }, 2600);
}

function result(r, fallback) {
    if (!r) return false;
    toast(r.msg || (r.ok ? fallback : 'That didn\'t work'), r.ok);
    return r.ok;
}

function hint(key, name) {
    const h = S.ctx && S.ctx.hints && S.ctx.hints[key];
    $('hint').textContent = h ? h.replace(/\{name\}/g, name || 'them') : '';
}

function fmtDuration(s) {
    s = Math.max(0, Math.floor(s || 0));
    const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
    if (d) return `${d}d ${h}h`;
    if (h) return `${h}h ${m}m`;
    if (m) return `${m}m`;
    return `${s}s`;
}

function fmtTime(t) {
    if (!t) return '';
    const v = typeof t === 'number' ? new Date(t * 1000) : new Date(String(t).replace(' ', 'T') + 'Z');
    if (isNaN(v)) return String(t);
    return v.toISOString().slice(0, 16).replace('T', ' ');
}

function roleChip(role) {
    if (!role) return '';
    const label = typeof role === 'string' ? role : role.label;
    const color = typeof role === 'object' && role.color ? role.color : 'var(--blue)';
    return `<span class="chip role" style="--dot:${esc(color)}"><span class="dot"></span>${esc(label)}</span>`;
}

function tabsFor(ctx) {
    if (!ctx.staff) return [['help', 'Help'], ['mine', 'My tickets']];
    const t = [];
    if (can('admin.players')) t.push(['players', 'Players']);
    if (can('tickets.view')) t.push(['tickets', 'Tickets']);
    t.push(['help', 'Help']);
    if (['admin.noclip', 'admin.invisible', 'admin.godmode', 'admin.teleport', 'admin.revive'].some(can)) t.push(['self', 'Self']);
    if (can('admin.log')) t.push(['log', 'Log']);
    t.push(['mine', 'My tickets']);
    return t;
}

function renderTabs() {
    const tabs = tabsFor(S.ctx);
    $('tabs').innerHTML = tabs.map(([k, l]) => {
        const count = k === 'tickets' && S.queue.length ? `<span class="count">${S.queue.filter(t => t.status === 'new').length}</span>` : '';
        return `<button class="tab ${S.tab === k ? 'on' : ''}" data-tab="${k}">${l}${count}</button>`;
    }).join('');
    $('tabs').querySelectorAll('.tab').forEach(b => b.onclick = () => setTab(b.dataset.tab));
}

function setTab(tab) {
    const tabs = tabsFor(S.ctx).map(t => t[0]);
    if (!tabs.includes(tab)) tab = tabs[0];
    S.tab = tab;
    $('hint').textContent = '';
    document.querySelector('.cols').classList.toggle('wide', tab === 'log');
    renderTabs();
    clearInterval(S.timer);
    S.timer = null;
    if (tab === 'players') { loadPlayers(); S.timer = setInterval(loadPlayers, S.ctx.refreshMs || 5000); }
    else if (tab === 'tickets') loadQueue();
    else if (tab === 'help') loadPages();
    else if (tab === 'self') renderSelf();
    else if (tab === 'log') loadLog();
    else if (tab === 'mine') loadMine();
}

function open(ctx, tab) {
    S.ctx = ctx;
    S.toggles = ctx.toggles || {};
    $('eyebrow').textContent = ctx.staff ? 'Staff' : 'Support';
    $('title').textContent = ctx.staff ? 'Staff Panel' : 'Help & Tickets';
    $('who').innerHTML = ctx.staff ? roleChip(ctx.role) : '';
    $('app').classList.remove('hidden');
    if (ctx.staff && can('tickets.view')) call('tickets', 'queue').then(q => { S.queue = arr(q); renderTabs(); });
    setTab(tab || (ctx.staff ? (can('admin.players') ? 'players' : 'tickets') : 'help'));
}

function close() {
    clearInterval(S.timer);
    S.timer = null;
    closeModal();
    $('app').classList.add('hidden');
    nui('close');
}

/* ---------- players ---------- */

async function loadPlayers() {
    S.players = arr(await call('players'));
    if (S.tab !== 'players') return;
    renderPlayerList();
    if (S.playerId) loadPlayer(S.playerId, true);
    else renderPlayerEmpty();
}

function renderPlayerList() {
    const f = S.filter.toLowerCase();
    const list = S.players.filter(p => !f || String(p.id) === f || `${p.name} ${p.player}`.toLowerCase().includes(f));
    const left = $('left');
    const scroll = left.querySelector('.list') ? left.querySelector('.list').scrollTop : 0;
    left.innerHTML = `
        <div class="head"><div><h2>Players</h2><div class="sub">${S.players.length} online</div></div></div>
        <input class="search" id="pfilter" placeholder="Search name or id" value="${esc(S.filter)}">
        <div class="list">${list.map(p => `
            <div class="row ${p.id === S.playerId ? 'on' : ''} ${p.name === 'In character select' ? 'muted' : ''}" data-id="${p.id}">
                <div class="id">${p.id}</div>
                <div class="main"><div class="name">${esc(p.name)}</div><div class="meta">${esc(p.player || '')}</div></div>
                ${p.role ? `<span class="chip blue">${esc(p.role)}</span>` : ''}
                <div class="side">${p.dist != null ? p.dist + ' m' : ''}</div>
            </div>`).join('') || '<div class="empty">Nobody matches</div>'}</div>`;
    left.querySelector('.list').scrollTop = scroll;
    const input = $('pfilter');
    input.oninput = () => { S.filter = input.value; renderPlayerList(); const i = $('pfilter'); i.focus(); i.setSelectionRange(i.value.length, i.value.length); };
    left.querySelectorAll('.row').forEach(r => r.onclick = () => loadPlayer(+r.dataset.id));
}

function renderPlayerEmpty() {
    $('right').innerHTML = '<div class="empty">Pick a player on the left</div>';
}

async function loadPlayer(id, quiet) {
    if (!quiet) { S.playerId = id; S.identityDirty = false; renderPlayerList(); }
    const r = await call('player', id);
    if (S.tab !== 'players' || S.playerId !== id) return;
    if (!r || !r.ok) {
        if (!quiet) toast(r && r.msg, false);
        S.playerId = null;
        S.player = null;
        renderPlayerList();
        return renderPlayerEmpty();
    }
    if (quiet && S.identityDirty && S.player && S.player.id === id && S.player.character === r.data.character) return;
    S.identityDirty = false;
    S.player = r.data;
    renderPlayer();
}

function renderPlayer() {
    const p = S.player;
    const right = $('right');
    const scroll = right.querySelector('.scroll') ? right.querySelector('.scroll').scrollTop : 0;
    const stat = (k, v) => `<div class="stat"><div class="k">${k}</div><div class="v">${esc(v ?? '-')}</div></div>`;
    const btn = (action, label, perm, extra = '') => can(perm) ? `<button class="btn ${extra}" data-act="${action}" data-hint="${action}">${label}</button>` : '';
    const move = [
        btn('tp_to_player', 'Go to', 'admin.teleport'),
        btn('bring_player', 'Bring', 'admin.bring'),
        p.brought ? btn('return_player', 'Send back', 'admin.bring') : '',
        !p.self ? btn('spectate', p.spectating ? 'Stop spectating' : 'Spectate', 'admin.spectate', p.spectating ? 'active' : '') : '',
    ].join('');
    const state = [
        btn('freeze_player', p.frozen ? 'Unfreeze' : 'Freeze', 'admin.freeze', p.frozen ? 'active' : ''),
        btn('revive_player', 'Revive', 'admin.revive'),
        btn('heal_player', 'Heal', 'admin.revive'),
    ].join('');
    const mod = [
        btn('warn', 'Warn', 'admin.warn'),
        btn('note', 'Note', 'admin.notes.add'),
        btn('kick', 'Kick', 'admin.kick', 'danger'),
        btn('ban', 'Ban', 'admin.ban', 'danger'),
    ].join('');
    right.innerHTML = `
        <div class="head"><div><h2>${esc(p.name)}</h2><div class="sub">${esc(p.player || '')} · ID ${p.id}${p.self ? ' · you' : ''}</div></div>${roleChip(p.role)}</div>
        <div class="scroll">
            <div class="stats">
                ${stat('Character', p.character)}${stat('Account', p.account)}${stat('Online', p.session != null ? fmtDuration(p.session) : null)}${stat('Ping', p.ping != null ? p.ping + ' ms' : null)}
                ${stat('Distance', p.dist != null ? p.dist + ' m' : null)}${stat('Warnings', p.warnings)}${stat('Notes', p.notes)}${stat('Bans', p.bans)}
            </div>
            <div class="stat" style="margin-top:.8vh"><div class="k">Licence</div><div class="v mono">${esc(p.license || '-')}</div></div>
            ${move ? `<div class="section">Movement</div><div class="btns">${move}</div>` : ''}
            ${state ? `<div class="section">Player</div><div class="btns">${state}</div>` : ''}
            ${mod && !p.self ? `<div class="section">Moderation</div><div class="btns">${mod}</div>` : ''}
            ${identitySection(p)}${inventorySection(p)}
            ${p.history ? `<div class="section">History</div><div class="lines">${arr(p.history).map(l => `<div class="line">${esc(l)}</div>`).join('')}</div>` : ''}
        </div>`;
    right.querySelector('.scroll').scrollTop = scroll;
    bindHints(right, p.name);
    right.querySelectorAll('[data-act]').forEach(b => b.onclick = () => playerAction(b.dataset.act));
    bindProfile(p);
}

/* ---------- identity + inventory ---------- */

const identityFields = () => arr(S.ctx && S.ctx.profile && S.ctx.profile.identityFields);
const fieldValue = (f, v) => v == null ? '' : (typeof v === 'object' && f.type === 'date' && v.y ? `${v.y}-${String(v.m).padStart(2, '0')}-${String(v.d).padStart(2, '0')}` : String(v));
const choiceList = f => arr(f.choices).map(c => typeof c === 'object' ? { value: String(c.value ?? c.key ?? c.label), label: c.label ?? c.value } : { value: String(c), label: c });

function fieldControl(f, value, editable) {
    const dis = editable ? '' : 'disabled';
    const v = esc(fieldValue(f, value));
    const key = esc(f.key);
    if (f.type === 'longtext') return `<textarea class="field" data-field="${key}" ${f.max ? `maxlength="${f.max}"` : ''} ${dis}>${v}</textarea>`;
    if (f.type === 'choice') return `<select class="field" data-field="${key}" ${dis}>${value == null ? '<option value=""></option>' : ''}${choiceList(f).map(c => `<option value="${esc(c.value)}" ${c.value === fieldValue(f, value) ? 'selected' : ''}>${esc(c.label)}</option>`).join('')}</select>`;
    if (f.type === 'date') return `<input class="field" type="date" data-field="${key}" value="${v}" ${f.min ? `min="${esc(f.min)}"` : ''} ${f.max ? `max="${esc(f.max)}"` : ''} ${dis}>`;
    if (f.type === 'number') return `<input class="field" type="number" step="any" data-field="${key}" value="${v}" ${f.min != null ? `min="${f.min}"` : ''} ${f.max != null ? `max="${f.max}"` : ''} ${dis}>`;
    return `<input class="field" data-field="${key}" value="${v}" ${f.max ? `maxlength="${f.max}"` : ''} ${dis}>`;
}

function identitySection(p) {
    const fields = identityFields();
    if (!p.identity || !fields.length) return '';
    const editable = can('characters.edit');
    const id = p.identity;
    const status = id.status ? `<span class="chip ${id.status === 'approved' ? 'blue' : 'warn'}">${esc(id.status)}</span>` : '';
    const cell = f => `<div class="${f.type === 'longtext' ? 'span2' : ''}"><label class="lab">${esc(f.label)}${f.unit ? ` (${esc(f.unit)})` : ''}${f.required ? ' *' : ''}</label>${fieldControl(f, id[f.key], editable)}</div>`;
    return `<div class="section sectionrow"><span>Identity · character ${esc(p.character)}</span>${status}</div>
        <div class="grid2" id="identity">${fields.map(cell).join('')}</div>
        ${editable ? `<div class="btns" style="margin-top:1vh;justify-content:flex-end"><button class="btn" id="idreset">Undo changes</button><button class="btn primary" id="idsave" data-hint="identity_save">Save identity</button></div>` : ''}`;
}

function money(n) {
    return '$' + Math.floor(Number(n) || 0).toLocaleString('en-US');
}

function slotRows(contents, inner) {
    return arr(contents && contents.slots).sort((a, b) => (a.slot || 0) - (b.slot || 0)).map(s => {
        const bag = s.type === 'bag' && s.contents ? `<div class="bagin">${slotRows(s.contents, true) || '<div class="slotrow empty-row">Empty bag</div>'}${s.contents.cash ? `<div class="slotrow"><span class="sn"></span><span>Cash</span><span class="chip">cash</span><span class="sm">${money(s.contents.cash)}</span></div>` : ''}</div>` : '';
        return `<div class="slotrow ${inner ? 'inner' : ''}"><span class="sn">${inner ? '' : s.slot}</span><span>${esc(s.label || s.item)}${s.amount > 1 ? ` <b>×${s.amount}</b>` : ''}</span>
            <span class="chip ${s.type === 'weapon' || s.type === 'ammo' ? 'pink' : s.type === 'bag' ? 'blue' : ''}">${esc(s.type || 'item')}</span><span class="sm">${esc(s.summary || '')}</span></div>${bag}`;
    }).join('');
}

function inventorySection(p) {
    if (!can('inventory.view') || p.inventory === undefined || !S.ctx.profile || !S.ctx.profile.inventory) return '';
    const inv = p.inventory;
    const tools = [
        can('inventory.giveitem') ? '<button class="btn" data-inv="give" data-hint="inv_give">Give item</button>' : '',
        can('inventory.clear') ? '<button class="btn danger" data-inv="items" data-hint="inv_items">Clear items</button><button class="btn danger" data-inv="weapons" data-hint="inv_weapons">Clear weapons</button><button class="btn danger" data-inv="cash" data-hint="inv_cash">Clear cash</button>' : '',
    ].join('');
    if (!inv) return `<div class="section">Inventory</div><div class="line">This character has no inventory yet.</div>`;
    const weight = inv.maxWeight ? `${inv.weight ?? 0} / ${inv.maxWeight}` : (inv.weight ?? 0);
    return `<div class="section">Inventory</div>
        <div class="stats">
            <div class="stat"><div class="k">Slots</div><div class="v">${inv.slotsUsed ?? 0} / ${inv.maxSlots ?? '-'}</div></div>
            <div class="stat"><div class="k">Weight</div><div class="v">${esc(weight)}</div></div>
            <div class="stat"><div class="k">Cash</div><div class="v">${money(inv.cash)}</div></div>
            <div class="stat"><div class="k">Stacks</div><div class="v">${arr(inv.slots).length}</div></div>
        </div>
        <div class="slots">${slotRows(inv) || '<div class="slotrow empty-row">Pockets are empty</div>'}</div>
        ${tools ? `<div class="btns" style="margin-top:1vh">${tools}</div>` : ''}`;
}

function bindProfile(p) {
    const box = $('identity');
    if (box && can('characters.edit')) {
        box.querySelectorAll('[data-field]').forEach(el => { el.oninput = () => { S.identityDirty = true; }; });
        $('idreset').onclick = () => { S.identityDirty = false; renderPlayer(); };
        $('idsave').onclick = () => saveIdentity(p);
    }
    $('right').querySelectorAll('[data-inv]').forEach(b => b.onclick = () => inventoryAction(p, b.dataset.inv));
}

async function saveIdentity(p) {
    const changes = {};
    identityFields().forEach(f => {
        const el = $('identity').querySelector(`[data-field="${CSS.escape(f.key)}"]`);
        if (!el) return;
        const now = el.value.trim();
        if (now === fieldValue(f, p.identity[f.key]).trim()) return;
        changes[f.key] = f.type === 'number' && now !== '' ? Number(now) : now;
    });
    if (!Object.keys(changes).length) return toast('Nothing to change', false);
    const r = await call('identity', p.id, p.character, changes);
    if (result(r, 'Saved')) {
        S.identityDirty = false;
        loadPlayer(p.id, true);
    }
}

async function inventoryAction(p, kind) {
    if (kind === 'give') return askGive(p);
    const what = { items: 'every item except weapons, ammo and cash (bags go with their contents)', weapons: 'every weapon and all ammo, bags included', cash: 'all cash, bags included' }[kind];
    confirmBox(`Clear ${p.name}'s ${kind}?`, `This removes ${what}. It can't be undone, but the log keeps a list of what was removed.`, 'Clear', async () => {
        const r = await call('clearInventory', p.id, p.character, kind);
        result(r, 'Cleared');
        loadPlayer(p.id, true);
    });
}

async function askGive(p) {
    if (!S.items) S.items = arr(await call('items'));
    const m = $('modal');
    m.innerHTML = `<div class="dialog"><h3>Give ${esc(p.name)} an item</h3><p>Checks that it fits in their pockets first.</p>
        <label class="lab">Item</label><input class="field" id="gsearch" placeholder="Search items">
        <select class="field picker" id="gitem" size="7">${S.items.map(i => `<option value="${esc(i.name)}">${esc(i.label)} · ${esc(i.type || 'item')}</option>`).join('')}</select>
        <label class="lab">Amount</label><input class="field" id="gamount" type="number" min="1" value="1">
        <div class="btns"><button class="btn" id="mno">Cancel</button><button class="btn primary" id="myes">Give</button></div></div>`;
    m.classList.remove('hidden');
    const search = $('gsearch'), pick = $('gitem');
    if (pick.options.length) pick.selectedIndex = 0;
    search.focus();
    search.oninput = () => {
        const q = search.value.toLowerCase();
        pick.innerHTML = S.items.filter(i => !q || i.label.toLowerCase().includes(q) || i.name.toLowerCase().includes(q))
            .map(i => `<option value="${esc(i.name)}">${esc(i.label)} · ${esc(i.type || 'item')}</option>`).join('');
        if (pick.options.length) pick.selectedIndex = 0;
    };
    $('mno').onclick = closeModal;
    $('myes').onclick = async () => {
        const name = pick.value, amount = parseInt($('gamount').value, 10);
        if (!name) return toast('Pick an item', false);
        if (!(amount >= 1)) return toast('Amount must be at least 1', false);
        closeModal();
        const r = await call('giveItem', p.id, p.character, name, amount);
        result(r, 'Given');
        loadPlayer(p.id, true);
    };
}

function bindHints(root, name) {
    root.querySelectorAll('[data-hint]').forEach(el => {
        el.onmouseenter = () => hint(el.dataset.hint, name);
        el.onmouseleave = () => { $('hint').textContent = ''; };
    });
}

async function runAction(action, data) {
    const id = S.player.id;
    const r = await call('action', action, id, data || {});
    result(r, 'Done');
    if (r && r.ok && (action === 'kick' || action === 'ban')) {
        S.playerId = null;
        S.player = null;
        return loadPlayers();
    }
    if (S.playerId === id) loadPlayer(id, true);
}

function playerAction(action) {
    const name = S.player.name;
    if (action === 'warn') return askText('Warn ' + name, 'The player sees this on screen and it goes on their record.', 'Reason', r => runAction('warn', { reason: r }));
    if (action === 'note') return askText('Note on ' + name, 'Only staff can see notes.', 'Note', t => runAction('note', { text: t }));
    if (action === 'kick') return askText('Kick ' + name, 'They can rejoin straight away.', 'Reason', r => runAction('kick', { reason: r }), 'Kick');
    if (action === 'ban') return askBan(name);
    runAction(action);
}

/* ---------- modal ---------- */

function closeModal() {
    $('modal').classList.add('hidden');
    $('modal').innerHTML = '';
}

function askText(title, text, label, onOk, okLabel) {
    const m = $('modal');
    m.innerHTML = `<div class="dialog"><h3>${esc(title)}</h3><p>${esc(text)}</p>
        <label class="lab">${esc(label)}</label><textarea class="field" id="mtext" maxlength="${S.ctx.maxReason || 200}"></textarea>
        <div class="btns"><button class="btn" id="mno">Cancel</button><button class="btn primary" id="myes">${esc(okLabel || 'Save')}</button></div></div>`;
    m.classList.remove('hidden');
    $('mtext').focus();
    $('mno').onclick = closeModal;
    $('myes').onclick = () => {
        const v = $('mtext').value.trim();
        if (!v) return toast(label + ' is empty', false);
        closeModal();
        onOk(v);
    };
}

function askBan(name) {
    const m = $('modal');
    const presets = arr(S.ctx.banPresets).filter(p => p.length !== 'perm' || can('admin.permban'));
    let length = presets.length ? presets[0].length : '1d';
    m.innerHTML = `<div class="dialog"><h3>Ban ${esc(name)}</h3><p>Every identifier on their account is blocked for the length you pick.</p>
        <label class="lab">Length</label><div class="presets">${presets.map((p, i) => `<button class="btn ${i === 0 ? 'active' : ''}" data-len="${esc(p.length)}">${esc(p.label)}</button>`).join('')}</div>
        <label class="lab">Reason</label><textarea class="field" id="mtext" maxlength="${S.ctx.maxReason || 200}"></textarea>
        <div class="btns"><button class="btn" id="mno">Cancel</button><button class="btn primary" id="myes">Ban</button></div></div>`;
    m.classList.remove('hidden');
    m.querySelectorAll('[data-len]').forEach(b => b.onclick = () => {
        length = b.dataset.len;
        m.querySelectorAll('[data-len]').forEach(x => x.classList.toggle('active', x === b));
    });
    $('mno').onclick = closeModal;
    $('myes').onclick = () => {
        const reason = $('mtext').value.trim();
        if (!reason) return toast('Reason is empty', false);
        closeModal();
        runAction('ban', { length, reason });
    };
}

function confirmBox(title, text, okLabel, onOk) {
    const m = $('modal');
    m.innerHTML = `<div class="dialog"><h3>${esc(title)}</h3><p>${esc(text)}</p>
        <div class="btns"><button class="btn" id="mno">Cancel</button><button class="btn primary" id="myes">${esc(okLabel)}</button></div></div>`;
    m.classList.remove('hidden');
    $('mno').onclick = closeModal;
    $('myes').onclick = () => { closeModal(); onOk(); };
}

/* ---------- tickets ---------- */

const catLabel = name => (arr(S.ctx.categories).find(c => c.name === name) || {}).label || name;

function ticketRow(t, on) {
    const state = t.status === 'claimed' ? `<span class="chip blue">${esc(t.claimed_name || 'claimed')}</span>` : t.status === 'closed' ? '<span class="chip">closed</span>' : '<span class="chip pink">new</span>';
    return `<div class="row ${on ? 'on' : ''}" data-id="${t.id}">
        <div class="id">#${t.id}</div>
        <div class="main"><div class="name">${esc(t.title)}</div><div class="meta">${esc(catLabel(t.category))} · sev ${t.severity} · ${esc(t.name || '')}</div></div>
        ${state}</div>`;
}

async function loadQueue() {
    S.queue = arr(await call('tickets', 'queue'));
    if (S.tab !== 'tickets') return renderTabs();
    renderTabs();
    $('left').innerHTML = `<div class="head"><div><h2>Tickets</h2><div class="sub">${S.queue.length} open in your queues</div></div></div>
        <div class="list">${S.queue.map(t => ticketRow(t, t.id === S.ticketId)).join('') || '<div class="empty">No open tickets</div>'}</div>`;
    $('left').querySelectorAll('.row').forEach(r => r.onclick = () => loadTicket(+r.dataset.id));
    if (S.ticketId) loadTicket(S.ticketId, true); else $('right').innerHTML = '<div class="empty">Pick a ticket on the left</div>';
}

async function loadTicket(id, quiet) {
    S.ticketId = id;
    if (!quiet) $('left').querySelectorAll('.row').forEach(r => r.classList.toggle('on', +r.dataset.id === id));
    const r = await call('ticket', id);
    if (!r || !r.ok) { S.ticketId = null; return $('right').innerHTML = `<div class="empty">${esc(r && r.msg)}</div>`; }
    S.ticket = r.data;
    if (S.tab === 'tickets') renderTicketStaff(); else if (S.tab === 'mine') renderTicketMine();
}

function ticketHead(t) {
    return `<div class="head"><div><h2>#${t.id} ${esc(t.title)}</h2>
        <div class="sub">${esc(t.categoryLabel || catLabel(t.category))} · severity ${t.severity} · ${esc(t.name || '')} · ${fmtTime(t.created_at)}</div></div>
        ${t.status === 'claimed' ? `<span class="chip blue">${esc(t.claimed_name || '')}</span>` : t.status === 'closed' ? '<span class="chip">closed</span>' : '<span class="chip pink">new</span>'}</div>`;
}

function renderTicketStaff() {
    const t = S.ticket;
    const mine = t.mine || can('tickets.manage');
    const claimed = t.status === 'claimed';
    const closed = t.status === 'closed';
    $('right').innerHTML = `${ticketHead(t)}<div class="scroll">
        <div class="body">${esc(t.body)}</div>
        ${t.response ? `<div class="section">Reply sent</div><div class="body reply">${esc(t.response)}</div>` : ''}
        ${!closed ? `<div class="section">Reply</div><textarea class="field" id="treply" placeholder="${claimed && mine ? 'Write a reply' : 'Claim the ticket to reply'}" ${claimed && mine ? '' : 'disabled'}></textarea>
        <div class="btns" style="margin-top:1vh">
            ${!claimed ? '<button class="btn primary" data-op="claim" data-hint="ticket_claim">Claim</button>' : ''}
            ${claimed && mine ? '<button class="btn" data-op="reply" data-hint="ticket_reply">Send reply</button><button class="btn primary" data-op="close" data-hint="ticket_close">Close</button><button class="btn" data-op="unclaim" data-hint="ticket_unclaim">Unclaim</button>' : ''}
            ${t.online && can('admin.teleport') ? '<button class="btn" data-op="go" data-hint="ticket_go">Go to player</button>' : ''}
            ${t.online && can('admin.players') ? '<button class="btn" data-op="player" data-hint="ticket_player">Open player</button>' : ''}
        </div>` : ''}
    </div>`;
    bindHints($('right'), t.name);
    $('right').querySelectorAll('[data-op]').forEach(b => b.onclick = () => ticketOp(b.dataset.op));
}

async function ticketOp(op) {
    const t = S.ticket;
    if (op === 'player') {
        S.playerId = t.online;
        return setTab('players');
    }
    const text = $('treply') ? $('treply').value.trim() : '';
    if (op === 'reply' && !text) return toast('Write a reply first', false);
    const r = await call('ticketStaff', op, t.id, text);
    result(r, 'Done');
    if (r && r.ok && op === 'close') S.ticketId = null;
    loadQueue();
}

async function loadMine() {
    S.mine = arr(await call('tickets', 'mine'));
    if (S.tab !== 'mine') return;
    $('left').innerHTML = `<div class="head"><div><h2>My tickets</h2><div class="sub">Open and closed in the last week</div></div>
        <button class="btn primary" id="tnew">New ticket</button></div>
        <div class="list">${S.mine.map(t => ticketRow(t, !S.newTicket && t.id === S.ticketId)).join('') || '<div class="empty">You have no recent tickets</div>'}</div>`;
    $('tnew').onclick = () => { S.newTicket = true; S.ticketId = null; loadMine(); };
    $('left').querySelectorAll('.row').forEach(r => r.onclick = () => { S.newTicket = false; loadTicket(+r.dataset.id); loadMine(); });
    if (S.newTicket || (!S.ticketId && !S.mine.length)) renderNewTicket();
    else if (S.ticketId) loadTicket(S.ticketId, true);
    else $('right').innerHTML = '<div class="empty">Pick a ticket, or start a new one</div>';
}

function renderNewTicket() {
    const cats = arr(S.ctx.categories);
    $('right').innerHTML = `<div class="head"><div><h2>New ticket</h2><div class="sub">Staff are told as soon as you send it</div></div></div>
        <div class="scroll">
            <div class="grid2">
                <div><label class="lab">Category</label><select class="field" id="ncat">${cats.map(c => `<option value="${esc(c.name)}">${esc(c.label)}</option>`).join('')}</select></div>
                <div><label class="lab">Severity</label><select class="field" id="nsev"></select></div>
            </div>
            <label class="lab">Subject</label><input class="field" id="ntitle" maxlength="80" placeholder="Short summary">
            <label class="lab">What happened</label><textarea class="field tall" id="nbody" maxlength="${S.ctx.maxBody || 1000}"></textarea>
            <div class="btns" style="margin-top:1.2vh;justify-content:flex-end"><button class="btn primary" id="nsend">Send ticket</button></div>
        </div>`;
    const fill = () => {
        const c = cats.find(x => x.name === $('ncat').value) || cats[0];
        let o = '';
        for (let i = c.minSeverity; i <= c.maxSeverity; i++) o += `<option value="${i}">${i}${i === 1 ? ' (most urgent)' : ''}</option>`;
        $('nsev').innerHTML = o;
        $('nsev').value = c.maxSeverity;
    };
    $('ncat').onchange = fill;
    fill();
    $('nsend').onclick = async () => {
        const body = $('nbody').value.trim();
        if (!body) return toast('Describe the problem first', false);
        const r = await call('ticketSubmit', { category: $('ncat').value, severity: +$('nsev').value, title: $('ntitle').value.trim(), body });
        if (result(r, 'Ticket sent')) { S.newTicket = false; S.ticketId = r.data; loadMine(); }
    };
}

function renderTicketMine() {
    const t = S.ticket;
    const editable = t.status === 'new';
    $('right').innerHTML = `${ticketHead(t)}<div class="scroll">
        ${editable ? `<textarea class="field tall" id="tbody">${esc(t.body)}</textarea>
            <div class="btns" style="margin-top:1vh;justify-content:flex-end"><button class="btn primary" id="tsave">Save changes</button></div>`
            : `<div class="body">${esc(t.body)}</div>`}
        ${t.response ? `<div class="section">Staff reply</div><div class="body reply">${esc(t.response)}</div>` : ''}
        ${!editable && t.status !== 'closed' ? '<div class="section">Staff are working on this ticket</div>' : ''}
    </div>`;
    if (editable) $('tsave').onclick = async () => {
        const r = await call('ticketEdit', t.id, $('tbody').value);
        if (result(r, 'Saved')) loadMine();
    };
}

/* ---------- help ---------- */

async function loadPages() {
    S.pages = arr(await call('helpList'));
    if (S.tab !== 'help') return;
    const edit = can('help.edit');
    const groups = [];
    S.pages.forEach(p => {
        const c = p.category || 'General';
        let g = groups.find(x => x.name === c);
        if (!g) groups.push(g = { name: c, pages: [] });
        g.pages.push(p);
    });
    $('left').innerHTML = `<div class="head"><div><h2>Help</h2><div class="sub">Guides and rules</div></div>
        ${edit ? '<button class="btn primary" id="hnew">New page</button>' : ''}</div>
        <div class="list">${groups.map(g => `<div class="section">${esc(g.name)}</div>${g.pages.map(p => `
            <div class="row ${p.id === S.pageId ? 'on' : ''} ${p.hidden || p.deleted_at ? 'muted' : ''}" data-id="${p.id}">
                <div class="main"><div class="name">${esc(p.title)}</div></div>
                ${p.deleted_at ? '<span class="chip pink">trash</span>' : p.hidden ? '<span class="chip warn">hidden</span>' : ''}
            </div>`).join('')}`).join('') || '<div class="empty">No help pages yet</div>'}</div>`;
    if (edit) $('hnew').onclick = () => { S.pageId = null; S.page = { title: '', category: '', content: '' }; S.editing = true; renderPage(); };
    $('left').querySelectorAll('.row').forEach(r => r.onclick = () => { S.editing = false; loadPage(+r.dataset.id); });
    if (S.pageId) loadPage(S.pageId, true);
    else if (!S.editing) $('right').innerHTML = `<div class="empty">${S.pages.length ? 'Pick a page on the left' : ''}</div>`;
}

async function loadPage(id, quiet) {
    S.pageId = id;
    if (!quiet) $('left').querySelectorAll('.row').forEach(r => r.classList.toggle('on', +r.dataset.id === id));
    const r = await call('helpGet', id);
    if (!r || !r.ok) { S.pageId = null; return $('right').innerHTML = `<div class="empty">${esc(r && r.msg)}</div>`; }
    S.page = r.data;
    if (S.tab === 'help') renderPage();
}

function renderPage() {
    const p = S.page;
    const edit = can('help.edit');
    if (S.editing) {
        $('right').innerHTML = `<div class="head"><div><h2>${p.id ? 'Edit page' : 'New page'}</h2></div></div>
            <div class="scroll">
                <div class="grid2"><div><label class="lab">Title</label><input class="field" id="etitle" maxlength="80" value="${esc(p.title)}"></div>
                <div><label class="lab">Category</label><input class="field" id="ecat" maxlength="40" value="${esc(p.category)}" placeholder="General"></div></div>
                <label class="lab">Content</label><textarea class="field tall" id="ebody">${esc(p.content)}</textarea>
                <div class="btns" style="margin-top:1.2vh;justify-content:flex-end"><button class="btn" id="ecancel">Cancel</button><button class="btn primary" id="esave">Save page</button></div>
            </div>`;
        $('ecancel').onclick = () => { S.editing = false; p.id ? renderPage() : ($('right').innerHTML = ''); };
        $('esave').onclick = async () => {
            const r = await call('helpSave', { id: p.id, title: $('etitle').value, category: $('ecat').value, content: $('ebody').value });
            if (result(r, 'Saved')) { S.editing = false; S.pageId = r.data; loadPages(); }
        };
        return;
    }
    const tools = edit ? `<div class="btns">
        <button class="btn" data-h="edit">Edit</button>
        <button class="btn" data-h="up">Move up</button><button class="btn" data-h="down">Move down</button>
        ${p.deleted_at ? '<button class="btn" data-h="restore">Restore</button>' : `<button class="btn" data-h="hide">${p.hidden ? 'Show to players' : 'Hide from players'}</button><button class="btn danger" data-h="delete">Move to trash</button>`}
        ${p.deleted_at && can('help.purge') ? '<button class="btn danger" data-h="purge">Delete for good</button>' : ''}
    </div><div class="divider"></div>` : '';
    $('right').innerHTML = `<div class="head"><div><h2>${esc(p.title)}</h2><div class="sub">${esc(p.category || 'General')}${edit && p.updated_by ? ` · last edited by ${esc(p.updated_by)}` : ''}</div></div></div>
        ${tools}<div class="scroll"><div class="body">${esc(p.content) || '<span style="color:var(--dim)">This page is empty.</span>'}</div></div>`;
    $('right').querySelectorAll('[data-h]').forEach(b => b.onclick = () => pageOp(b.dataset.h));
}

async function pageOp(op) {
    if (op === 'edit') { S.editing = true; return renderPage(); }
    const go = async () => {
        const r = await call('helpEdit', op, S.page.id);
        result(r, 'Done');
        if (r && r.ok && op === 'purge') { S.pageId = null; S.page = null; }
        loadPages();
    };
    if (op === 'purge') return confirmBox('Delete for good?', `"${S.page.title}" can't be brought back.`, 'Delete', go);
    go();
}

/* ---------- self ---------- */

function renderSelf() {
    const t = S.toggles || {};
    const tog = (key, label, perm) => can(perm) ? `<div class="toggle ${t[key] ? 'on' : ''}" data-tog="${key}" data-hint="${key}"><span>${label}</span><span class="switch"></span></div>` : '';
    const btn = (key, label, perm) => can(perm) ? `<button class="btn" data-self="${key}" data-hint="${key}">${label}</button>` : '';
    $('left').innerHTML = `<div class="head"><div><h2>Self</h2><div class="sub">Tools that act on you</div></div></div>
        <div class="list">
            ${tog('noclip', 'Noclip', 'admin.noclip')}${tog('invisible', 'Invisible', 'admin.invisible')}${tog('godmode', 'God mode', 'admin.godmode')}
            <div class="section">Health</div><div class="btns">${btn('selfheal', 'Heal', 'admin.revive')}${btn('selfrevive', 'Revive', 'admin.revive')}</div>
            <div class="section">Position</div><div class="btns">${btn('tp_waypoint', 'To waypoint', 'admin.teleport')}${btn('return_self', 'Back to last spot', 'admin.teleport')}
            <button class="btn" data-self="copy_coords" data-hint="copy_coords">Copy coords</button></div>
        </div>`;
    $('right').innerHTML = can('admin.teleport') ? `<div class="head"><div><h2>Teleport</h2><div class="sub">To exact coordinates</div></div></div>
        <div class="grid3"><div><label class="lab">X</label><input class="field" id="cx"></div><div><label class="lab">Y</label><input class="field" id="cy"></div><div><label class="lab">Z</label><input class="field" id="cz"></div></div>
        <div class="btns" style="margin-top:1.2vh"><button class="btn primary" data-self="tp_coords" data-hint="tp_coords">Teleport</button></div>
        <label class="lab" style="margin-top:2vh">Paste vector3 / vector4</label><input class="field mono" id="cpaste" placeholder="vector4(0.0, 0.0, 0.0, 0.0)">
        <div class="section">Last copied</div><div class="body mono" id="clast">-</div>` : '<div class="empty"></div>';
    bindHints($('left'), 'you');
    bindHints($('right'), 'you');
    $('left').querySelectorAll('[data-tog]').forEach(el => el.onclick = () => selfToggle(el.dataset.tog));
    document.querySelectorAll('[data-self]').forEach(el => el.onclick = () => selfAction(el.dataset.self));
    const paste = $('cpaste');
    if (paste) paste.oninput = () => {
        const nums = paste.value.replace(/vector[34]/g, '').match(/-?\d+(\.\d+)?/g) || [];
        if (nums.length >= 3) { $('cx').value = nums[0]; $('cy').value = nums[1]; $('cz').value = nums[2]; }
    };
}

async function selfToggle(key) {
    const on = !S.toggles[key];
    const r = await nui('self', { action: key, data: { enabled: on } });
    if (r && r.ok) { S.toggles = r.data || S.toggles; toast(`${key === 'godmode' ? 'God mode' : key[0].toUpperCase() + key.slice(1)} ${on ? 'on' : 'off'}`, true); }
    else result(r);
    renderSelf();
}

async function selfAction(key) {
    let data = {};
    if (key === 'tp_coords') {
        data = { x: parseFloat($('cx').value), y: parseFloat($('cy').value), z: parseFloat($('cz').value) };
        if ([data.x, data.y, data.z].some(isNaN)) return toast('Enter x, y and z', false);
    }
    const r = await nui('self', { action: key, data });
    if (key === 'copy_coords' && r && r.ok) {
        copy(r.data);
        if ($('clast')) $('clast').textContent = r.data;
        return toast('Copied ' + r.data, true);
    }
    result(r, 'Done');
}

function copy(text) {
    const fallback = () => {
        const ta = document.createElement('textarea');
        ta.value = text;
        document.body.appendChild(ta);
        ta.select();
        try { document.execCommand('copy'); } catch (e) { }
        ta.remove();
    };
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).catch(fallback);
    else fallback();
}

/* ---------- log ---------- */

async function loadLog(more) {
    const before = more && S.log.length ? S.log[S.log.length - 1].id : null;
    const rows = arr(await call('log', S.logSearch, before));
    S.log = more ? S.log.concat(rows) : rows;
    if (S.tab !== 'log') return;
    $('left').innerHTML = `<div class="head"><div><h2>Log</h2><div class="sub">Every logged action, newest first</div></div>
        <input class="search" id="lsearch" style="width:40vh" placeholder="Search category or details" value="${esc(S.logSearch)}"></div>
        <div class="list" id="llist">${S.log.map(l => `<div class="logrow"><span>${fmtTime(l.created_at)}</span><span class="c">${esc(l.category)}${l.severity && l.severity !== 'info' ? ' · ' + esc(l.severity) : ''}</span>
            <span>${esc(l.resource || '')}${l.source ? ' · ID ' + l.source : ''}</span><span class="d">${esc(l.message || l.data || '')}</span></div>`).join('') || '<div class="empty">Nothing found</div>'}
            ${rows.length >= 100 ? '<div class="btns" style="justify-content:center;margin:1vh 0"><button class="btn" id="lmore">Load older</button></div>' : ''}</div>`;
    const s = $('lsearch');
    s.onkeydown = e => { if (e.key === 'Enter') { S.logSearch = s.value; loadLog(); } };
    if ($('lmore')) $('lmore').onclick = () => loadLog(true);
}

/* ---------- wiring ---------- */

$('close').onclick = close;
document.addEventListener('keydown', e => {
    if (e.key !== 'Escape' || $('app').classList.contains('hidden')) return;
    if (!$('modal').classList.contains('hidden')) return closeModal();
    close();
});

window.addEventListener('message', e => {
    const m = e.data || {};
    if (m.action === 'open') open(m.ctx, m.tab);
    else if (m.action === 'close') { clearInterval(S.timer); S.timer = null; closeModal(); $('app').classList.add('hidden'); }
    else if (m.action === 'refresh' && S.ctx) {
        if (m.kind === 'tickets') {
            if (S.tab === 'tickets') loadQueue();
            else if (S.tab === 'mine') loadMine();
            else if (S.ctx.staff && can('tickets.view')) call('tickets', 'queue').then(q => { S.queue = arr(q); renderTabs(); });
        }
        if (m.kind === 'help' && S.tab === 'help' && !S.editing) loadPages();
    }
});
