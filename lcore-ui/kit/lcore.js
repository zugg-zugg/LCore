// LCore UI kit script: the light/dark theme every LCore page follows, and small helpers.
// Based on Dashing's dashing_utils UI kit (dashing.js), used with his permission.
//
// A page loads nui://lcore-ui/kit/lcore.css and nui://lcore-ui/kit/lcore.js before its own
// files. Its resource's client includes '@lcore-ui/client/bridge.lua', which answers the
// page's 'lcoreTheme' callback and passes theme changes on, so every page switches together.
//
//   LCoreUI.nui(name, data)    POST to this page's own resource; resolves to the JSON reply
//   LCoreUI.theme()            'dark' | 'light'
//   LCoreUI.onTheme(fn)        called with the new mode
//   LCoreUI.esc(text)          HTML-escaped text; LCoreUI.arr(x) list from array or object
(function () {
  const root = document.documentElement;
  const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'lcore-ui';
  const listeners = [];

  function nui(name, data) {
    return fetch(`https://${resource}/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=UTF-8' },
      body: JSON.stringify(data || {}),
    }).then(r => r.json()).catch(() => null);
  }

  function apply(mode) {
    if (mode !== 'light' && mode !== 'dark') return;
    if (root.dataset.theme === mode) return;
    root.dataset.theme = mode;
    listeners.forEach(fn => { try { fn(mode); } catch (e) { console.error(e); } });
  }

  const LCoreUI = {
    version: '1.0.0',
    resource,
    nui,
    arr: x => Array.isArray(x) ? x : (x && typeof x === 'object' ? Object.values(x) : []),
    esc: s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])),
    theme: () => root.dataset.theme || 'dark',
    applyTheme: apply,
    onTheme: fn => { listeners.push(fn); },
  };

  if (root.dataset.theme !== 'light' && root.dataset.theme !== 'dark') root.dataset.theme = 'dark';
  window.LCoreUI = LCoreUI;

  window.addEventListener('message', e => {
    const d = e.data;
    if (d && typeof d.lcoreTheme === 'string') apply(d.lcoreTheme);
  });

  // Tells the client this page has the kit (shown by /diag) and asks for the current theme.
  const css = getComputedStyle(root).getPropertyValue('--lc-pink').trim() !== '';
  nui('lcoreTheme', { kit: LCoreUI.version, css }).then(r => { if (r && r.theme) apply(r.theme); });
})();
