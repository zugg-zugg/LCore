#!/usr/bin/env node
// Discord forum poster for dev notes. No dependencies (Node 18+).
//
//   node tools/discord-post/post.js tags
//   node tools/discord-post/post.js post --title "..." --tags "Bug,High" --body notes.md [--file shot.png] [--dry-run]
//   node tools/discord-post/post.js retag <threadId> --add "PR Open" --remove "WIP"
//   node tools/discord-post/post.js reply <threadId> --body more.md [--file log.txt]
//   node tools/discord-post/post.js pin <threadId>      (needs Manage Threads; unpin <threadId>)
//
// Body comes from --body <file>, --text "<markdown>", or stdin ("--body -").
// Token: DISCORD_BOT_TOKEN env var, else DISCORD_STATE_DIR/.env, else
// ~/.claude/channels/discord/.env (the file the Discord plugin uses).
// Forum: --forum <id>, else DISCORD_FORUM_ID, else the default below.

'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');

const DEFAULT_FORUM_ID = '1583363195660411095';
const API = 'https://discord.com/api/v10';
const MSG_LIMIT = 2000;
const TITLE_LIMIT = 100;
const MAX_TAGS = 5;
const NO_PINGS = { parse: [] }; // never ping @everyone/roles/users by accident

// ---------- args ----------

function parseArgs(argv) {
  const out = { _: [], file: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith('--')) { out._.push(a); continue; }
    const key = a.slice(2);
    if (key === 'dry-run' || key === 'help') { out[key] = true; continue; }
    const val = argv[++i];
    if (val === undefined) die(`--${key} needs a value`);
    if (key === 'file') out.file.push(val); else out[key] = val;
  }
  return out;
}

function die(msg) {
  console.error(`error: ${msg}`);
  process.exit(1);
}

// ---------- token / http ----------

