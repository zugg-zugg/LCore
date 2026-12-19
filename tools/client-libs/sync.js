// VI:MP sends a client only the files inside each resource: '@other-resource/file.lua'
// entries are dropped from what a client gets (VI-MP server/src/resources.rs, client_files),
// although the server still loads them. So every client-side '@' include is kept as a copy
// under <resource>/client-lib/<from-resource>/<path>, listed in the manifest instead:
//   client_scripts: the copy replaces the '@' entry.
//   shared_scripts: the copy goes just before the '@' entry. Clients load only the copy; the
//                   server loads both, and the original (loaded last) wins there.
//
//   node tools/client-libs/sync.js          copy the files again and fix the manifests
//   node tools/client-libs/sync.js --check  fail if a copy is missing or out of date (run by the tests)
//
// Run it after changing any file that other resources include (lcore-core/shared/lcore.lua,
// config/core.lua, client/platform.lua, client/lib.lua, lcore-ui/client/bridge.lua, ...).
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(path.join(__dirname, '..', '..'));
const HEADER = '-- Copy of @%s for the client (VI:MP sends clients only the files inside a resource).\n-- Do not edit: change the original and run node tools/client-libs/sync.js.\n';

function blocks(src) {
  const out = [];
  const re = /(shared_scripts|client_scripts)\s*\{([\s\S]*?)\}/g;
  let m;
  while ((m = re.exec(src))) out.push({ kind: m[1], start: m.index, end: re.lastIndex, body: m[2] });
  return out;
}

function copyPath(inc) { return 'client-lib/' + inc.slice(1); }

function expected(inc) {
  const from = path.join(ROOT, inc.slice(1));
  if (!fs.existsSync(from)) throw new Error(`${inc}: original missing`);
  return HEADER.replace('%s', inc.slice(1)) + fs.readFileSync(from, 'utf8');
}

function resources() {
  return fs.readdirSync(ROOT).filter((d) => fs.existsSync(path.join(ROOT, d, 'fxmanifest.lua')));
}

function run(check) {
  const problems = [];
  for (const res of resources()) {
    const file = path.join(ROOT, res, 'fxmanifest.lua');
    let src = fs.readFileSync(file, 'utf8');
    const wanted = new Set();
    for (const b of blocks(src).reverse()) {
      const lines = b.body.split('\n');
      const next = [];
      for (const line of lines) {
        const m = /^(\s*)'(@[^']+)'(,?)(.*)$/.exec(line);
        if (!m) { next.push(line); continue; }
        const [, indent, inc, comma, rest] = m;
        const copy = copyPath(inc);
        wanted.add(inc);
        if (b.kind === 'client_scripts') {
          next.push(`${indent}'${copy}'${comma}${rest}`);
        } else {
          const prev = next.length ? next[next.length - 1].trim() : '';
          if (prev !== `'${copy}',`) next.push(`${indent}'${copy}',`);
          next.push(line);
        }
      }
      // A copy listed already (client_scripts after a first run) still needs to stay fresh.
      for (const line of lines) {
        const m = /^\s*'client-lib\/([^']+)'/.exec(line);
        if (m) wanted.add('@' + m[1]);
      }
      const body = next.join('\n');
      if (body !== b.body) src = src.slice(0, b.start) + b.kind + ' {' + body + '}' + src.slice(b.end);
    }
    if (src !== fs.readFileSync(file, 'utf8')) {
      if (check) problems.push(`${res}/fxmanifest.lua lists an '@' file for clients without its copy`);
      else fs.writeFileSync(file, src);
    }
    for (const inc of wanted) {
      const target = path.join(ROOT, res, copyPath(inc));
      const body = expected(inc);
      const have = fs.existsSync(target) ? fs.readFileSync(target, 'utf8') : null;
      if (have === body) continue;
      if (check) problems.push(`${res}/${copyPath(inc)} is ${have === null ? 'missing' : 'out of date'}`);
      else {
        fs.mkdirSync(path.dirname(target), { recursive: true });
        fs.writeFileSync(target, body);
      }
    }
  }
  return problems;
}

module.exports = { check: () => run(true), sync: () => run(false) };

if (require.main === module) {
  const check = process.argv.includes('--check');
  const problems = run(check);
  if (problems.length) {
    for (const p of problems) console.error('  ' + p);
    console.error(check ? 'client copies out of date: run node tools/client-libs/sync.js' : '');
    process.exit(1);
  }
  console.log(check ? 'client copies up to date' : 'client copies written');
}
