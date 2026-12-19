// lcore-ui HUD page. Based on Dashing's dashing_utils UI (ui/app.js), used with his permission.
// The client (lcore-ui/client/*.lua) drives it with SendNUIMessage({ action, ... }).
const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'lcore-ui';
const arr = x => Array.isArray(x) ? x : (x && typeof x === 'object' ? Object.values(x) : []);

const $ = id => document.getElementById(id);
const els = {
    interact: $('interact'),
    groups: $('groups'),
    scrollHint: $('scrollHint'),
    dots: $('dots'),
    feed: $('feed'),
    tips: $('tips'),
    objective: $('objective'),
    big: $('big'),
    banner: $('banner'),
    manual: $('manual'),
    manualText: $('manualText'),
    progress: $('progress'),
    progressLabel: $('progressLabel'),
    progressTime: $('progressTime'),
    progressBar: $('progressBar'),
    progressKeys: $('progressKeys'),
    cancelKey: $('cancelKey'),
    useKey: $('useKey'),
};

function post(name, data) {
    return fetch(`https://${resource}/${name}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(data || {}),
    }).catch(() => {});
}

let selected = null;
let pos = { x: 0.58, y: 0.5, follow: false };

function renderMenu(groups, sel) {
    groups = arr(groups);
    selected = sel || null;
    els.groups.textContent = '';
    let count = 0;
    for (const g of groups) {
        const wrap = document.createElement('div');
        wrap.className = 'group';
        if (g.label) {
            const label = document.createElement('div');
            label.className = 'group-label';
            label.textContent = g.label;
            wrap.appendChild(label);
        }
        for (const o of arr(g.options)) {
            const row = document.createElement('div');
            row.className = 'option' + (o.key === selected ? ' selected' : '');
            row.dataset.key = o.key;
            row.textContent = o.label;
            wrap.appendChild(row);
            count++;
        }
        els.groups.appendChild(wrap);
    }
    els.scrollHint.classList.toggle('hidden', count < 2);
    els.interact.classList.toggle('hidden', count === 0);
    place();
}

function setSelected(key) {
    selected = key;
    for (const row of els.groups.querySelectorAll('.option')) {
        row.classList.toggle('selected', row.dataset.key === key);
    }
}

function pulse(key) {
    const row = els.groups.querySelector(`.option[data-key="${CSS.escape(key)}"]`);
    if (!row) return;
    row.classList.remove('pulse');
    void row.offsetWidth;
    row.classList.add('pulse');
}

function place() {
    if (els.interact.classList.contains('hidden')) return;
    const w = window.innerWidth, h = window.innerHeight;
    const rect = els.interact.getBoundingClientRect();
    const margin = h * 0.02;
    let x = pos.x * w;
    let y = pos.y * h;
    x = Math.min(Math.max(x, margin), w - rect.width - margin);
    y = Math.min(Math.max(y, rect.height / 2 + margin), h - rect.height / 2 - margin);
    els.interact.style.setProperty('--x', `${x}px`);
    els.interact.style.setProperty('--y', `${y}px`);
    els.interact.classList.toggle('follow', !!pos.follow);
}

function renderDots(dots) {
    dots = arr(dots);
    while (els.dots.children.length < dots.length) {
        const d = document.createElement('div');
        d.className = 'dot';
        els.dots.appendChild(d);
    }
    while (els.dots.children.length > dots.length) els.dots.lastChild.remove();
    dots.forEach((d, i) => {
        const el = els.dots.children[i];
        el.style.left = `${d.x * 100}vw`;
        el.style.top = `${d.y * 100}vh`;
        el.style.opacity = String(Math.max(0.35, 1 - (d.d || 0) * 0.6));
    });
}

function legacyCopy(text) {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    ta.remove();
    return ok;
}

async function copy(text) {
    let ok = false;
    if (navigator.clipboard && navigator.clipboard.writeText) {
        try {
            await navigator.clipboard.writeText(text);
            ok = true;
        } catch (e) {
            ok = false;
        }
    }
    if (!ok) ok = legacyCopy(text);
    if (ok) showTip({ text: `Copied ${text}`, kind: 'info', raw: true, duration: 3500 });
    post('copyResult', { ok, text });
}

let manualOpen = false;
function openManual(text) {
    manualOpen = true;
    els.manualText.value = text;
    els.manual.classList.remove('hidden');
    window.focus();
    setTimeout(() => {
        els.manualText.focus();
        els.manualText.select();
    }, 30);
}

function closeManual() {
    if (!manualOpen) return;
    manualOpen = false;
    els.manual.classList.add('hidden');
    els.manualText.blur();
    post('copyClosed');
}

document.addEventListener('copy', () => {
    if (!manualOpen) return;
    showTip({ text: `Copied ${els.manualText.value}`, kind: 'info', raw: true, duration: 3500 });
    setTimeout(closeManual, 150);
});

document.addEventListener('keydown', e => {
    if (!manualOpen) return;
    if (e.key === 'Escape' || e.key === 'Enter') {
        e.preventDefault();
        closeManual();
    }
});

els.manualText.addEventListener('mouseup', () => els.manualText.select());

const nconf = { feedMax: 4, tipMax: 5 };

function fadeOut(el, done) {
    if (!el || el.dataset.leaving) return;
    el.dataset.leaving = '1';
    el.classList.add('n-out');
    setTimeout(() => { el.remove(); if (done) done(); }, 360);
}

function timed(el, duration) {
    if (duration > 0) setTimeout(() => fadeOut(el), duration);
}

function trim(container, max) {
    const live = [...container.children].filter(c => !c.dataset.leaving);
    while (live.length > max) fadeOut(live.shift());
}

function showFeed(d) {
    const item = document.createElement('div');
    item.className = 'feed-item';
    if (d.title) {
        const t = document.createElement('div');
        t.className = 'feed-title';
        t.textContent = d.title;
        item.appendChild(t);
    }
    const body = document.createElement('div');
    body.className = 'feed-text';
    body.textContent = d.text;
    item.appendChild(body);
    els.feed.appendChild(item);
    trim(els.feed, nconf.feedMax);
    timed(item, d.duration);
}

const tipIcons = { info: 'i', add: '+', remove: '−', money: '$', pay: '$', error: '!' };

function showTip(d) {
    const kind = tipIcons[d.kind] ? d.kind : 'info';
    const tip = document.createElement('div');
    tip.className = `tip ${kind}`;
    const icon = document.createElement('span');
    icon.className = 'tip-icon';
    icon.textContent = tipIcons[kind];
    const text = document.createElement('span');
    text.className = 'tip-text';
    if (d.raw) text.style.textTransform = 'none';
    text.textContent = d.text;
    tip.append(icon, text);
    els.tips.appendChild(tip);
    trim(els.tips, nconf.tipMax);
    timed(tip, d.duration);
}

function markup(target, text) {
    target.textContent = '';
    const parts = String(text).split(/~([a-z])~/);
    let cls = null;
    parts.forEach((part, i) => {
        if (i % 2 === 1) {
            if (part === 'n') target.appendChild(document.createElement('br'));
            else cls = (part === 'p' || part === 'b') ? `c-${part}` : null;
            return;
        }
        if (!part) return;
        if (cls) {
            const span = document.createElement('span');
            span.className = cls;
            span.textContent = part;
            target.appendChild(span);
        } else {
            target.appendChild(document.createTextNode(part));
        }
    });
}

let objectiveTimer = null;
function showObjective(d) {
    clearTimeout(objectiveTimer);
    if (!d.text) {
        els.objective.classList.remove('on');
        return;
    }
    markup(els.objective, d.text);
    els.objective.classList.add('on');
    if (d.duration > 0) objectiveTimer = setTimeout(() => els.objective.classList.remove('on'), d.duration);
}

function queue(el, build) {
    const q = [];
    let busy = false;
    const next = () => {
        const d = q.shift();
        if (!d) { busy = false; return; }
        busy = true;
        build(d);
        el.classList.remove('on');
        void el.offsetWidth;
        el.classList.add('on');
        setTimeout(() => {
            el.classList.remove('on');
            setTimeout(next, 500);
        }, d.duration > 0 ? d.duration : 4000);
    };
    return d => { q.push(d); if (!busy) next(); };
}

const showBig = queue(els.big, d => {
    els.big.textContent = '';
    const t = document.createElement('div');
    t.className = 'big-title';
    t.textContent = d.title;
    els.big.appendChild(t);
    if (d.subtitle) {
        const s = document.createElement('div');
        s.className = 'big-sub';
        s.textContent = d.subtitle;
        els.big.appendChild(s);
    }
});

const showBanner = queue(els.banner, d => {
    els.banner.textContent = '';
    const t = document.createElement('div');
    t.className = 'banner-title';
    t.textContent = d.title;
    const line = document.createElement('div');
    line.className = 'banner-line';
    els.banner.append(t, line);
    if (d.subtitle) {
        const s = document.createElement('div');
        s.className = 'banner-sub';
        s.textContent = d.subtitle;
        els.banner.appendChild(s);
    }
});

const notifyKinds = { feed: showFeed, tip: showTip, objective: showObjective, big: showBig, banner: showBanner };

function applyNotifyConfig(m) {
    const root = document.documentElement.style;
    const pct = (v, unit) => `${v * 100}${unit}`;
    if (m.feed) {
        root.setProperty('--feed-left', pct(m.feed.left, 'vw'));
        root.setProperty('--feed-top', pct(m.feed.top, 'vh'));
        nconf.feedMax = m.feed.max || nconf.feedMax;
    }
    if (m.tip) {
        root.setProperty('--tip-right', pct(m.tip.right, 'vw'));
        root.setProperty('--tip-bottom', pct(m.tip.bottom, 'vh'));
        nconf.tipMax = m.tip.max || nconf.tipMax;
    }
    if (m.objective) root.setProperty('--objective-bottom', pct(m.objective.bottom, 'vh'));
    if (m.banner) root.setProperty('--banner-top', pct(m.banner.top, 'vh'));
    if (m.progress) root.setProperty('--progress-bottom', pct(m.progress.bottom, 'vh'));
}


// Timed actions -------------------------------------------------------------------------
let action = null;
let actionFrame = 0;

function fmtLeft(ms) {
    const s = Math.max(0, ms) / 1000;
    return s >= 10 ? `${Math.ceil(s)}s` : `${s.toFixed(1)}s`;
}

function drawAction() {
    if (!action) return;
    const left = action.ends - performance.now();
    const done = Math.min(1, Math.max(0, 1 - left / action.duration));
    els.progressBar.style.width = `${done * 100}%`;
    els.progressTime.textContent = fmtLeft(left);
    if (left > 0) actionFrame = requestAnimationFrame(drawAction);
}

function startAction(m) {
    cancelAnimationFrame(actionFrame);
    action = { id: m.id, ends: performance.now() + Math.max(1, m.duration | 0), duration: Math.max(1, m.duration | 0) };
    els.progress.classList.remove('done', 'failed');
    els.progressLabel.textContent = m.label || '';
    els.progressKeys.classList.toggle('hidden', !m.canCancel);
    els.progress.classList.add('on');
    drawAction();
}

function stopAction(m) {
    if (!action || action.id !== m.id) return;
    cancelAnimationFrame(actionFrame);
    action = null;
    els.progress.classList.add(m.done ? 'done' : 'failed');
    setTimeout(() => { if (!action) els.progress.classList.remove('on'); }, m.done ? 250 : 600);
}

function applyKeys(m) {
    if (m.use) els.useKey.textContent = m.use;
    if (m.cancel) els.cancelKey.textContent = m.cancel;
}

window.addEventListener('resize', place);

window.addEventListener('message', e => {
    const m = e.data || {};
    switch (m.action) {
        case 'menu':
            renderMenu(m.groups, m.selected);
            break;
        case 'select':
            setSelected(m.key);
            break;
        case 'pulse':
            pulse(m.key);
            break;
        case 'frame':
            if (typeof m.x === 'number') pos = { x: m.x, y: m.y, follow: m.follow };
            renderDots(m.dots);
            place();
            break;
        case 'copy':
            copy(String(m.text || ''));
            break;
        case 'notify':
            if (notifyKinds[m.kind]) notifyKinds[m.kind](m.data || {});
            break;
        case 'notifyConfig':
            applyNotifyConfig(m);
            break;
        case 'copyManual':
            openManual(String(m.text || ''));
            break;
        case 'actionStart':
            startAction(m);
            break;
        case 'actionStop':
            stopAction(m);
            break;
        case 'keys':
            applyKeys(m);
            break;
    }
});
