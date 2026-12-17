# Quick guide: the local VI:MP server for my-mod

This guide is for **VI:MP 0.3.4**, which plays **GTA VI under larp**. The release is unpacked in `LOCALSERVER\`. One zip holds both the client (`vimp.exe`, `vimp.asi`) and the server (`vimp-server.exe`).

## What is already set up

| Item | State |
|---|---|
| `LOCALSERVER\server\resources\my-mod` | **Linked folder** (directory junction) pointing at `Desktop\VIMP\my-mod`. Edits there are live on the server |
| `LOCALSERVER\server\server.cfg` | `voice` off (text only), `basic-gamemode` off (my-mod handles spawning), plus a my-mod block: `ensure my-mod`, `vimp_autoreload 1`, `vimp_server_log on`, admin ACE lines, `mymod_tests 1` |
| `LOCALSERVER\server\server.cfg.orig` | The untouched original, in case you want to compare or roll back |
| `LOCALSERVER\start-server.bat` | Starts the server for this PC only, on `127.0.0.1:7788` |
| `LOCALSERVER\server\resources.key` | Created on first start. **Keep it private and back it up.** A new key makes every player download the resources again |

I started the server twice as a check. my-mod booted, created its tables, and passed its in-server tests (59/59) on the real database. The test database was then deleted, so the first real start creates a fresh `server\vimp.db`.

## 1. One-time client setup

You need a working larp setup that already starts GTA VI.

1. Double-click `LOCALSERVER\vimp.exe`.
2. Quick setup asks for:
   - the build (larp);
   - the larp folder (the one containing `bin\larp.exe`);
   - your player name.
3. It copies `ViceHook.dll` and `vimp.asi` into `larp\mods`. Close the game first if it's running.

## 2. Start the server

Double-click **`LOCALSERVER\start-server.bat`**. It runs:

```
vimp-server.exe --cfg server\server.cfg --bind 127.0.0.1:7788
```

Look for these lines:

```
started my-mod
[my-mod] [INFO][core] starting my-mod v1.0.0
[my-mod] [INFO][migrations] accounts: applied v1 create_accounts      (first start only)
[my-mod] [INFO][core] module accounts   started  schema v1
...
```

Use this script rather than the **Host server** button in `vimp.exe`. The window writes its own server.cfg from its form, so my-mod's settings might not be used.

## 3. Connect

1. In `vimp.exe`, type `127.0.0.1:7788` in **Direct connect**.
2. Press Enter, then **Connect**.
3. You should land on the my-mod login screen: create an account, then a character.

Default client keys:
- Enter: chat
- F2: settings
- F3: player list
- F8: console
- I: my-mod inventory

## 4. Make yourself admin

1. While you're in game, type `players` in the **server window**. Copy your `license:...` identifier.
2. In `server\server.cfg`, replace the last line with your license:

   ```
   add_principal identifier.license:PASTE_YOUR_LICENSE_HERE group.admin
   ```

   Remove the leading `#` as well.
3. Restart the server: close its window, then run `start-server.bat` again.

## 5. Server console commands

| Command | What it does |
|---|---|
| `restart my-mod` / `ensure my-mod` | Reload my-mod (players are saved and sent back to login) |
| `refresh` | Rescan `resources\` after adding a new resource folder |
| `players` | Players and their licenses |
| `resmon` | Resource CPU and memory |
| `mymod` | Module status and schema versions |
| `mymod_test [filter]` | In-server tests on the real database (e.g. `mymod_test economy`) |
| `listchars [username]`, `givemoney 1 cash 500`, `giveitem 1 bread 3`, `setjob 1 police 1` | my-mod admin and testing |

With `vimp_autoreload 1`, saving a file in `Desktop\VIMP\my-mod` restarts my-mod after about 300 ms.

## 6. Set up the world for GTA VI

my-mod ships without map positions, because the GTA V ones it started with don't fit GTA VI.

- **Spawn.** New characters spawn at `vimp_spawn` in `server.cfg`, a Vice City beach by default. To change it, stand somewhere, type `/pos` in chat, and set either `vimp_spawn` or `spawn = { x, y, z, heading }` in `my-mod\config\server.lua`.
- **Shops.** Until you add coordinates, use them from anywhere with `/shop general` or `/shop hardware`. To place one, stand where it should be, type `/pos`, and put the numbers in `coords = { x = , y = , z = }` in `my-mod\config\shops.lua`. A plain `/shop` then opens the nearest shop within its radius.
- **Character models.** These are optional. GTA VI models are 64-bit keys (for example Lucia is `'0x6B13B6B43F959856'`), set per sex in `config\server.lua` → `models`.
- **Death and respawn.** my-mod doesn't handle this yet. The game respawns players at a hospital.

## 7. Resetting data

1. Close the server window.
2. Delete `server\vimp.db` (and `vimp.db-wal` / `vimp.db-shm` if present).
3. Start the server again.

All resources share this one database.

## 8. Optional: friends on LAN or the internet

1. In `start-server.bat`, change `--bind 127.0.0.1:7788` to `--bind 0.0.0.0:7788`.
2. Allow `vimp-server.exe` through the Windows firewall, for **both UDP and TCP on port 7788**:

   ```powershell
   New-NetFirewallRule -DisplayName "VI:MP 7788 UDP" -Direction Inbound -Protocol UDP -LocalPort 7788 -Action Allow -Profile Private
   New-NetFirewallRule -DisplayName "VI:MP 7788 TCP" -Direction Inbound -Protocol TCP -LocalPort 7788 -Action Allow -Profile Private
   ```

3. Friends need VI:MP **0.3.4 or newer**. They connect to your LAN IP (`ipconfig`) on port 7788.
4. For internet players, forward UDP and TCP 7788 on your router, or use a VPN such as Tailscale, ZeroTier or Radmin VPN and share its IP.
5. Before anyone else joins, remove `set mymod_tests 1` from `server.cfg`.

## 9. Troubleshooting

| Symptom | Check |
|---|---|
| No login screen | The server window for my-mod errors; `ensure my-mod` is in the cfg; the junction `server\resources\my-mod` still exists |
| `module X not started: ...` | The reason is after the colon. Run `mymod` |
| Chat doesn't work | `ensure chat` must stay on: without it VI:MP disables chat for everyone |
| "You do not have permission" | Your `add_principal` license, then restart the server |
| Player is moved right after spawning | Make sure `basic-gamemode` is still commented out |
| Logs | `server\server-logs\<UTC date>_<time>.log` |

## Offline tests (no server or game needed)

```powershell
cd C:\Users\zUgg\Desktop\VIMP\tools\test-runner
npm install
npm test
```
