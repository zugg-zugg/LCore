// Offline test runner for the LCore resources.
//   cd tools/test-runner && npm install && npm test
// Loads lcore-core and every lcore-* feature resource exactly as their fxmanifest.lua files
// list them (shared + server scripts, '@resource/file' includes resolved), each with its own
// globals, into one Lua 5.4. VI:MP's server API is emulated by harness/vimp_stub.lua and
// VimpDbQuery is backed by one in-memory SQLite database shared by all of them, as in game.
// Runs twice: once with keyed rows and server-side coordinates, once with positional rows
// (rows + cols) and client-reported coordinates only, since VI:MP does not document which
// row shape it returns.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { DatabaseSync } = require('node:sqlite');
const { LuaFactory } = require('wasmoon');

const ROOT = path.resolve(path.join(__dirname, '..', '..'));
// Start order, as server.cfg ensures them.
const RESOURCES = ['lcore-core', 'lcore-economy', 'lcore-inventory', 'lcore-shops', 'lcore-jobs',
  'lcore-appearance', 'lcore-devtools', 'lcore-admin', 'lcore-discord'];
const HARNESS = path.join(__dirname, 'harness');
const read = (p) => fs.readFileSync(p, 'utf8');
function globToRegex(pattern) {
  let re = '';
  for (let i = 0; i < pattern.length; i++) {
    const c = pattern[i];
    if (c === '*' && pattern[i + 1] === '*') { re += '.*'; i++; if (pattern[i + 1] === '/') i++; }
    else if (c === '*') re += '[^/]*';
    else if (c === '?') re += '[^/]';
    else re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return new RegExp('^' + re + '$');
}

function walk(dir, base = '') {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = base ? `${base}/${entry.name}` : entry.name;
    if (entry.isDirectory()) out.push(...walk(path.join(dir, entry.name), rel));
    else out.push(rel);
  }
  return out;
}

// Returns [{ rel, file }] in manifest order; '@other/path' reads that resource's file.
function expand(patterns, allFiles, resDir) {
  const out = [];
  for (const p of patterns) {
    if (p.startsWith('@')) {
      const m = /^@([^/]+)\/(.+)$/.exec(p);
      const file = m && path.join(ROOT, m[1], m[2]);
      if (!file || !fs.existsSync(file)) throw new Error(`manifest includes a missing file: ${p}`);
      out.push({ rel: `${m[1]}/${m[2]}`, file });
      continue;
    }
    if (!/[*?]/.test(p)) {
      if (!allFiles.includes(p)) throw new Error(`manifest lists a missing file: ${p}`);
      out.push({ rel: p, file: path.join(resDir, p) });
      continue;
    }
    const re = globToRegex(p);
    const matches = allFiles.filter((f) => re.test(f)).sort();
    if (!matches.length) throw new Error(`manifest glob matched nothing: ${p}`);
    out.push(...matches.map((f) => ({ rel: f, file: path.join(resDir, f) })));
  }
  const seen = new Set();
  return out.filter((e) => (seen.has(e.file) ? false : seen.add(e.file)));
}

function sqliteExec(db, sql, paramsJson) {
  try {
    const params = paramsJson ? JSON.parse(paramsJson) : undefined;
    const stmt = db.prepare(sql);
    const args = params === undefined ? [] : Array.isArray(params) ? params : [params];
    const cols = stmt.columns();
    if (cols.length > 0) {
      const rows = stmt.all(...args);
      return JSON.stringify({ kind: 'rows', rows, cols: cols.map((c) => c.name) });
    }
    const r = stmt.run(...args);
    return JSON.stringify({ kind: 'exec', affectedRows: Number(r.changes), insertId: Number(r.lastInsertRowid) });
  } catch (e) {
    return JSON.stringify({ error: String(e.message || e) });
  }
}

