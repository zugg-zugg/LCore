// Offline test runner for lcore-rpchat.
//   cd tests && npm install && npm test        (Node 22.13+)
//
// Runs real Lua 5.4 (wasmoon) and real SQLite (node:sqlite). Loads the resource the way
// fxmanifest.lua lists it, on top of tests/mock_vimp.lua (the VI:MP server API), compiles
// the client scripts, syntax-checks web/app.js, then runs tests/test_*.lua. Everything runs
// twice: with keyed database rows and with positional rows (VI:MP documents `rows, cols`
// without saying which shape rows have).
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { DatabaseSync } = require('node:sqlite');
const { LuaFactory } = require('wasmoon');

const RESOURCE = path.resolve(__dirname, '..');
const TESTS = __dirname;
const read = (p) => fs.readFileSync(p, 'utf8');
const filter = process.argv[2] || null;

function sqliteExec(db, sql, paramsJson) {
  try {
    const params = paramsJson ? JSON.parse(paramsJson) : undefined;
    const stmt = db.prepare(sql);
    const args = params === undefined ? [] : Array.isArray(params) ? params : [params];
    const cols = stmt.columns();
    if (cols.length > 0) {
      return JSON.stringify({ kind: 'rows', rows: stmt.all(...args), cols: cols.map((c) => c.name) });
    }
    const r = stmt.run(...args);
    return JSON.stringify({ kind: 'exec', affectedRows: Number(r.changes), insertId: Number(r.lastInsertRowid) });
  } catch (e) {
    return JSON.stringify({ error: String(e.message || e) });
  }
}

async function parseManifest() {
  const lua = await new LuaFactory().createEngine();
  try {
    await lua.doString(read(path.join(TESTS, 'json.lua')));
    lua.global.set('__src', read(path.join(RESOURCE, 'fxmanifest.lua')));
    const out = await lua.doString(`
      local m = { shared = {}, server = {}, client = {}, files = {} }
      local function list(key) return function(t)
        for _, v in ipairs(type(t) == 'table' and t or { t }) do m[key][#m[key] + 1] = v end end end
      local env = setmetatable({
        shared_scripts = list('shared'), shared_script = list('shared'),
        server_scripts = list('server'), server_script = list('server'),
        client_scripts = list('client'), client_script = list('client'),
        files = list('files'), file = list('files'),
      }, { __index = function() return function() end end })
      assert(load(__src, '@fxmanifest.lua', 't', env))()
      return json.encode(m)`);
    return JSON.parse(out);
  } finally {
    lua.global.close();
  }
}

async function runMode(mode, manifest, testFiles) {
  const db = new DatabaseSync(':memory:');
  const lua = await new LuaFactory().createEngine();
  try {
    lua.global.set('__sqlite', (sql, p) => sqliteExec(db, sql, p));
    const load = async (rel, code, compileOnly) => {
      lua.global.set('__path', rel);
      lua.global.set('__code', code);
      await lua.doString(`local f, e = load(__code, '@' .. __path, 't') if not f then error(e, 0) end ${compileOnly ? '' : 'f()'}`);
    };
    await lua.doString(read(path.join(TESTS, 'json.lua')));
    await load('tests/mock_vimp.lua', read(path.join(TESTS, 'mock_vimp.lua')));
    await load('tests/lib.lua', read(path.join(TESTS, 'lib.lua')));
    await lua.doString(`Mock.dbMode = '${mode}'`);
    for (const rel of [...manifest.shared, ...manifest.server]) await load(rel, read(path.join(RESOURCE, rel)));
    // '@other-resource/path' is a file of a sibling resource (lcore-ui's theme bridge).
    const fileOf = (rel) => rel.startsWith('@') ? path.join(RESOURCE, '..', rel.slice(1)) : path.join(RESOURCE, rel);
    for (const rel of manifest.client) await load(rel, read(fileOf(rel)), true);
    await load('tools/logsearch.lua', read(path.join(RESOURCE, 'tools', 'logsearch.lua')), true);
    await lua.doString('Mock.advance(10)'); // runs server/main.lua's boot thread
    for (const f of testFiles) await load(`tests/${f}`, read(path.join(TESTS, f)));
    lua.global.set('__filter', filter || '');
    const summary = JSON.parse(await lua.doString(`
      local s = Test.run(__filter ~= '' and __filter or nil, function(line) Mock.rawPrint(line) end)
      s.harnessErrors = Mock.errors
      return json.encode(s)`));
    return summary;
  } finally {
    lua.global.close();
    db.close();
  }
}

(async () => {
  const manifest = await parseManifest();
  for (const f of manifest.files) {
    if (f.endsWith('.js')) execFileSync(process.execPath, ['--check', path.join(RESOURCE, f)]);
  }
  const testFiles = fs.readdirSync(TESTS).filter((f) => /^test_.*\.lua$/.test(f)).sort();
  console.log(`manifest ok: ${manifest.shared.length} shared, ${manifest.server.length} server, ${manifest.client.length} client, ${manifest.files.length} files; ${testFiles.length} test files`);
  let problems = 0;
  let passed = 0;
  for (const mode of ['keyed', 'array']) {
    console.log(`\n=== database rows: ${mode} ===`);
    const s = await runMode(mode, manifest, testFiles);
    passed += s.passed;
    problems += s.failed + s.harnessErrors;
    if (s.harnessErrors) console.log(`  ${s.harnessErrors} unexpected error(s) in handlers or threads`);
    console.log(`  ${s.passed} passed, ${s.failed} failed`);
  }
  console.log(problems ? `\n${problems} problem(s)` : `\nall ${passed} passed`);
  process.exit(problems ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
