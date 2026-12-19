// lcore-inventory window. Based on Dashing's dashing_inventory (ui/app.js), used with his
// permission. Opened in a browser (no GetParentResourceName) it shows sample items.
const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : null;
const post = (name, data = {}) => RES
    ? fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) }).then(r => r.json()).catch(() => ({ ok: false }))
    : Promise.resolve({ ok: true });

const $ = id => document.getElementById(id);
const arr = x => Array.isArray(x) ? x : (x && typeof x === 'object' ? Object.values(x) : []);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const S = { left: null, right: null, others: [], hotbar: 5, sel: null, giving: false, layout: {} };

const itemAt = (side, slot) => {
    const c = side === 'l' ? S.left : S.right;
    return c ? arr(c.items).find(x => x.slot === slot) : null;
};

const badImages = new Set();
window.noImage = (img, file, label) => {
    badImages.add(file);
    const span = document.createElement('span');
    span.className = 'name';
    span.textContent = label;
    img.replaceWith(span);
};

function face(it) {
    const name = `<span class="name">${esc(it.label)}</span>`;
    if (!it.image || badImages.has(it.image)) return name;
    return `<img class="icon" src="images/${esc(it.image)}" alt="" onerror="noImage(this, ${esc(JSON.stringify(it.image))}, ${esc(JSON.stringify(it.label))})">`;
}

function amount(it) {
    return it.display ? `<span class="amt">${esc(it.display)}</span>` : '';
}

function fill(side, c, cols) {
    const items = arr(c.items);
    $(side + 'Title').textContent = c.title;
    $(side + 'Slots').textContent = `${items.length} / ${c.slots} slots`;
    $(side + 'Weight').textContent = c.weightText || '';
    const fill = typeof c.fill === 'number' ? c.fill : null;
    $(side + 'Bar').style.width = ((fill || 0) * 100) + '%';
    $(side + 'Bar').parentElement.classList.toggle('heavy', fill !== null && fill > 0.9);
    $(side + 'Bar').parentElement.classList.toggle('hidden', fill === null);
    const grid = $(side + 'Grid');
    grid.style.setProperty('--cols', cols);
    const by = {};
    items.forEach(it => by[it.slot] = it);
    let html = '';
    for (let s = 1; s <= c.slots; s++) {
        const it = by[s];
        const sel = it && S.sel && S.sel.side === side && S.sel.slot === s;
        const hot = side === 'l' && s <= S.hotbar;
        html += `<div class="slot${it ? ' filled' : ''}${it && it.equipped ? ' equipped' : ''}${sel ? ' sel' : ''}${hot ? ' hot' : ''}" data-side="${side}" data-slot="${s}">`
            + `<span class="num">${s}</span>${it ? face(it) + amount(it) : ''}</div>`;
    }
    grid.innerHTML = html;
}

function detail() {
    const box = $('detail');
    const it = S.sel && itemAt(S.sel.side, S.sel.slot);
    if (!it) { S.sel = null; S.giving = false; box.innerHTML = '<div class="empty">Select an item.</div>'; return; }
    let acts = '';
    if (S.giving) {
        acts = `<div class="give"><input id="giveId" type="number" min="1" placeholder="Player ID">`
            + (it.amount > 1 ? `<input id="giveAmt" type="number" min="1" max="${it.amount}" value="${it.amount}">` : '')
            + `<button class="primary" data-act="giveSend">Give</button><button data-act="giveCancel">Cancel</button></div>`;
    } else {
        const a = [];
        if (it.usable) a.push(`<button class="primary" data-act="use">${it.useLabel || (it.bag ? 'Open' : 'Use')}</button>`);
        if (S.sel.side === 'l') a.push('<button data-act="give">Give</button>');
        if (it.amount > 1) a.push('<button data-act="split">Split</button>');
        if (!(S.sel.side === 'r' && S.right && S.right.id === 'ground')) a.push('<button data-act="drop">Drop</button>');
        acts = `<div class="actions">${a.join('')}</div>`;
    }
    box.innerHTML = `<div class="title">${esc(it.label)}</div><div class="sub">${esc(it.detail)}</div>`
        + (it.description ? `<div class="desc">${esc(it.description)}</div>` : '') + acts;
    if (S.giving) $('giveId').focus();
}