function loadToken() {
  if (process.env.DISCORD_BOT_TOKEN) return process.env.DISCORD_BOT_TOKEN.trim();
  const dir = process.env.DISCORD_STATE_DIR || path.join(os.homedir(), '.claude', 'channels', 'discord');
  const envFile = path.join(dir, '.env');
  let text;
  try { text = fs.readFileSync(envFile, 'utf8'); } catch { die(`no DISCORD_BOT_TOKEN env var and cannot read ${envFile}`); }
  const m = text.match(/^\s*DISCORD_BOT_TOKEN\s*=\s*(.+?)\s*$/m);
  if (!m) die(`DISCORD_BOT_TOKEN not found in ${envFile}`);
  return m[1].replace(/^["']|["']$/g, '');
}

let TOKEN = null;

async function api(method, route, body) {
  const headers = { Authorization: `Bot ${TOKEN}`, 'User-Agent': 'DiscordBot (dev-notes-poster, 1.0)' };
  let payload;
  if (body instanceof FormData) payload = body;
  else if (body !== undefined) { headers['Content-Type'] = 'application/json'; payload = JSON.stringify(body); }

  for (let attempt = 0; attempt < 5; attempt++) {
    const res = await fetch(API + route, { method, headers, body: payload });
    if (res.status === 429) {
      const info = await res.json().catch(() => ({}));
      const wait = Math.ceil((info.retry_after ?? 1) * 1000) + 100;
      await new Promise(r => setTimeout(r, wait));
      continue;
    }
    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (!res.ok) {
      const hint = data?.code === 50013 || data?.code === 50001
        ? ' (bot lacks permission here: needs View Channel, Send Messages, Send Messages in Threads, Attach Files)'
        : '';
      const detail = data?.errors ? ` ${JSON.stringify(data.errors)}` : '';
      throw new Error(`${method} ${route} -> ${res.status}: ${data?.message ?? text}${hint}${detail}`);
    }
    return data;
  }
  throw new Error(`${method} ${route}: still rate limited after 5 tries`);
}

// ---------- body / chunking ----------

async function readBody(args) {
  if (args.text !== undefined) return args.text;
  if (args.body === '-') {
    const chunks = [];
    for await (const c of process.stdin) chunks.push(c);
    return Buffer.concat(chunks).toString('utf8');
  }
  if (args.body) {
    try { return fs.readFileSync(args.body, 'utf8'); } catch (e) { die(`cannot read --body ${args.body}: ${e.message}`); }
  }
  return '';
}

// Split markdown into <=limit pieces on line boundaries. A piece that ends
// inside a ``` block is closed and the block reopened in the next piece.
function chunk(text, limit = MSG_LIMIT) {
  text = text.replace(/\r\n/g, '\n').trim();
  if (!text) return [];
  const pieces = [];
  let cur = '';
  let fence = null; // opening fence line (e.g. "```lua") while inside a code block

  const closeLen = () => (fence ? 4 : 0); // "\n```"
  const flush = () => {
    if (!cur.trim()) { cur = fence ? fence + '\n' : ''; return; }
    pieces.push(fence ? cur.replace(/\n?$/, '\n```') : cur.replace(/\n+$/, ''));
    cur = fence ? fence + '\n' : '';
  };

  for (let line of text.split('\n')) {
    // Hard-split lines that cannot fit on their own.
    while (line.length > limit - 8 - (fence ? fence.length + 1 : 0)) {
      const room = limit - 8 - (fence ? fence.length + 1 : 0) - cur.length;
      if (room < 50) { flush(); continue; }
      cur += line.slice(0, room) + '\n';
      line = line.slice(room);
      flush();
    }
    if (cur.length + line.length + 1 + closeLen() > limit) flush();
    cur += line + '\n';
    if (/^\s*```/.test(line)) fence = fence ? null : line.trim();
  }
  if (cur.trim() && cur.trim() !== fence) pieces.push(cur.replace(/\n+$/, ''));
  return pieces;
}

// ---------- tags ----------

const norm = s => s.toLowerCase().replace(/[\s_\-]+/g, '');

async function getForum(forumId) {
  const ch = await api('GET', `/channels/${forumId}`);
  if (ch.type !== 15 && ch.type !== 16) die(`channel ${forumId} is not a forum (type ${ch.type})`);
  return ch;
}

function resolveTags(forum, names) {
  const avail = forum.available_tags ?? [];
  return names.map(n => {
    const t = avail.find(x => norm(x.name) === norm(n));
    if (!t) die(`unknown tag "${n}". Available: ${avail.map(x => x.name).join(', ')}`);
    return t;
  });
}

const splitList = s => (s ? s.split(',').map(x => x.trim()).filter(Boolean) : []);

// ---------- messages with files ----------

// attachTo: the message object that owns the files (for a forum post, json.message).
function fileForm(json, files, attachTo = json) {
  const form = new FormData();
  attachTo.attachments = files.map((f, i) => ({ id: i, filename: path.basename(f) }));
  form.append('payload_json', JSON.stringify(json));
  files.forEach((f, i) => {
    let buf;
    try { buf = fs.readFileSync(f); } catch (e) { die(`cannot read --file ${f}: ${e.message}`); }
    form.append(`files[${i}]`, new Blob([buf]), path.basename(f));
  });
  return form;
}

function checkFiles(files) {
  if (files.length > 10) die('at most 10 files per message');
  for (const f of files) {
    let st;
    try { st = fs.statSync(f); } catch { die(`file not found: ${f}`); }
    if (st.size > 10 * 1024 * 1024) die(`${f} is over 10 MB (Discord's limit for bots in most servers)`);
  }
}

async function sendMessage(channelId, content, files = []) {
  const json = { content, allowed_mentions: NO_PINGS };
  return api('POST', `/channels/${channelId}/messages`, files.length ? fileForm(json, files) : json);
}

const link = (guildId, channelId) => `https://discord.com/channels/${guildId}/${channelId}`;

// ---------- commands ----------

async function cmdTags(args) {
  const forum = await getForum(args.forum);
  console.log(`Forum #${forum.name} (${forum.id})${forum.flags & 16 ? ' — a tag is required' : ''}`);
  for (const t of forum.available_tags ?? []) {
    console.log(`  ${t.name.padEnd(16)} ${t.id}${t.moderated ? '  (moderated: bot needs Manage Threads)' : ''}`);
  }
}

async function cmdPost(args) {
  const title = (args.title ?? '').trim();
  if (!title) die('--title is required');
  if (title.length > TITLE_LIMIT) die(`--title is ${title.length} chars; Discord allows ${TITLE_LIMIT}`);
  const body = await readBody(args);
  const pieces = chunk(body);
  if (!pieces.length && !args.file.length) die('post needs a body (--body, --text or stdin) or a --file');
  checkFiles(args.file);

  const forum = await getForum(args.forum);
  const tags = resolveTags(forum, splitList(args.tags));
  if (tags.length > MAX_TAGS) die(`Discord allows at most ${MAX_TAGS} tags per post`);
  if ((forum.flags & 16) && !tags.length) die('this forum requires at least one tag (--tags)');

  if (args['dry-run']) {
    console.log(`[dry run] forum #${forum.name}`);
    console.log(`title: ${title}`);
    console.log(`tags:  ${tags.map(t => t.name).join(', ') || '(none)'}`);
    console.log(`files: ${args.file.join(', ') || '(none)'}`);
    pieces.forEach((p, i) => console.log(`\n--- message ${i + 1}/${pieces.length} (${p.length} chars) ---\n${p}`));
    return;
  }

  const first = { content: pieces[0] ?? '', allowed_mentions: NO_PINGS };
  const json = { name: title, applied_tags: tags.map(t => t.id), message: first };
  const thread = await api('POST', `/channels/${forum.id}/threads`,
    args.file.length ? fileForm(json, args.file, first) : json);
  for (const p of pieces.slice(1)) await sendMessage(thread.id, p);

  console.log(`posted: ${title}`);
  console.log(`thread: ${thread.id}`);
  console.log(`link:   ${link(forum.guild_id, thread.id)}`);
}

async function cmdRetag(args) {
  const threadId = args._[1];
  if (!threadId) die('usage: retag <threadId> [--set "A,B"] [--add "A"] [--remove "B"]');
  const thread = await api('GET', `/channels/${threadId}`);
  if (!thread.parent_id) die(`${threadId} is not a thread`);
  const forum = await getForum(thread.parent_id);

  let ids = args.set !== undefined
    ? resolveTags(forum, splitList(args.set)).map(t => t.id)
    : [...(thread.applied_tags ?? [])];
  for (const t of resolveTags(forum, splitList(args.add))) if (!ids.includes(t.id)) ids.push(t.id);
  const drop = new Set(resolveTags(forum, splitList(args.remove)).map(t => t.id));
  ids = ids.filter(id => !drop.has(id));
  if (ids.length > MAX_TAGS) die(`that leaves ${ids.length} tags; Discord allows ${MAX_TAGS}`);

  const names = ids.map(id => forum.available_tags.find(t => t.id === id)?.name ?? id);
  if (args['dry-run']) { console.log(`[dry run] ${thread.name}: ${names.join(', ') || '(none)'}`); return; }
  await api('PATCH', `/channels/${threadId}`, { applied_tags: ids });
  console.log(`${thread.name}: ${names.join(', ') || '(no tags)'}`);
}

async function cmdReply(args) {
  const threadId = args._[1];
  if (!threadId) die('usage: reply <threadId> --body file.md | --text "..." [--file x]');
  const pieces = chunk(await readBody(args));
  if (!pieces.length && !args.file.length) die('reply needs a body or a --file');
  checkFiles(args.file);
  if (args['dry-run']) {
    pieces.forEach((p, i) => console.log(`--- message ${i + 1}/${pieces.length} (${p.length} chars) ---\n${p}\n`));
    return;
  }
  const thread = await api('GET', `/channels/${threadId}`);
  const [head, ...rest] = pieces.length ? pieces : [''];
  await sendMessage(threadId, head, args.file);
  for (const p of rest) await sendMessage(threadId, p);
  console.log(`replied in: ${thread.name}`);
  console.log(`link:       ${link(thread.guild_id, threadId)}`);
}

async function cmdPin(args, pinned) {
  const threadId = args._[1];
  if (!threadId) die(`usage: ${pinned ? 'pin' : 'unpin'} <threadId>`);
  const thread = await api('GET', `/channels/${threadId}`);
  const flags = pinned ? (thread.flags | 2) : (thread.flags & ~2); // 2 = PINNED (forum posts only)
  try {
    await api('PATCH', `/channels/${threadId}`, { flags });
  } catch (e) {
    if (/50013|50001|Missing Permissions|Missing Access/.test(e.message)) {
      die(`bot needs Manage Threads (Manage Posts) in the forum to pin. Or pin it by hand: open the post, ... menu, Pin Post.`);
    }
    throw e;
  }
  console.log(`${pinned ? 'pinned' : 'unpinned'}: ${thread.name}`);
}

const HELP = fs.readFileSync(__filename, 'utf8').split('\n').slice(1, 14).map(l => l.replace(/^\/\/ ?/, '')).join('\n');

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const cmd = args._[0];
  if (!cmd || args.help) { console.log(HELP); return; }
  args.forum = args.forum || process.env.DISCORD_FORUM_ID || DEFAULT_FORUM_ID;
  const run = { tags: cmdTags, post: cmdPost, retag: cmdRetag, reply: cmdReply, pin: a => cmdPin(a, true), unpin: a => cmdPin(a, false) }[cmd];
  if (!run) die(`unknown command "${cmd}" (tags, post, retag, reply, pin, unpin)`);
  // Dry-run replies need no network; everything else needs the token.
  if (!(cmd === 'reply' && args['dry-run'])) TOKEN = loadToken();
  await run(args);
}

if (require.main === module) main().catch(e => die(e.message));
module.exports = { chunk, norm };
