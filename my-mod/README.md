# my-mod: a text-based roleplay framework for VI:MP

`my-mod` is a modular roleplay framework written in Lua 5.4 for the server and the client. Players log in with a username and password, then create or pick a character (first and last name, age, sex, backstory) on a minimal web UI that can be fully re-themed. Communication is text only: chat is ranged and in character, and voice is never started.

The server is authoritative for everything. The client only displays information and sends requests.

## Contents

1. [Install and run locally](#install-and-run-locally)
2. [Architecture](#architecture)
3. [Player flow](#player-flow)
4. [Appearance](#appearance)
5. [Configuration](#configuration)
6. [Adding a module](#adding-a-module)
7. [Public API](#public-api)
8. [Events and hooks](#events-and-hooks)
9. [Commands](#commands)
10. [Security model](#security-model)
11. [Tests](#tests)
12. [VERIFY list](#verify-list)

## Install and run locally

1. Put this `my-mod` folder (or a link to it) in the VI:MP release's `server\resources\`.
2. Add the lines from `server.cfg.example` to `server\server.cfg`. Put your own license in the `add_principal` line; the `players` console command shows it.
3. Start `vimp-server.exe --cfg server\server.cfg --bind 127.0.0.1:7788`, then connect from `vimp.exe` to `127.0.0.1:7788`.

The local server in `../LOCALSERVER` is already set up this way. See `../LOCAL-SERVER-SETUP.md` for the full walkthrough.

With `set vimp_autoreload 1`, any edit restarts the resource. Everyone who is connected is saved and then sent back to the login screen.

## Architecture

```
my-mod/
  fxmanifest.lua           load order: namespace -> config -> shared -> core -> modules -> API -> tests -> boot
  config/                  all settings in one place (server.lua is server-only)
  shared/                  MyMod namespace, results, utilities, validation (used by both sides)
  server/core/             the framework itself; features never edit these files
    platform.lua           every VI:MP server call (the one place to fix an API name)
    log.lua  crypto.lua  db.lua  hooks.lua  migrations.lua  modules.lua
    permissions.lua  sessions.lua  rpc.lua  commands.lua  api.lua  boot.lua
  server/modules/<name>/module.lua   one folder per feature, self-registering
  client/                  platform wrappers, NUI + RPC bridge, flow, commands
  web/                     single-page UI (login, select, create, panels, HUD)
  tests/                   test framework and suites (run in-server and offline)
```

**Core** provides:
- the database layer with transactions;
- the migration runner;
- the module registry;
- the hook bus;
- sessions;
- RPC, with validation and rate limiting;
- command helpers;
- ACE permissions;
- exports.

**Modules** (`accounts`, `characters`, `economy`, `inventory`, `shops`, `jobs`, `chat`, `admin`) each own their tables and migrations. They talk to each other only through hooks and the `MyMod.*` service tables.

| Module | Depends on | Tables |
|---|---|---|
| accounts | none | `mymod_accounts` |
| characters | accounts | `mymod_characters` |
| economy | characters | `mymod_money`, `mymod_transactions` (shared ledger) |
| inventory | economy | `mymod_inventory` |
| shops | inventory | none (config only) |
| jobs | economy | `mymod_character_jobs` |
| chat | characters | none |
| admin | characters, economy, inventory, jobs | none |

Core owns `mymod_schema_migrations`. All tables have a `mymod_` prefix because every resource shares one `vimp.db`.

**Results.** Every service returns `{ ok = true, data = ... }` or `{ ok = false, error = 'code', message = 'Readable text', details = {...} }`. Database errors and Lua errors are caught at the service boundary and come back as `internal_error`, so a failure never crashes the server.

**Transactions.** `DB.transaction` and `DB.atomic` wrap `BEGIN` and `COMMIT`. Nested calls become savepoints. A callback registered with `DB.afterCommit` runs only after the outermost commit, so hooks such as `money:changed` never fire for a change that was later rolled back. Never call `Wait()` inside a transaction.

## Player flow

1. **Join.** The player is put in a private routing bucket (`isolationBucketBase + id`), frozen and hidden.
2. **Login or register.** The web UI sends `auth:login` or `auth:register`. The server hashes with PBKDF2-SHA256, checks lockouts, and refuses an account that is already online.
3. **Character select.** Cards show each character's name, age, sex, job, cash, bank, backstory and when they last played. From here the player can play, delete (by typing the full name) or create a character, within `maxPerAccount`.
4. **Create.** The player enters first name, last name, age, sex and backstory. The server validates, normalises names to title case and enforces uniqueness of the full name.
5. **Appearance.** A character without a saved look gets the creator on first spawn, in a private bucket: a base person (face, skin and build come with the ped model), then hair, eyes, clothes and accessories on top. Saving locks the look; staff reopen it with `/resetlook`. See [Appearance](#appearance).
6. **Play.** The player moves to bucket 0. Their display name becomes the character's name, they spawn at their saved position or the default spawn, and the HUD appears.
7. **Switch or leave.** `/switchchar`, a disconnect or a resource stop saves position and playtime and runs cleanup hooks.

**Why a web UI.** Login and character creation need free-text input (names, passwords, a long backstory). VI:MP prompts and `DrawVimpText`/`DrawVimpRect` cannot take typed input. The web UI also makes the whole look configurable through CSS variables.

To style it without the game, open `web/index.html` in a browser. It runs on mock data.

## Appearance

GTA VI dresses a person in MetaPed items, one per slot. The face, skin, teeth and body belong to the ped model and break when moved to another person, so the creator picks a **person** first. **Hair style, hair colour, facial hair, eyes, top, trousers, shoes, hat, glasses and necklace** are chosen on top (slot ids in `config/appearance.lua`, found with the appearance lab).

- `server/modules/appearance` stores the look in `mymod_appearance` (person, a choice per slot, locked), checks every choice, and adds it to the spawn message through the `character:spawning` hook.
- `client/appearance.lua` puts the look on at spawn and runs the creator. `client/outfit.lua` holds the shared outfit and camera helpers.
- **People** come from `data/people.lua`: 401 adult GTA VI models with sex, age and build (names from Kerosene, MIT; nudist models left out). The creator offers those of the character's sex, with Age and Build filters. Remove models that dress badly.
- Until there is a curated item list, the creator offers every item the **appearance lab** has recorded, minus items only ever seen on the other sex (`server/modules/applab`, `/lab`, developer only). On a new server, collect them first: `/lab dump` near people.
- Without a scripted camera, dragging in the creator turns the character instead.
- An item that does not fit the chosen body is not put on; the creator says so.

## Configuration

| File | What |
|---|---|
| `config/core.lua` | Server name, character limit, sexes, validation rules, blocked names, currency |
| `config/ui.lua` | Branding text, every colour, font, radius, blur, panel width, HUD layout, player customisation toggle, keys |
| `config/items.lua` | Item registry (label, weight, max stack, usable/consume, use text) and carry weight |
| `config/jobs.lua` | Jobs, grades, salaries, paycheck interval, default duty |
| `config/shops.lua` | Shops, coordinates, radius, buy/sell prices, payment account |
| `config/appearance.lua` | Creator sections and their game slots, which are optional, lock after creation, camera presets |
| `config/server.lua` | Server-only: password hashing, login limits, spawn point, isolation bucket, ped models, starting money, chat ranges, RPC rate limit, autosave |

If `allowPlayerCustomization` is on, players can change UI scale, HUD corner, HUD visibility and accent colour with `/uisettings`. These settings are stored on the player's own machine.

## Adding a module

Example: a housing feature. Create `server/modules/housing/module.lua`. The manifest glob `server/modules/*/module.lua` picks it up, and no core file changes.

```lua
local DB, ok, err = MyMod.DB, MyMod.ok, MyMod.err

local Housing = {}
MyMod.Housing = Housing

function Housing.buy(characterId, propertyId)
    return DB.atomic(function()
        local price = 50000
        DB.must(MyMod.Economy.removeMoney(characterId, 'bank', price, 'housing:buy:' .. propertyId))
        DB.exec('INSERT INTO mymod_housing_owners (property_id, character_id, bought_at) VALUES (?, ?, ?)',
            { propertyId, characterId, os.time() })
        return ok({ propertyId = propertyId })
    end)
end

MyMod.Modules.register({
    name = 'housing',
    dependsOn = { 'economy' },
    migrations = {
        { version = 1, name = 'create_owners', up = {
            [[CREATE TABLE IF NOT EXISTS mymod_housing_owners (
                property_id TEXT PRIMARY KEY,
                character_id INTEGER NOT NULL,
                bought_at INTEGER NOT NULL)]],
        } },
        -- Later: { version = 2, name = 'add_locked', up = { 'ALTER TABLE mymod_housing_owners ADD COLUMN locked INTEGER NOT NULL DEFAULT 1' } },
    },
    onStart = function()
        MyMod.Hooks.on('character:deleting', function(ch)
            DB.exec('DELETE FROM mymod_housing_owners WHERE character_id = ?', { ch.id })
        end)
        MyMod.RPC.register('housing:buy', {
            stage = 'playing', exclusive = true,
            schema = { propertyId = { type = 'string', max = 32 } },
        }, function(src, session, p)
            return Housing.buy(session.character.id, p.propertyId)
        end)
    end,
})
```

Rules:
- Never edit a migration that has shipped. Add the next version instead.
- Each step runs in its own transaction.
- A module whose dependency fails, is missing, or forms a cycle is not started. The rest of the framework keeps running.

**As a separate resource.** Call `exports['my-mod']:registerModule({...})` (and `registerRpc`, `on`) from your own resource. When that resource stops, its modules, RPCs and hooks are removed.

## Public API

Inside `my-mod`, use the service tables directly. From other resources, use `exports['my-mod']:<name>(...)`. Calls return results unless noted.

| Export | Notes |
|---|---|
| `getSession(src)` | `{src, stage, accountId, username, character, onDuty}` or nil |
| `getCharacter(src)` / `getCharacterId(src)` | Active character (copy) or id |
| `getPlayerByCharacterId(id)` | Server id or nil |
| `getBalance(charId)` | `{cash, bank}` |
| `addMoney(charId, 'cash'\|'bank', amount, reason)` | Positive whole amount |
| `removeMoney(charId, account, amount, reason)` | Fails with `insufficient_funds` and changes nothing |
| `transfer(fromId, toId, amount, reason, fromAcc?, toAcc?)` | Atomic; defaults bank to bank |
| `addItem` / `removeItem(charId, item, count, reason)` | Registry, stack and weight checks |
| `getItemCount(charId, item)` / `getInventory(charId)` | |
| `getJob(charId)` / `setJob(charId, job, grade, reason)` / `setDuty(src, bool)` | |
| `hasPermission(src, aceObject)` | Plain boolean |
| `notify(src, message, kind)` | Toast (`info`/`success`/`error`/`warning`) |
| `on(hook, fn)` / `off(id)` | Hook subscription |
| `registerModule(def)` / `registerRpc(name, opts, fn)` | Extensions from other resources |

Internal services include:
- `MyMod.Accounts.register/authenticate/setPassword/changePassword`
- `MyMod.Characters.create/delete/select/get/listForAccount/positionOf/addSummaryProvider`
- `MyMod.Economy.*`, `MyMod.Inventory.*` (including `registerUsable`), `MyMod.Shops.buy/sell`, `MyMod.Jobs.*`, `MyMod.Chat.say/emote/...`

## Events and hooks

**Hooks.** These are in-process. Subscribe with `MyMod.Hooks.on(name, fn, priority)`. Every emitted hook is also fired as the local server event `my-mod:hook:<name>`, for `AddEventHandler` in other resources.

| Hook | Arguments | When |
|---|---|---|
| `framework:ready` | none | After all modules started |
| `module:started` | name | Each module |
| `account:registered` | accountId, username | |
| `account:login` / `account:logout` | src, session / src, accountId, username | |
| `character:beforeCreate` | accountId, input | Veto with `return false, 'reason'` |
| `character:creating` / `character:deleting` | character | Inside the transaction; raising aborts it |
| `character:created` / `character:deleted` | character / id, accountId | After commit |
| `character:loaded` / `character:unloaded` | src, character (, reason) | Select / switch, drop, stop |
| `character:spawning` | src, character, spawn | Before the spawn message goes out; add fields to `spawn` |
| `money:changed` | charId, account, delta, newBalance, reason | After commit |
| `item:changed` | charId, item, delta, newCount, reason | After commit |
| `job:changed` | charId, job, grade, oldJob, oldGrade | After commit |
| `job:duty` | charId, onDuty | |
| `session:closing` | src, session, reason | `dropped` or `resource_stop` |

**Network.** All net events are namespaced `my-mod:`:
- `my-mod:rpc` carries client requests to the server: name, id, payload.
- `my-mod:rpc:result` carries the server's reply.
- `my-mod:push` carries server updates to the client: event, payload. The push events are `session:stage`, `character:spawn`, `hud:update`, `ui:notify` and `inventory:changed`.

**RPC names.**
- Auth: `session:ready`, `auth:login`, `auth:register`, `auth:logout`, `auth:changePassword`.
- Appearance: `appearance:open`, `appearance:save`.
- Characters: `characters:list`, `characters:create`, `characters:delete`, `characters:select`, `characters:switch`, `characters:position`.
- Economy, inventory, shops, jobs: `economy:balance`, `inventory:get`, `inventory:use`, `inventory:discard`, `shops:open`, `shops:buy`, `shops:sell`, `jobs:get`, `jobs:toggleDuty`.

## Commands

**Players (while playing):**
- Chat and messaging: plain chat is in-character speech; `/me`, `/do`, `/shout` (`/s`), `/whisper` (`/w`), `/b` (local OOC), `/ooc`, `/pm <id> <text>`.
- Money: `/balance`, `/pay <id> <amount>`, `/transfer <id> <amount>`, `/deposit <amount>`, `/withdraw <amount>`.
- Work: `/duty`, `/job`.
- UI: `/inventory` (or the I key), `/shop [name]`, `/uisettings`, `/switchchar`, `/hud`. These are server commands that push `ui:panel` / `ui:hudToggle` to the client: VI:MP sends typed `/commands` to the server, and client-registered commands only run from key bindings.

**Admins.** Each command needs `command.<name>` and also works from the server console. A target is a server id, or `c<characterId>` for any character, including offline ones.

| Command | Usage |
|---|---|
| `givemoney` / `takemoney` | `<target> <cash\|bank> <amount>` |
| `giveitem` | `<target> <item> [count]` |
| `setjob` | `<target> <job> [grade]` |
| `listchars` | `[username]`: online players, or every character of an account |
| `resetpassword` | `<username> <newPassword>` |
| `unlockaccount` | `<username>` |
| `resetlook` | `<target>`: unlock a character's appearance and open the creator (on their next spawn if offline) |
| `lab` | Appearance lab, developer only: `/lab help` |
| `mymod` | Module status and schema versions |
| `mymod_test` | Console only, needs `set mymod_tests 1`: runs the test suite in-server |

## Security model

- **Every client request is untrusted.** The RPC dispatcher checks the source id, request shape, a per-player token-bucket rate limit, session stage and a typed schema, in that order.
- **Handlers only see schema fields.** Extra keys from a client (for example `cash = 999999`) are dropped.
- **Money, items, jobs and characters change only through server services.** No RPC accepts a balance, price or job. Shop prices come from config only.
- **All SQL uses bound parameters.** The only values placed into SQL text are column names checked against an allow-list (`cash`/`bank`).
- **Overdrafts are blocked twice.** A conditional `UPDATE` and a `CHECK (>= 0)` constraint both prevent them. Multi-step operations (transfer, buy, sell) run in one transaction, so a failure cannot duplicate or lose anything.
- **Passwords.**
  - Hashing: PBKDF2-HMAC-SHA256 with a 16-byte salt, verified against RFC test vectors in the tests.
  - Comparison: constant time.
  - Unknown usernames: they take the same hashing time as real ones.
  - Lockouts: a connection is kicked after `maxFailedLoginsPerConnection` failures, and an account is locked after `lockAfterFailedLogins` failures.
  - Logging: passwords are never logged.
- **Passwords cross the VI:MP network as plain values.** Whether VI:MP encrypts its traffic is undocumented. Tell players not to reuse passwords from elsewhere.
- **Player position is client-reported** when the server cannot read it, and it is range-checked. It only gates shop proximity, chat range and `/pay` distance, never prices or amounts.

## Tests

**Offline.** This uses real Lua 5.4 through wasmoon and real SQLite through `node:sqlite`, and needs Node 22.13 or newer:

```
cd tools\test-runner
npm install
npm test
```

The runner:
- loads the resource the way its `fxmanifest.lua` lists it;
- emulates the VI:MP server API (`tools/test-runner/harness/vimp_stub.lua`);
- compiles the client scripts and checks `web/app.js`;
- runs every suite twice, once with keyed DB rows and server coordinates, once with positional rows and client-reported coordinates;
- runs an end-to-end network suite with simulated players: login, character flow, forged payloads, rate limits, shops, chat, ACE-gated admin commands, paychecks, disconnects and resource stop.

**In-server.** Run this against the real `VimpDbQuery`, on a dev server only:

```
set mymod_tests 1      (in server.cfg)
mymod_test             (server console; optional filter, e.g. "mymod_test economy")
```

Suites cover validation, crypto, the DB layer (including transaction rollback on the real connection), migrations, economy, inventory, shops, jobs, accounts and characters. They create temporary accounts and characters with random names and delete them afterwards.

## VERIFY list

Each assumption below sits in one wrapper and is marked `-- VERIFY:` in the code.

**Confirmed on VI:MP 0.3.4** (real `vimp-server.exe`, in-server suite 59/59):
- `game 'common'` and `lua54 'yes'` in the manifest;
- `print` output;
- `exports` as a callable table;
- `VimpDbQuery` with `?` parameters;
- `BEGIN`/`SAVEPOINT`/`COMMIT`/`ROLLBACK` on one connection;
- `CHECK` constraints;
- migrations.

**Still open** (needs a player connected):

| Where | Assumption |
|---|---|
| `server/core/platform.lua` `P.setState` | State bag setter is `Player(id).state:set(key, value, replicated)` |
| `server/core/platform.lua` `P.getServerCoords` | Server-side `GetEntityCoords(GetPlayerPed(id))`. If missing, client-reported positions are used |
| `server/modules/chat` | The built-in chat fires a cancelable server `chatMessage(playerId, name, message)` for typed lines |
| `client/platform.lua` | `GetEntityHeading`, `FreezeEntityPosition`, `SetEntityVisible`, `SetEntityInvincible`, `SetEntityCoords`, `SetEntityHeading` exist for GTA VI with FiveM signatures |
| `client/platform.lua` `kvpGet/kvpSet` | Client KVP is `GetResourceKvpString` / `SetResourceKvp` |
| `config/shops.lua`, `config/server.lua` | Shop coordinates and models are unset for GTA VI. Spawn uses `vimp_spawn` |
