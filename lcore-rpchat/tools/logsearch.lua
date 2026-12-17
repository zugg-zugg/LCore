-- Standalone search over exported chat logs (LCRP1 lines). Runs with any Lua 5.4:
--
--   lua tools/logsearch.lua <file.log> [query...]
--   lua tools/logsearch.lua logs/chatlog-20261217T210405.log ch=local char="John Smith" from=2026-12-17
--
-- It also reads a player's own chat log straight from the game's storage file,
-- vimp-kvp-lcore-rpchat.txt (in the game's mods folder, beside vimp.asi). That file holds
-- other saved values too; only the LCRP1 lines in it are read.
--
-- Query keys (same as /chatlog): ch= char= player= license= src= text= from= to= limit=
-- Bare words search the message text. Times: 30m 2h 7d, 2026-12-17, 2026-12-17T21:04, epoch.
-- Not part of the resource at runtime (it uses io, which the server sandbox may not offer).

local here = (arg and arg[0] or ''):match('^(.*)[/\\]') or '.'
RPChat = {}
dofile(here .. '/../shared/logformat.lua')
local LF = RPChat.LogFormat

local path = arg[1]
if not path or path == '-h' or path == '--help' then
    io.stderr:write('usage: lua logsearch.lua <file.log> [query...]\n')
    os.exit(2)
end

local f, e = io.open(path, 'rb')
if not f then
    io.stderr:write('cannot open ' .. tostring(path) .. ': ' .. tostring(e) .. '\n')
    os.exit(1)
end
local text = f:read('a')
f:close()
-- Storage files put a key and length bytes in front of each saved value. Drop whatever
-- precedes the version tag on a line, so only real log lines remain.
text = text:gsub('[^\n]-(' .. LF.VERSION .. '\t)', '%1')

local parts = {}
for i = 2, #arg do
    local a = arg[i]
    -- Re-quote values the shell split off (char=John Smith -> char="John Smith").
    if a:find('%s') then a = a:gsub('^(%a+=)(.*)$', '%1"%2"') if not a:find('=') then a = '"' .. a .. '"' end end
    parts[#parts + 1] = a
end
local filters, qe = LF.parseQuery(table.concat(parts, ' '), os.time())
if not filters then
    io.stderr:write('query error: ' .. qe .. '\n')
    os.exit(2)
end

local found, bad = LF.search(text, filters)
for _, r in ipairs(found) do print(LF.pretty(r)) end
io.stderr:write(('%d match(es)%s\n'):format(#found, bad > 0 and (', ' .. bad .. ' unreadable line(s) skipped') or ''))
