# LCore RPChat

A roleplay text chat for VI:MP: ranged speech, quick actions, radio, departments, private messages, replies and threads, a speech queue, typing and AFK indicators, a server log with search, and a chat window players can move, restyle and resize.

Written in Lua 5.4. The server makes every decision about who hears what. The client only draws the chat and sends what the player typed. It runs standalone, or with the LCore framework (`my-mod`) for character names, jobs and items.

Platform note: VI:MP is the GTA VI multiplayer platform (`vimp-server` / `vimp.asi`), not GTA IV. Everything here targets VI:MP 0.3.4's documented API.

## Contents

1. [API assumptions](#api-assumptions)
2. [File tree](#file-tree)
3. [Install](#install)
4. [Using it](#using-it)
5. [Configuration](#configuration)
6. [Public API](#public-api)
7. [Security model](#security-model)
8. [Tests](#tests)
9. [Extensions](#extensions)

## API assumptions

Every engine call goes through one of two adapter files: `server/adapter.lua` (`RPChat.Engine`) or `client/adapter.lua` (`RPChatClient.Engine`). If a VI:MP name differs, it is fixed in that one place. Each call is checked for existence and wrapped in `pcall`, so a missing native turns one feature off and logs a warning. Nothing crashes.

**Documented in VI:MP's SERVER-API.md / CLIENT-API.md, used as documented:**

| Area | Calls |
|---|---|
| Events | `RegisterNetEvent`, `AddEventHandler`, `TriggerClientEvent`, `TriggerServerEvent`, `TriggerEvent`, `CancelEvent`; server events `playerJoining`, `playerDropped`, `chatMessage` (cancelable), `onResourceStop` |
| Players | `GetPlayers`, `GetPlayerName`, `GetPlayerIdentifierByType`, `IsPlayerAceAllowed`, `Player(id).state:set` |
| Position | Server `GetPlayerPed(id)` (equals the server id) and `GetEntityCoords` (last reported position; `0,0,0` means unknown). Client `PlayerPedId`, `GetEntityCoords(ped, true, false)`, `GetVehiclePedIsIn` |
| Commands | `RegisterCommand`, `ExecutePlayerCommand` (documented "for custom chat resources"), `RegisterRawKeymap` (virtual-key code), `RegisterKeyMapping` |
| UI | NUI on WebView2: `ui_page`, `SendNUIMessage`, `RegisterNUICallback`, `SetNuiFocus` |
| Storage | Client KVP `GetResourceKvpString` / `SetResourceKvp` / `DeleteResourceKvp`. Server `VimpDbQuery` (shared SQLite `vimp.db`), `SaveResourceFile`, `LoadResourceFile` |
| Runtime | `CreateThread`, `Wait`, `SetTimeout`, `GetGameTimer`, `GetConvar`, `exports`, `json`, `os.time` |
| Native chat | `setr vimp_ui_chat off` hides VI:MP's built-in chat window |

**Not documented, so marked VERIFY in the code with a safe fallback:**

| Assumption | Fallback if wrong |
|---|---|
| `GetPlayerRoutingBucket` (FiveM name) | Everyone is treated as in bucket 0 |
| `VimpDbQuery` row shape (keyed or positional) | Both are accepted. The tests run in both modes |
| `GetInvokingResource` | Registrations from other resources are not removed automatically when they stop |
| Function references passed across resources (`registerCommand`, `on`, `registerTransform` from another resource) | Use the server events in [Events](#events) instead |
| `NetworkIsSessionStarted` (client) | Treated as started |
| A hidden native chat (`vimp_ui_chat off`) does not keep the `T` key for itself | Change `ui.openKey` |
| `SetGameKeyboardBlocked` and `SetGameMouseBlocked` keep the keys and the mouse from the game while the chat is open | `SetGameMouseBlocked` is newer than VI:MP 0.3.4: without it the client logs one line, the camera may turn, and the window can be moved with the arrow keys instead |
| WebView2 inside the game allows `speechSynthesis`, `navigator.clipboard` and `<a download>` | Each one is feature-detected and has a fallback (see [Accessibility](#accessibility) and [Local chat log](#local-chat-log)) |

**Not available, so not used:**
- Client file I/O (`io` is blocked in the client). The player's chat log is stored in client KVP instead, whose file (`vimp-kvp-<resource>.txt`) the docs place in the client data folder.
- A text-to-speech API in VI:MP itself. TTS uses the browser engine's speech synthesis when present, and otherwise fires a hook (`lcore-rpchat:tts`) with no backend shipped.
- 3D-to-screen projection on the client. Chat bubbles above heads are therefore left as a future extension.

**C#.** Nothing in this feature set needs it. Every capability is reachable from Lua (positions, ACE, database, files, NUI), and VI:MP's C# runtime is off by default (`vimp_csharp 0`). No C# plugin is included. If one is needed later, for example to append log files without rewriting them, it can sit behind `RPChat.Engine` without touching feature code.

## File tree

```
lcore-rpchat/
  fxmanifest.lua          load order
  config.lua              every admin setting, documented inline (server-only)
  server.cfg.example      lines to add to server.cfg
  shared/util.lua         pure helpers (UTF-8, strings)
  server/
    adapter.lua           RPChat.Engine: the only file calling VI:MP server functions
    integration.lua       framework adapter: character names, departments, items
    sanitize.lua          input cleaning, caps, repeats, profanity
    ratelimit.lua         token buckets, duplicate filter, auto-mute counter
    logformat.lua         LCRP1 log line format, parser, query language, SQL builder
    registry.lua          channels, commands, kinds, transforms, hooks (all data)
    format.lua            templates -> display segments; shout and try transforms
    players.lua           per-player state: frequency, ignore list, mutes, presence
    spatial.lua           positions (server, or checked client reports) and proximity grid
    history.lua           recent messages for replies and threads
    logstore.lua          server log in vimp.db: buffered writes, retention, search, export
    kinds.lua             delivery kinds: proximity, global, direct, radio, department, scene
    pipeline.lua          the one path every message takes
    presence.lua          typing, AFK, scenes
    commands.lua          /radio /ignore /chatmute /chatlog /chathelp ...
    net.lua               client events (validated, rate-limited), client config
    api.lua               exports for other resources
    main.lua              boot and timers
  client/
    adapter.lua           RPChatClient.Engine: the only client file calling natives
    keys.lua              key names <-> virtual-key codes, reserved keys
    main.lua              open/close, NUI bridge, KVP settings and history
  web/                    chat window (index.html, style.css, app.js)
  tools/logsearch.lua     standalone log search (any Lua 5.4)
  tests/                  mock VI:MP engine, test suites, Node runner
```

## Install

1. Copy `lcore-rpchat` into the server's `resources` folder.
2. Add the lines from `server.cfg.example` to `server.cfg`:
   - `setr vimp_ui_chat off` hides VI:MP's own chat window.
   - `ensure lcore-rpchat` starts the resource.
   - With my-mod, add `set mymod_modules_off "chat"`. Otherwise my-mod's basic chat module also handles `/me`, `/pm` and the rest.
   - Grant `rpchat.admin` (or the narrower `rpchat.mute` / `rpchat.logs`) to staff.
3. Keep `ensure chat`. Its join, leave and death lines arrive through `chat:addMessage` and appear in the RPChat window as system lines.

It works with no configuration. With my-mod running, names are character names and players on the login screen can neither send nor receive chat. Without it, names are player names.

## Using it

**Opening the chat.** Press **T** (the server default, which players can rebind). Enter sends the line and closes the chat, so you are straight back in the game; press T again for the next line (`ui.closeOnSend = false` keeps it open after sending). Enter on an empty box also closes it. Esc closes. Messages fade after a while when the window is closed.

**The window.** It starts locked: no frame, no title bar, no buttons, only the messages and the input line, with the current channel shown as a coloured label before it (Tab changes it) and a faint âš™ after it. To move, resize or restyle it, unlock it with `/chatlayout` or in settings. A dashed frame with a move bar appears; drag any of its four corners to resize.

On a VI:MP without `SetGameMouseBlocked`, moving the mouse also turns the game camera, so the window can be laid out without it too: while unlocked, **arrow keys** move the window, **Shift+arrows** resize it, **Ctrl** makes the step one pixel, **Enter** locks it and **Tab** goes back to typing.

**Game input while the chat is open.** `ui.blockGameInput` stops the game reacting while the chat has focus. Typed keys are kept from the game with VI:MP's `SetGameKeyboardBlocked`, and the mouse (camera, clicks, wheel) with `SetGameMouseBlocked`, both released when the chat closes. VI:MP also keeps the mouse from the game by itself while a page holds the cursor; the chat asks anyway, so it does not depend on how the page takes the focus. A VI:MP that does not have `SetGameMouseBlocked` yet logs one line, and the arrow keys still work. Neither has been confirmed in game yet. Lock it again with the bar's Lock button or `/chatlayout`. While locked, appearance and layout settings cannot be changed by accident.

**Keys in the chat window:**

| Key | Action |
|---|---|
| Enter | Send and close the chat. With an empty box, sends the next queued line, or just closes when nothing is queued. The chat's own commands (`/chatlayout`, `/search`...) keep it open |
| Shift+Enter | Add the line to the speech queue instead of sending it |
| Up / Down | Previous lines you sent |
| Tab / Shift+Tab | Cycle the channel menu (where plain text goes) |
| Esc | Close the copy box, settings or chat log, cancel a reply, leave thread view, then close the chat |

**Channels and commands.** These are the defaults; all of them are in `config.lua`.

| Command | Channel | Default reach |
|---|---|---|
| plain text, `/l`, `/say` | Local | 15 m |
| `/w` | Whisper | 2 m |
| `/low` | Low | 6 m |
| `/s` | Shout (bold, upper case, "!") | 40 m |
| `/mp` | Megaphone (needs a vehicle or a `megaphone` item) | 90 m |
| `/ooc`, `/o` | Global OOC | everyone |
| `/b` | Local OOC | 15 m |
| `/pm <id or name> <text>` | Private | sender and target |
| `/radio <freq>` then `/r <text>` | Radio | your frequency. People within 2.5 m hear your side |
| `/dep [dept] <text>` | Department | your department's members |
| `/me` `/do` `/ame` `/try` | Quick actions (italic, own colours) | 10-15 m |
| `/scene <text>` | Scene | shown nearby now, and once to anyone who comes within 12 m in the next hour |

**Addressing someone.** `/local @John Hey, can I talk to you?` (or `@12`, `@John_Smith`) is still heard by everyone in range. The window shows "(to John Smith)" and highlights the line for John. Only people who can hear the message can be addressed.

**Replies and threads.** Hover a message:
- â†© replies to it. Your line then shows a quote of the original, and the server checks that you actually received it.
- ðŸ§µ shows the whole conversation.
- â˜† saves it. In the chat log window, â˜… lists saved messages.
- â§‰ copies it.

The server can switch each of these off, and `/search` too, in `ui.features` (see [Configuration](#configuration)). With replies off, the server also refuses replies sent by a modified client.

**Command help.** `/chathelp` opens a separate window listing every command the player may use, grouped (talking, commands, staff, chat window), each with its other names and a one-line description. It has a search box, can be moved by its title bar and resized from any corner, and remembers where it was. Clicking a command puts it in the input line. The descriptions come from `description` on each channel and command in `config.lua`; channels added through the API without one get a line based on their reach. From the server console, `/chathelp` prints the list as text.

**Chat window commands.** The window handles these itself; they never reach the server.

| Command | Action |
|---|---|
| `/search [text]` | Opens the chat log window (movable and resizable): search text, filter by channel and character, saved messages only (â˜…), copy or save the results |
| `/timestamps` (or `/ts`) | Timestamps on or off |
| `/chatsettings` | Opens settings (also the faint âš™ beside the input) |
| `/chatlayout` | Unlocks the window to move, resize and restyle it, or locks it again |

The chat log window searches every line in the player's local log when that is on, and this session's messages when it is off. It shows the newest 500 matches.

**Showing fewer channels.** Settings â†’ Messages â†’ "Channels shown in the chat window" hides channels from the window. Hidden lines are still logged and searchable.

**Other commands:**
- Player: `/ignore <id|name>`, `/unignore`, `/ignorelist`, `/clearscenes`, `/chathelp`.
- Staff: `/chatmute <id|name> <minutes> [reason]`, `/chatunmute <id|name|license>`, `/chatlog â€¦` (see [Server log](#server-log)).

Any other `/command` goes to VI:MP's command system, so other resources' commands keep working.

### Settings panel (âš™ or /chatsettings)

**Messages:**
- timestamps on or off (default off; `ui.timestamps.enabled`)
- time format
- how long messages stay before fading
- channels shown in the chat window

**Chat log:** keep a chat log on this computer, search it, delete it (see [Local chat log](#local-chat-log)).

**Window:**
- lock or unlock
- change the chat key

**Appearance** (unlocked only):
- theme (default "Clear": no background, a light input line)
- font
- RGB colour and opacity for the background, text, accent and input
- a text outline, so lines stay readable over the game with no background
- name colour per speaker

**Channel colours** (unlocked only): a colour for each kind of message (local, whisper, shout, private, radio, /me, OOC, system lines and so on), each with a sample line and a button back to the server's colour.

**Layout** (unlocked only):
- snap to screen edges and to a grid
- reset the window position

**Accessibility:**
- text size, 75-200%
- high contrast
- text-to-speech per channel, with speed and voice

**Privacy:** whether nearby players see that you are typing.

Position, size, lock state and every setting are saved on the player's machine (client KVP) and restored next session. With `ui.allowCustomization = false`, the server fixes appearance, layout and key, and the window stays locked; the accessibility options stay available.

### Accessibility

**Text-to-speech** uses `speechSynthesis`, which WebView2 provides with the voices installed in Windows. Whether it is enabled inside VI:MP's overlay has not been tested in game. If the page has no speech engine, the client fires the local client event `lcore-rpchat:tts` (`text`, `channelId`) instead. No resource handles that event yet: it is a hook, and nothing speaks until a resource provides a backend.

### Local chat log

The window keeps the last `ui.maxScrollback` messages of the current session. Players who want a lasting record switch on **Keep a chat log on this computer** in settings (`ui.localLog.defaultOn` sets the default; `ui.localLog.allowed = false` removes the option).

- **Format:** one LCRP1 line per message, the same format as the [server log](#server-log), with the channel, the sender's server id, character name, target and the line as it was shown.
- **Storage:** VI:MP's client storage file, `vimp-kvp-lcore-rpchat.txt`, in the player's VI:MP mods folder beside `vimp.asi`. Writes are batched every 5 seconds in chunks of 200 lines; past `ui.localLog.maxLines` the oldest chunk is dropped. Client scripts cannot write any other file (`io` is blocked).
- **In game:** `/search` searches the whole log.
- **After the game:** the storage file holds other saved values too, but each log line sits on its own line, and the standalone tool reads it directly:

  ```
  lua tools/logsearch.lua "<mods folder>\vimp-kvp-lcore-rpchat.txt" ch=local from=2026-12-17
  ```

  The tool reports the storage file's other entries as unreadable lines and skips them.
- **Saving results:** "Save results (.txt)" in the chat log window uses a browser download. If the game overlay blocks downloads, "Copy results" puts the text on the clipboard, or shows it in a box ready for Ctrl+C.
- **Deleting:** settings â†’ "Delete my chat log" (click twice).

Version 1.0 kept JSON history under other storage keys. On first start, 1.1 converts it to log lines (when the log is allowed) and removes the old entries.

### Server log

**Storage.** Every message is written to `lcore_rpchat_log` in `vimp.db`. Writes are buffered and committed once per `logging.flushMs`. Rows older than `retentionDays` are deleted hourly, and `maxRows` is a hard cap.

**Searching** (needs `rpchat.logs`; the console may always search):

```
/chatlog ch=local char="John Smith" from=2h
/chatlog player=12 text=docks to=2026-12-17
/chatlog export ch=department from=7d          (writes logs/chatlog-<time>.log)
```

**Query keys:**
- `ch=` channel id
- `char=` character name (substring)
- `player=` player name, or a server id when numeric
- `license=` exact license
- `text=` substring; bare words also search the text
- `from=` / `to=` (see below)
- `limit=`

`from=` and `to=` accept relative times (`30m`, `2h`, `7d`, `1w`), `2026-12-17`, `2026-12-17T21:04` (UTC) or epoch seconds.

**Export file format (LCRP1).** One message per line. Tab-separated fields:
1. `LCRP1`
2. ISO UTC time
3. epoch seconds
4. channel
5. server id
6. license
7. player name
8. character name
9. target (`to:<name>`, `freq:<MHz>`, `dept:<id>`)
10. text

Backslash, tab, CR and LF are escaped as `\\` `\t` `\r` `\n`, so a line never breaks. `shared/logformat.lua` reads the format back. To search a file outside the game:

```
lua tools/logsearch.lua logs/chatlog-20261217T210405.log ch=local from=2026-12-17
```

**Where exports go.** Export uses `SaveResourceFile`, which can only write inside a started resource's folder. With `vimp_autoreload 1`, writing into this resource's own folder can restart it. Set `logging.exportResource` to a resource that is not auto-reloaded.

## Configuration

Everything lives in `config.lua`, documented inline. Main sections:
- `framework`
- `limits`, `rateLimit` and `profanity`
- `position`
- `channels`, plus `targetFormat`
- `try`, `radio`, `departments` and `scenes`
- `replies`, `typing` and `afk`
- `logging` and `mutes`
- `commands` (rename or disable built-ins)
- `forwardUnknownCommands` and `handleBuiltinChat`
- `ui`: key, themes, fonts, defaults, lifetime, scrollback, local log, lock, message tools (`features`: replies, threads, bookmarks, copy, search), help and search window size, snapping and TTS

**Adding a channel is data only.** For example, a 30 m "talk loudly" channel:

```lua
loud = {
    enabled = true, label = 'Loud', kind = 'proximity', radius = 30.0,
    commands = { 'loud' }, format = '{name} says loudly{to}: {text}',
    style = 'speech', color = '#F0F0F0', selectable = true, targeting = true, nameStyle = 'character',
},
```

## Public API

Call these from other server resources with `exports['lcore-rpchat']:<name>(...)`. Results are `{ ok = true, data }` or `{ ok = false, error, message }`.

| Export | What |
|---|---|
| `sendMessage(src, channelId, text, opts?)` | Sends as a player through the full pipeline. `opts.bypass` skips mute, permission and rate checks. `opts.replyTo` replies |
| `sendSystem(target, text, kind?)` | System line to one player, or -1 for everyone. `kind`: `info`, `success`, `error` |
| `registerChannel(id, def)` / `removeChannel(id)` / `getChannels()` | Same fields as `config.lua`. Commands work at once |
| `registerCommand(name, { handler = fn(src, rest, opts), permission?, help? })` / `removeCommand(name)` | `{ channel = 'local' }` adds an alias |
| `registerTransform(name, fn(ctx))` | Use with a channel's `transform` |
| `on(event, fn)` / `off(id)` | `beforeMessage(ctx)`: return `false, 'reason'` to cancel, or edit `ctx.text`. Also `message(msg)`, `typing(src, on)`, `afk(src, on)` |
| `isAfk(src)` / `isTyping(src)` | |
| `getFrequency(src)` / `setFrequency(src, freq\|nil)` | |
| `mute(src, minutes, reason?)` / `unmute(src)` / `isMuted(src)` | |
| `searchLog(query, limit?)` | Same query language as `/chatlog` |
| `findPlayer(query)` | Id, `#id`, or a character or player name |

Everything a resource registers is removed when that resource stops.

### Events

- **Server event `lcore-rpchat:message`** (`msg`): fires after every delivered message. `msg` has `id`, `channel`, `src`, `name`, `text`, `plain`, `target`, `thread`, `replyTo`, `recipients` and `ts`.
- **State bags:** `rpchat:typing` and `rpchat:afk` on `Player(id).state`. Clients and other resources can read them.
- **Client events:**
  - `lcore-rpchat:tts` (`text`, `channelId`) is the TTS hook.
  - Trigger `lcore-rpchat:open` to open the chat window.

## Security model

**Never trust the client.** The client sends only the text typed and an optional channel and reply id. The server works out:
- recipients, from server positions, buckets, frequencies and departments
- names
- permissions (ACE, departments, vehicle or item)
- whether the reply target was actually received by that player

**Client-reported values:**
- *Vehicle state* only unlocks the megaphone.
- *Position* is used only when the server has none, and only after checks: finite, in bounds, no impossible speed.

**Every client event** is type-checked and rate-limited per player. Messages also go through:
- length limits counted in characters
- UTF-8 validation
- removal of control and invisible characters
- repeat and caps limits
- a duplicate filter
- the optional profanity filter
- automatic muting after repeated refusals

**Text is never HTML.** The UI inserts all text with `textContent`. Markup typed by players is shown as text.

**SQL** always uses bound parameters. `LIKE` wildcards in searches are escaped.

## Tests

```
cd lcore-rpchat/tests
npm install
npm test            (or: node run.js <suite-name-filter>)
```

**What the runner does** (Node 22.13+):
- runs real Lua 5.4 (wasmoon) on a mock VI:MP server (`tests/mock_vimp.lua`) with a real SQLite database (`node:sqlite`)
- loads the resource in manifest order
- compiles the client scripts and `tools/logsearch.lua`
- syntax-checks `web/app.js`
- runs every suite twice, once with keyed and once with positional database rows

**Coverage, 98 tests per mode:**
- **Channel radius:** each proximity channel at radius Â±0.01 m, 3D distance, grid cell boundaries, fresh positions, routing buckets, unknown positions, client reports, global, private, radio and overhearing, departments, no-character privacy, scenes.
- **Permissions:** channel ACE, department-only channels, megaphone vehicle or item, staff bypass, mutes (expiry, reconnect, restart), admin commands from the chat window and the built-in chat, restricted frequencies, radio item, non-selectable channels.
- **Rate limiting:** bucket refill, per-player and per-kind buckets, duplicate window, violation window, auto-mute through the pipeline.
- **Sanitising:** controls, invisible characters, invalid UTF-8, character-based length, repeats, caps, markup kept as text, profanity mask, block, exemptions and bad patterns.
- **Log parser:** calendar maths, encode/decode with escapes, bad lines, time and query parsing, matching, file search. SQL filters must return exactly what the line matcher returns.
- **Adapter layer:** missing or failing natives, zero coordinates, row shapes, licenses, ACE, buckets, command forwarding, files. Framework integration in standalone mode, with my-mod, on-duty rules, caching, a framework that throws, and `mode = 'none'`.
- **Features:** quick-action formats, `/try` odds, shout, @-addressing (name, id, ambiguous, out of range), replies and threads, reply authorisation, ignore, typing (range, privacy, admin switch, expiry), AFK (timeout, announcement, movement), command forwarding without loops, built-in chat routing, `/chathelp`, log flush, search, export round trip, retention, the API and hooks, client config contents, malformed events.

**Not covered by automated tests:**
- the web page's behaviour (only a syntax check, plus a manual check in a browser with demo data: open `web/index.html` directly)
- the client Lua (compiled only)
- everything in the VERIFY table above

**In-game checklist:**
1. Press T to open the chat window and send a line. Only the messages and the input line should show.
2. `/chatlayout`, drag and resize the window, lock it, then reconnect. The layout and lock should persist.
3. Change the key in settings, then reconnect. The new key should persist.
4. With a second client, check `/w`, `/s` and `@name` ranges, the typing indicator and `/radio`.
5. Turn TTS on in settings.
6. Turn on the chat log, chat a little, reconnect, then `/search`. Older lines should be found. Try "Save results (.txt)", and run `tools/logsearch.lua` on `vimp-kvp-lcore-rpchat.txt`.
7. `/timestamps` toggles timestamps.
8. Run `/chatlog` and `/chatlog export`.

## Extensions

**Already built in**, as small additions that fit the design:
- profanity filter (mask or block, per-channel exemptions)
- staff mutes (persisted, follow the license)
- automatic spam mutes
- player ignore lists
- caps and repeat limits

**Good next steps:**
1. **Chat bubbles above heads** for `/ame`, typing and AFK. The `rpchat:typing` / `rpchat:afk` state bags and `ame` messages are ready for it. It needs a world-to-screen native, which VI:MP's documented client API does not list.
2. **Languages and accents.** A `beforeMessage` hook, or a transform, can garble text for listeners without the language. It needs a per-recipient render step, which is a small pipeline change.
3. **Discord log relay.** Subscribe to `lcore-rpchat:message` in a separate resource and post to a webhook, if VI:MP offers an HTTP request API (not in the documented API).
4. **Persistent ignore lists** in `vimp.db`, like mutes. Today they last until the server restarts.
5. **Phone/SMS channel** from a phone resource through `registerChannel` with `kind = 'direct'`. The tests do exactly this.
6. **Appending log files** through a small C# plugin behind `RPChat.Engine`, if staff want plain files without running an export.
