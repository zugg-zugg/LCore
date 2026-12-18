// Offline test runner for lcore-core.
//   cd tools/test-runner && npm install && npm test
// Loads the resource exactly as its fxmanifest.lua lists it (shared + server scripts) into
// Lua 5.4, with VI:MP's server API emulated by harness/vimp_stub.lua and VimpDbQuery backed
// by an in-memory SQLite database. Runs twice: once with keyed rows and server-side
// coordinates, once with positional rows (rows + cols) and client-reported coordinates only,
// since VI:MP does not document which row shape it returns.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { DatabaseSync } = require('node:sqlite');
const { LuaFactory } = require('wasmoon');

const RESOURCE = path.resolve(process.argv[2] || path.join(__dirname, '..', '..', 'lcore-core'));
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

function expand(patterns, allFiles) {
  const out = [];
  for (const p of patterns) {
    if (p.startsWith('@')) throw new Error(`cross-resource include not supported offline: ${p}`);
    if (!/[*?]/.test(p)) {
      if (!allFiles.includes(p)) throw new Error(`manifest lists a missing file: ${p}`);
      out.push(p);
      continue;
    }
    const re = globToRegex(p);
    const matches = allFiles.filter((f) => re.test(f)).sort();
    if (!matches.length) throw new Error(`manifest glob matched nothing: ${p}`);
    out.push(...matches);
  }
  return [...new Set(out)];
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

async function runMode(mode, manifest, allFiles) {
  const db = new DatabaseSync(':memory:');
  const lua = await new LuaFactory().createEngine();
  try {
    lua.global.set('__sqlite', (sql, p) => sqliteExec(db, sql, p));
    const load = async (rel, code, fn = 'loadFile') => {
      lua.global.set('__path', rel);
      lua.global.set('__src', code);
      await lua.doString(`Harness.${fn}(__path, __src)`);
    };

    await lua.doString(read(path.join(HARNESS, 'json.lua')));
    await lua.doString(read(path.join(HARNESS, 'vimp_stub.lua')));
    await lua.doString(`Harness.dbMode = '${mode.db}'; Harness.setServerCoords(${mode.serverCoords})`);

    for (const rel of [...expand(manifest.shared, allFiles), ...expand(manifest.server, allFiles)]) {
      await load(rel, read(path.join(RESOURCE, rel)));
    }
    // Client scripts run in the game; here they are only compiled to catch syntax errors.
    for (const rel of expand(manifest.client, allFiles)) {
      await load(rel, read(path.join(RESOURCE, rel)), 'compileOnly');
    }
    await load('harness/net_flow.lua', read(path.join(HARNESS, 'net_flow.lua')));

    await lua.doString('Harness.boot()');
    const status = JSON.parse(await lua.doString(
      "local out = {} for _, m in ipairs(LCore.Modules.list()) do out[#out+1] = m.name .. '=' .. m.state end return json.encode(out)"));
    console.log('  modules: ' + status.join(', '));
    return JSON.parse(await lua.doString('return Harness.runTests()'));
  } finally {
    lua.global.close();
    db.close();
  }
}

(async () => {
  const allFiles = walk(RESOURCE);
  const lua = await new LuaFactory().createEngine();
  await lua.doString(read(path.join(HARNESS, 'json.lua')));
  await lua.doString(read(path.join(HARNESS, 'vimp_stub.lua')));
  lua.global.set('__src', read(path.join(RESOURCE, 'fxmanifest.lua')));
  const manifest = JSON.parse(await lua.doString('return Harness.parseManifest(__src)'));
  lua.global.close();
  for (const f of expand(manifest.files, allFiles)) {
    if (f.endsWith('.js')) execFileSync(process.execPath, ['--check', path.join(RESOURCE, f)]);
  }
  console.log(`manifest ok: ${manifest.shared.length} shared, ${manifest.server.length} server, ${manifest.client.length} client entries, ${manifest.files.length} files`);

  const modes = [
    { name: 'keyed rows + server coords', db: 'keyed', serverCoords: true },
    { name: 'positional rows + client-reported coords', db: 'array', serverCoords: false },
  ];
  let failed = 0;
  for (const mode of modes) {
    console.log(`\n=== ${mode.name} ===`);
    const s = await runMode(mode, manifest, allFiles);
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