function tabs() {
    const list = arr(S.others);
    $('tabs').classList.toggle('hidden', list.length < 2);
    $('tabs').innerHTML = list.map(o => `<button class="${S.right && o.id === S.right.id ? 'on' : ''}" data-tab="${esc(o.id)}">${esc(o.title)}</button>`).join('');
}

function render() {
    fill('l', S.left, 5);
    $('rPanel').classList.toggle('hidden', !S.right);
    if (S.right) {
        $('rEyebrow').textContent = S.right.eyebrow || '';
        fill('r', S.right, S.right.slots > 12 ? 5 : 4);
    }
    tabs();
    detail();
}

function place(panel, pos) {
    const el = $(panel + 'Panel');
    if (pos && typeof pos.x === 'number') {
        el.style.left = (pos.x * 100) + 'vw';
        el.style.top = (pos.y * 100) + 'vh';
        el.style.right = 'auto';
    } else {
        el.style.left = el.style.top = el.style.right = '';
    }
}

function applyLayout() {
    place('l', S.layout.l);
    place('r', S.layout.r);
}

let drag = null;
let lastClick = null;

document.addEventListener('pointerdown', e => {
    if (e.button !== 0) return;
    const handle = e.target.closest('.handle');
    if (handle) {
        const panel = handle.closest('.panel');
        const r = panel.getBoundingClientRect();
        drag = { kind: 'panel', panel, side: panel.dataset.side, dx: e.clientX - r.left, dy: e.clientY - r.top };
        panel.classList.add('moving');
        e.preventDefault();
        return;
    }
    const slot = e.target.closest('.slot.filled');
    if (slot) {
        drag = { kind: 'item', side: slot.dataset.side, slot: +slot.dataset.slot, x: e.clientX, y: e.clientY, el: slot, ghost: null };
        e.preventDefault();
    }
});

document.addEventListener('pointermove', e => {
    if (!drag) return;
    if (drag.kind === 'panel') {
        const w = window.innerWidth, h = window.innerHeight, r = drag.panel.getBoundingClientRect();
        const x = Math.max(0, Math.min(w - r.width, e.clientX - drag.dx));
        const y = Math.max(0, Math.min(h - r.height, e.clientY - drag.dy));
        drag.pos = { x: x / w, y: y / h };
        place(drag.side, drag.pos);
        return;
    }
    if (!drag.ghost) {
        if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 6) return;
        const it = itemAt(drag.side, drag.slot);
        if (!it) { drag = null; return; }
        const g = document.createElement('div');
        g.className = 'slot filled ghost';
        g.innerHTML = face(it) + amount(it);
        document.body.appendChild(g);
        drag.ghost = g;
        drag.el.classList.add('lifted');
    }
    drag.ghost.style.left = e.clientX + 'px';
    drag.ghost.style.top = e.clientY + 'px';
    drag.ghost.classList.toggle('half', e.shiftKey);
    const over = document.elementFromPoint(e.clientX, e.clientY);
    document.querySelectorAll('.slot.over').forEach(x => x.classList.remove('over'));
    const target = over && over.closest('.slot');
    if (target && target !== drag.el) target.classList.add('over');
    document.body.classList.toggle('outside', !(over && over.closest('.panel')));
});

document.addEventListener('pointerup', e => {
    if (!drag) return;
    const d = drag;
    drag = null;
    if (d.kind === 'panel') {
        d.panel.classList.remove('moving');
        if (d.pos) {
            S.layout[d.side] = d.pos;
            post('invLayout', S.layout);
        }
        return;
    }
    if (!d.ghost) {
        const now = Date.now();
        if (lastClick && lastClick.side === d.side && lastClick.slot === d.slot && now - lastClick.t < 400) {
            lastClick = null;
            post('invUse', { side: d.side, slot: d.slot });
            return;
        }
        lastClick = { side: d.side, slot: d.slot, t: now };
        S.sel = { side: d.side, slot: d.slot };
        S.giving = false;
        render();
        return;
    }
    d.ghost.remove();
    d.el.classList.remove('lifted');
    document.body.classList.remove('outside');
    document.querySelectorAll('.slot.over').forEach(x => x.classList.remove('over'));
    const over = document.elementFromPoint(e.clientX, e.clientY);
    const target = over && over.closest('.slot');
    if (target) {
        const toSide = target.dataset.side, toSlot = +target.dataset.slot;
        if (toSide === d.side && toSlot === d.slot) return;
        post('invMove', { fromSide: d.side, fromSlot: d.slot, toSide, toSlot, half: e.shiftKey });
        S.sel = { side: toSide, slot: toSlot };
    } else if (!(over && over.closest('.panel, .pills'))) {
        post('invDrop', { side: d.side, slot: d.slot, half: e.shiftKey });
        S.sel = null;
    }
});