async function runMode(mode, resources) {
  const db = new DatabaseSync(':memory:');
  const lua = await new LuaFactory().createEngine();
  try {
    lua.global.set('__sqlite', (sql, p) => sqliteExec(db, sql, p));
    lua.global.set('__readResourceFile', (res, rel) => {
      const file = path.join(ROOT, res, rel);
      return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : undefined;
    });
    const load = async (rel, code, res, fn = 'loadFile') => {
      lua.global.set('__path', rel);
      lua.global.set('__src', code);
      lua.global.set('__res', res);
      await lua.doString(`Harness.${fn}(__path, __src, __res)`);
    };

    await lua.doString(read(path.join(HARNESS, 'json.lua')));
    await lua.doString(read(path.join(HARNESS, 'vimp_stub.lua')));
    await lua.doString(`Harness.dbMode = '${mode.db}'; Harness.setServerCoords(${mode.serverCoords}); Harness.convars.lcore_tests = '1'`);

    for (const r of resources) {
      await lua.doString(`Harness.newResource('${r.name}')`);
      for (const e of [...r.shared, ...r.server]) await load(e.rel, read(e.file), r.name);
      // Client scripts run in the game; here they are only compiled to catch syntax errors.
      for (const e of r.client) await load(e.rel, read(e.file), r.name, 'compileOnly');
      if (r.name === 'lcore-core') {
        // utils_flow first: net_flow ends by stopping lcore-core.
        await load('harness/utils_flow.lua', read(path.join(HARNESS, 'utils_flow.lua')), r.name);
        await load('harness/characters_flow.lua', read(path.join(HARNESS, 'characters_flow.lua')), r.name);
        await load('harness/inventory_flow.lua', read(path.join(HARNESS, 'inventory_flow.lua')), r.name);
        await load('harness/admin_flow.lua', read(path.join(HARNESS, 'admin_flow.lua')), r.name);
        await load('harness/net_flow.lua', read(path.join(HARNESS, 'net_flow.lua')), r.name);
        // Faster hashing for the run; the crypto suite checks real vectors separately.
        await lua.doString("Harness.env('lcore-core').LCore.Config.Server.accounts.pbkdf2Iterations = 2000");
      }
      await lua.doString(`Harness.startResource('${r.name}'); Harness.run(30000, function() local L = Harness.env('${r.name}').LCore return L and L.ready end)`);
    }

    const status = JSON.parse(await lua.doString(
      "local out = {} for _, m in ipairs(Harness.env('lcore-core').LCore.Modules.list()) do out[#out+1] = m.name .. '=' .. m.state end return json.encode(out)"));
    console.log('  modules: ' + status.join(', '));
    return JSON.parse(await lua.doString('return Harness.runTests()'));
  } finally {
    lua.global.close();
    db.close();
  }
}

async function readManifest(name) {
  const dir = path.join(ROOT, name);
  const lua = await new LuaFactory().createEngine();
  try {
    await lua.doString(read(path.join(HARNESS, 'json.lua')));
    await lua.doString(read(path.join(HARNESS, 'vimp_stub.lua')));
    lua.global.set('__src', read(path.join(dir, 'fxmanifest.lua')));
    return JSON.parse(await lua.doString('return Harness.parseManifest(__src)'));
  } finally {
    lua.global.close();
  }
}

// VI:MP sends players only a resource's own shared, client and `files` entries; '@other/file'
// entries in shared_scripts or client_scripts never arrive (VI-MP docs/FIVEM-COMPAT.md). So
// those must be loaded by the resource's include.lua, and each file it loads on the client
// must be one its owner sends.
async function checkClientIncludes() {
  const names = fs.readdirSync(ROOT).filter((n) => n.startsWith('lcore-') && fs.existsSync(path.join(ROOT, n, 'fxmanifest.lua')));
  const sent = {};
  const manifests = {};
  for (const name of names) {
    const m = await readManifest(name);
    manifests[name] = m;
    for (const p of [...m.shared, ...m.client]) {
      if (p.startsWith('@')) throw new Error(`${name}: '${p}' in shared/client scripts never reaches players; load it from include.lua`);
    }
    const dir = path.join(ROOT, name);
    sent[name] = new Set(expand([...m.shared, ...m.client, ...m.files], walk(dir), dir).map((e) => e.rel));
  }
  for (const name of names) {
    const file = path.join(ROOT, name, 'include.lua');
    if (!fs.existsSync(file)) continue;
    const src = read(file);
    const m = manifests[name];
    if (![...m.shared, ...m.client].includes('include.lua')) throw new Error(`${name}: include.lua is not in its manifest`);
    for (const list of ['SHARED', 'CLIENT']) {
      const block = new RegExp(`local ${list} = \\{([^}]*)\\}`).exec(src);
      if (!block) throw new Error(`${name}/include.lua: no ${list} list`);
      for (const ref of block[1].match(/'[^']+'/g) || []) {
        const [, res, rel] = /^'([^/]+)\/(.+)'$/.exec(ref);
        if (!sent[res] || !sent[res].has(rel)) throw new Error(`${name}/include.lua: ${res}/${rel} is not a file ${res} sends to players`);
      }
    }
  }
  console.log(`client includes ok (${names.length} manifests)`);
}

// A color-scheme on html, body or :root makes the browser paint its default (dark) page
// background behind a transparent page; in VI:MP that covers the game. Pages must set it on
// inner elements only.
function checkPageColorScheme() {
  const names = fs.readdirSync(ROOT).filter((n) => n.startsWith('lcore-') && fs.existsSync(path.join(ROOT, n, 'fxmanifest.lua')));
  let count = 0;
  for (const name of names) {
    for (const rel of walk(path.join(ROOT, name)).filter((f) => /\.(css|html)$/.test(f) && !f.includes('node_modules'))) {
      const src = read(path.join(ROOT, name, rel)).replace(/\/\*[\s\S]*?\*\//g, '');
      if (/<meta[^>]+name=["']color-scheme/i.test(src)) throw new Error(`${name}/${rel}: <meta name="color-scheme"> darkens the page background in game`);
      for (const m of src.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
        const sel = m[1].split(',').map((s) => s.trim());
        if (/color-scheme\s*:/.test(m[2]) && sel.some((s) => /^(html|body|:root)$/.test(s))) {
          throw new Error(`${name}/${rel}: color-scheme on '${m[1].trim()}' paints a background over the game; set it on inner elements`);
        }
      }
      count++;
    }
  }
  console.log(`page color-scheme ok (${count} files)`);
}

(async () => {
  const resources = [];
  for (const name of RESOURCES) {
    const dir = path.join(ROOT, name);
    const allFiles = walk(dir);
    const lua = await new LuaFactory().createEngine();
    await lua.doString(read(path.join(HARNESS, 'json.lua')));
    await lua.doString(read(path.join(HARNESS, 'vimp_stub.lua')));
    lua.global.set('__src', read(path.join(dir, 'fxmanifest.lua')));
    const manifest = JSON.parse(await lua.doString('return Harness.parseManifest(__src)'));
    lua.global.close();
    for (const f of expand(manifest.files, allFiles, dir)) {
      if (f.file.endsWith('.js')) execFileSync(process.execPath, ['--check', f.file]);
    }
    const r = {
      name,
      shared: expand(manifest.shared, allFiles, dir),
      server: expand(manifest.server, allFiles, dir),
      client: expand(manifest.client, allFiles, dir),
    };
    if (manifest.meta.name !== name) throw new Error(`${name}: fxmanifest name is ${manifest.meta.name}`);
    console.log(`${name}: manifest ok (${r.shared.length} shared, ${r.server.length} server, ${r.client.length} client)`);
    resources.push(r);
  }

  await checkClientIncludes();
  checkPageColorScheme();

  const modes = [
    { name: 'keyed rows + server coords', db: 'keyed', serverCoords: true },
    { name: 'positional rows + client-reported coords', db: 'array', serverCoords: false },
  ];
  let failed = 0;
  for (const mode of modes) {
    console.log(`\n=== ${mode.name} ===`);
    const s = await runMode(mode, resources);
    failed += s.failed + s.harnessErrors;
    if (s.harnessErrors) console.log(`  ${s.harnessErrors} unexpected runtime error(s) in handlers/threads`);
    for (const f of s.failures) console.log('  FAILED: ' + f);
  }
  console.log(failed ? `\n${failed} problem(s)` : '\nall passed');
  process.exit(failed ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