document.addEventListener('dblclick', e => {
    const handle = e.target.closest('.handle');
    if (handle) {
        const side = handle.closest('.panel').dataset.side;
        delete S.layout[side];
        place(side, null);
        post('invLayout', S.layout);
    }
});

document.addEventListener('click', e => {
    const tab = e.target.closest('[data-tab]');
    if (tab) { post('invTab', { id: tab.dataset.tab }); return; }
    const act = e.target.closest('[data-act]');
    if (!act || !S.sel) return;
    const a = act.dataset.act, base = { side: S.sel.side, slot: S.sel.slot };
    if (a === 'give') { S.giving = true; detail(); }
    else if (a === 'giveCancel') { S.giving = false; detail(); }
    else if (a === 'giveSend') {
        const target = parseInt($('giveId').value, 10) || 0;
        const amt = $('giveAmt') ? parseInt($('giveAmt').value, 10) : undefined;
        post('invGive', { ...base, target, amount: amt });
        S.giving = false;
    }
    else if (a === 'use') post('invUse', base);
    else if (a === 'split') post('invSplit', base);
    else if (a === 'drop') { post('invDrop', base); S.sel = null; }
});

document.addEventListener('keydown', e => {
    if (e.key === 'Escape') {
        if (S.giving) { S.giving = false; detail(); return; }
        post('invClose');
    }
    if (e.key === 'Enter' && S.giving) document.querySelector('[data-act="giveSend"]').click();
});

window.addEventListener('message', e => {
    const d = e.data || {};
    if (d.action === 'open' || d.action === 'update') {
        S.left = d.left; S.right = d.right || null; S.others = arr(d.others); S.hotbar = d.hotbar || 5;
        if (d.action === 'open') {
            S.sel = null; S.giving = false;
            S.layout = d.layout && typeof d.layout === 'object' ? d.layout : {};
            applyLayout();
        }
        $('app').classList.remove('hidden');
        render();
    } else if (d.action === 'close') {
        $('app').classList.add('hidden');
        S.sel = null; S.giving = false;
    }
});

// Browser preview with sample items.
if (!RES) {
    const sample = {
        action: 'open', hotbar: 5,
        left: { id: 'pockets', title: 'Pockets', eyebrow: 'Inventory', slots: 10, fill: 0.42, weightText: '10.5 / 25.0 kg', items: [
            { slot: 1, name: 'phone', label: 'Phone', amount: 1, detail: '0.2 kg', description: 'A prepaid smartphone.', usable: false },
            { slot: 2, name: 'cash', label: 'Cash', amount: 520, display: '$520', detail: '$520 · 0.0 kg' },
            { slot: 3, name: 'water', label: 'Water bottle', amount: 2, display: '×2', detail: '2 of 20 · 1.0 kg', usable: true, description: 'Still mineral water.' },
            { slot: 4, name: 'pistol', label: 'Pistol', amount: 1, detail: '1.1 kg · Serial K4D2QX · 12 rounds · Equipped', usable: true, useLabel: 'Put away', equipped: true },
            { slot: 6, name: 'backpack', label: 'Backpack', amount: 1, detail: '3.4 kg', usable: true, bag: true },
            { slot: 7, name: 'ammo_pistol', label: 'Pistol ammo', amount: 48, display: '×48', detail: '48 of 250 · 0.5 kg', usable: true, useLabel: 'Load' },
        ] },
        right: { id: 'ground', title: 'Ground', eyebrow: 'Nearby', slots: 20, weightText: '0.3 kg', items: [
            { slot: 1, name: 'bread', label: 'Bread', amount: 1, detail: '0.3 kg', usable: true },
        ] },
        others: [{ id: 'ground', title: 'Ground' }, { id: 'bag:9', title: 'Backpack' }],
    };
    window.dispatchEvent(new MessageEvent('message', { data: sample }));
    S.sel = { side: 'l', slot: 3 };
    render();
}
