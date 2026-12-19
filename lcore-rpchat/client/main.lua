-- Client: opens the chat window, relays between the web page and the server, and stores
-- the player's settings and their own chat log in client KVP. It decides nothing about
-- who hears what; the server does.

local E, Keys = RPChatClient.Engine, RPChatClient.Keys

local KVP_SETTINGS = 'rpchat:settings'
local KVP_KEY = 'rpchat:key'
local KVP_BOOKMARKS = 'rpchat:bookmarks'
-- The player's own chat log: LCRP1 lines (shared/logformat.lua) in chunks of CHUNK lines
-- under rpchat:log:<seq>, with meta {first, last} under rpchat:log:meta. Each chunk starts
-- and ends with a newline, so in the storage file every log line sits on its own line and
-- tools/logsearch.lua can read that file directly.
local KVP_LOG_META = 'rpchat:log:meta'
local KVP_LOG_CHUNK = 'rpchat:log:'
local KVP_OLD_META = 'rpchat:hist:meta'   -- before 1.1: JSON chunks under rpchat:hist:<seq>
local KVP_OLD_CHUNK = 'rpchat:hist:'
local CHUNK = 200
local MAX_SETTINGS_BYTES = 16000
local MAX_BOOKMARKS = 200
local MAX_FIELD = 2000
local state = {
    config = nil,
    open = false,
    uiReady = false,
    activeVk = nil,
    registeredVk = {},
    mappingFallback = false,
    reportPos = false,
    reportMs = 2000,
    vehicleWatch = false,
}

local function decode(raw)
    if not raw then return nil end
    local ok, v = pcall(json.decode, raw)
    if ok then return v end
    return nil
end

local LF = RPChat.LogFormat

local function logAllowed()
    local cfg = state.config and state.config.ui.localLog
    return type(cfg) == 'table' and cfg.allowed == true
end

local function readMeta(key)
    local m = decode(E.kvpGet(key))
    if type(m) ~= 'table' or not math.tointeger(m.first) or not math.tointeger(m.last) then
        return { first = 1, last = 0 }
    end
    return m
end

local function chunkLines(raw)
    local out = {}
    if type(raw) ~= 'string' then return out end
    for line in raw:gmatch('[^\n]+') do out[#out + 1] = line end
    return out
end

local function writeChunk(seq, lines)
    E.kvpSet(KVP_LOG_CHUNK .. seq, '\n' .. table.concat(lines, '\n') .. '\n')
end

-- Appends LCRP1 lines, rewriting only the newest chunk, and drops the oldest chunks
-- past localLog.maxLines.
local function appendLines(lines)
    if #lines == 0 then return end
    local m = readMeta(KVP_LOG_META)
    local chunk
    if m.last < m.first then
        m.last = m.first
        chunk = {}
    else
        chunk = chunkLines(E.kvpGet(KVP_LOG_CHUNK .. m.last))
    end
    for _, line in ipairs(lines) do
        if #chunk >= CHUNK then
            writeChunk(m.last, chunk)
            m.last = m.last + 1
            chunk = {}
        end
        chunk[#chunk + 1] = line
    end
    writeChunk(m.last, chunk)
    local maxChunks = math.max(1, math.ceil((tonumber(state.config.ui.localLog.maxLines) or 5000) / CHUNK))
    while m.last - m.first + 1 > maxChunks do
        E.kvpDelete(KVP_LOG_CHUNK .. m.first)
        m.first = m.first + 1
    end
    E.kvpSet(KVP_LOG_META, json.encode(m))
end

local function field(v)
    if type(v) ~= 'string' then return '' end
    return v:sub(1, MAX_FIELD)
end

-- Records come from the page: { ts, ch, sid, name, target, text }. They are checked and
-- encoded here, so the stored lines always parse.
local function appendLog(records)
    if not logAllowed() or type(records) ~= 'table' then return end
    local lines = {}
    for i = 1, math.min(#records, 500) do
        local r = records[i]
        if type(r) == 'table' and type(r.text) == 'string' and r.text ~= '' then
            lines[#lines + 1] = LF.encode({
                ts = math.tointeger(tonumber(r.ts)) or os.time(),
                channel = field(r.ch):sub(1, 32),
                src = math.tointeger(tonumber(r.sid)) or 0,
                character = field(r.name):sub(1, 64),
                target = field(r.target):sub(1, 96),
                text = field(r.text),
            })
        end
    end
    appendLines(lines)
end

local function readLog()
    local out = {}
    local m = readMeta(KVP_LOG_META)
    for seq = m.first, m.last do
        for _, line in ipairs(chunkLines(E.kvpGet(KVP_LOG_CHUNK .. seq))) do out[#out + 1] = line end
    end
    return out
end

local function clearLog()
    local m = readMeta(KVP_LOG_META)
    for seq = m.first, m.last do E.kvpDelete(KVP_LOG_CHUNK .. seq) end
    E.kvpDelete(KVP_LOG_META)
end

-- Version 1.0 stored JSON messages under rpchat:hist:*. Converts them to log lines once
-- (when logging is allowed) and removes the old entries.
local function migrateOldHistory()
    local m = decode(E.kvpGet(KVP_OLD_META))
    if type(m) ~= 'table' then return end
    local records = {}
    if math.tointeger(m.first) and math.tointeger(m.last) and m.last - m.first < 1000 then
        for seq = m.first, m.last do
            local chunk = decode(E.kvpGet(KVP_OLD_CHUNK .. seq))
            if type(chunk) == 'table' then
                for _, msg in ipairs(chunk) do
                    if type(msg) == 'table' and type(msg.segs) == 'table' then
                        local parts = { type(msg.prefix) == 'string' and msg.prefix ~= '' and (msg.prefix .. ' ') or '' }
                        for _, seg in ipairs(msg.segs) do
                            if type(seg) == 'table' and type(seg.v) == 'string' then parts[#parts + 1] = seg.v end
                        end
                        records[#records + 1] = { ts = msg.ts, ch = msg.ch, sid = msg.sid, name = msg.name, text = table.concat(parts) }
                    end
                end
            end
            E.kvpDelete(KVP_OLD_CHUNK .. seq)
        end
    end
    E.kvpDelete(KVP_OLD_META)
    appendLog(records)
end

-- Opening and closing ---------------------------------------------------------------------

-- While the chat has focus the game should not react: no walking from typed keys, and no
-- camera turning, punching or shooting while the mouse drags the window. See
-- ui.blockGameInput in config.lua. VI:MP holds both until they are released (or the
-- resource stops), so nothing runs per frame.
local mouseMissingSaid = false

local function holdGameInput()
    local cfg = state.config.ui.blockGameInput
    if type(cfg) ~= 'table' or cfg.enabled == false then return end
    if cfg.keyboard ~= false then E.blockKeyboard(true) end
    if cfg.mouse ~= false and not E.blockMouse(true) and not mouseMissingSaid then
        mouseMissingSaid = true
        E.log('this VI:MP has no SetGameMouseBlocked: the camera may turn while the chat is open '
            .. '(the window can still be moved with the arrow keys)')
    end
end

-- The keyboard goes back to the game a moment after the chat closes, so a key still held
-- when it closed (the Enter that sent the line) is not read by the game as a fresh press:
-- the game polls the keys' state, so a held Enter would make the character jump.
local KEYBOARD_GRACE_MS = 250
local releaseSeq = 0

local function releaseGameInput()
    local cfg = state.config and state.config.ui.blockGameInput
    if type(cfg) ~= 'table' or cfg.enabled == false then return end
    if cfg.mouse ~= false then E.blockMouse(false) end
    if cfg.keyboard ~= false then
        releaseSeq = releaseSeq + 1
        local mine = releaseSeq
        E.thread(function()
            E.wait(KEYBOARD_GRACE_MS)
            -- Opened again meanwhile: the new open holds the keyboard.
            if mine == releaseSeq and not state.open then E.blockKeyboard(false) end
        end)
    end
end

local watching = false

-- Closes the chat's side of things. `tellPage` also tells the page (when the page did not
-- start the close itself).
local function markClosed(tellPage)
    if not state.open then return end
    state.open = false
    E.focus(false)
    releaseGameInput()
    E.toServer('lcore-rpchat:typing', false)
    if tellPage then E.nui('close', {}) end
end

-- While open, checks twice a second that a page still holds the NUI focus. If something
-- else took it away (another resource's page, VI:MP), the chat closes and gives the game
-- its mouse and keyboard back, instead of keeping them blocked with no way to type Esc.
local function watchFocus()
    if watching then return end
    watching = true
    E.thread(function()
        E.wait(500)
        while state.open do
            if E.nuiFocused() == false then
                E.log('the chat lost the NUI focus; closing it and giving the game its input back')
                markClosed(true)
                break
            end
            E.wait(500)
        end
        watching = false
    end)
end

local function setOpen(on)
    if not state.config then return end
    if not on then
        markClosed(true)
        return
    end
    state.open = true
    releaseSeq = releaseSeq + 1   -- cancels a pending keyboard release
    E.focus(true)
    E.nui('open', {})
    holdGameInput()
    watchFocus()
    E.toServer('lcore-rpchat:active')
end

local function onKey(vk)
    return function()
        if vk ~= state.activeVk then return end
        -- Open and still focused: the key is being typed into the chat. Open but without
        -- the focus (it was taken away): open it again properly, which also takes the
        -- mouse and keyboard back in hand.
        if state.open and E.nuiFocused() ~= false then return end
        setOpen(true)
    end
end

-- Binds the chat key. Raw keymaps can be re-bound at runtime; old ones stay registered but
-- ignore presses because only `activeVk` opens the chat.
local function bindKey(vk)
    if E.has('RegisterRawKeymap') then
        if not state.registeredVk[vk] then
            state.registeredVk[vk] = true
            E.rawKeymap('lcore_rpchat_open_' .. vk, onKey(vk), nil, vk)
        end
        state.activeVk = vk
        return true
    end
    -- Fallback: one RegisterKeyMapping. Players then rebind it in the game's key settings,
    -- if VI:MP offers them; the in-chat key picker is disabled.
    if not state.mappingFallback then
        state.mappingFallback = true
        E.keyMapping('rpchat_open', 'Open chat', Keys.name(vk) or 'T', function()
            if state.open and E.nuiFocused() ~= false then return end
            setOpen(true)
        end)
    end
    state.activeVk = vk
    return false
end

local function chosenKey()
    local cfg = state.config.ui
    local saved = math.tointeger(tonumber(E.kvpGet(KVP_KEY)))
    if saved and cfg.allowCustomization and Keys.validate(saved) then return saved end
    return Keys.code(cfg.openKey) or Keys.code('T')
end

-- Server events ------------------------------------------------------------------------------

local function sendInit()
    if not state.uiReady or not state.config then return end
    local settings = decode(E.kvpGet(KVP_SETTINGS))
    E.nui('init', {
        config = state.config,
        settings = type(settings) == 'table' and settings or {},
        bookmarks = decode(E.kvpGet(KVP_BOOKMARKS)) or {},
        key = Keys.name(state.activeVk) or state.config.ui.openKey,
        canRebind = not state.mappingFallback,
    })
end

E.onNet('lcore-rpchat:init', function(config)
    if type(config) ~= 'table' or type(config.ui) ~= 'table' then return end
    state.config = config
    migrateOldHistory()
    bindKey(chosenKey())
    sendInit()
    local settings = decode(E.kvpGet(KVP_SETTINGS))
    if type(settings) == 'table' and settings.shareTyping == false then
        E.toServer('lcore-rpchat:prefs', { shareTyping = false })
    end
    state.vehicleWatch = config.needsVehicle == true
end)

E.onNet('lcore-rpchat:msg', function(payload)
    if type(payload) == 'table' then E.nui('msg', payload) end
end)

E.onNet('lcore-rpchat:presence', function(payload)
    if type(payload) == 'table' then E.nui('presence', payload) end
end)

E.onNet('lcore-rpchat:help', function(payload)
    if type(payload) == 'table' then
        E.nui('help', payload)
        if not state.open then setOpen(true) end
    end
end)

E.onNet('lcore-rpchat:state', function(payload)
    if type(payload) == 'table' then E.nui('state', payload) end
end)

E.onNet('lcore-rpchat:needPos', function(needed, intervalMs)
    state.reportPos = needed == true
    state.reportMs = math.max(500, tonumber(intervalMs) or 2000)
end)

-- Lines from other resources (and VI:MP's chat resource) through the standard event.
-- Accepts a string or FiveM-style { args = { author, text }, color = { r, g, b } }.
E.onNet('chat:addMessage', function(msg)
    local segs, color = {}, nil
    if type(msg) == 'string' then
        segs[1] = { t = 'text', v = msg }
    elseif type(msg) == 'table' then
        local args = type(msg.args) == 'table' and msg.args or {}
        if #args >= 2 then
            segs[1] = { t = 'name', v = tostring(args[1]) }
            segs[2] = { t = 'fmt', v = ': ' }
            segs[3] = { t = 'text', v = tostring(table.concat(args, ' ', 2)) }
        elseif #args == 1 then
            segs[1] = { t = 'text', v = tostring(args[1]) }
        elseif type(msg.message) == 'string' then
            segs[1] = { t = 'text', v = msg.message }
        end
        local c = msg.color
        if type(c) == 'table' and tonumber(c[1]) and tonumber(c[2]) and tonumber(c[3]) then
            color = ('#%02X%02X%02X'):format(math.floor(c[1]) % 256, math.floor(c[2]) % 256, math.floor(c[3]) % 256)
        end
    end
    if #segs == 0 then return end
    E.nui('msg', { id = 0, ch = 'system', style = 'system', kind = 'external', color = color, segs = segs, ts = os.time() })
end)

-- Web page callbacks ----------------------------------------------------------------------

-- Page diagnostics, printed in the server window by lcore-core (lcore-core:trace).
E.onNui('uiTrace', function(data)
    if type(data.text) == 'string' then
        E.log('page: ' .. data.text:sub(1, 280))
        pcall(TriggerServerEvent, 'lcore-core:trace', 'chat page: ' .. data.text:sub(1, 280))
    end
    return { ok = true }
end)

E.onNui('ready', function()
    state.uiReady = true
    sendInit()
    return { ok = true }
end)

E.onNui('send', function(data)
    if type(data.text) ~= 'string' or #data.text > 4096 then return { ok = false } end
    E.toServer('lcore-rpchat:send', data.text, {
        channel = type(data.channel) == 'string' and data.channel or nil,
        replyTo = math.tointeger(tonumber(data.replyTo)),
    })
    return { ok = true }
end)

E.onNui('typing', function(data)
    E.toServer('lcore-rpchat:typing', data.on == true)
    return { ok = true }
end)

E.onNui('close', function()
    markClosed(false)
    return { ok = true }
end)

E.onNui('saveSettings', function(data)
    if type(data.settings) ~= 'table' then return { ok = false } end
    local raw = json.encode(data.settings)
    if #raw > MAX_SETTINGS_BYTES then return { ok = false, message = 'Settings too large.' } end
    E.kvpSet(KVP_SETTINGS, raw)
    if data.settings.shareTyping ~= nil then
        E.toServer('lcore-rpchat:prefs', { shareTyping = data.settings.shareTyping ~= false })
    end
    return { ok = true }
end)

E.onNui('appendLog', function(data)
    appendLog(data.records)
    return { ok = true }
end)

-- The whole local log, oldest first, for the /search window. The page parses the lines.
E.onNui('readLog', function()
    if not logAllowed() then return { ok = true, lines = {} } end
    return { ok = true, lines = readLog() }
end)

E.onNui('clearLog', function()
    clearLog()
    return { ok = true }
end)

E.onNui('saveBookmarks', function(data)
    if type(data.bookmarks) ~= 'table' then return { ok = false } end
    local list = {}
    for i = math.max(1, #data.bookmarks - MAX_BOOKMARKS + 1), #data.bookmarks do list[#list + 1] = data.bookmarks[i] end
    E.kvpSet(KVP_BOOKMARKS, json.encode(list))
    return { ok = true }
end)

E.onNui('setKey', function(data)
    if not state.config or not state.config.ui.allowCustomization then
        return { ok = false, message = 'The server does not allow changing the key.' }
    end
    if data.reset then
        E.kvpDelete(KVP_KEY)
        local vk = Keys.code(state.config.ui.openKey) or Keys.code('T')
        bindKey(vk)
        return { ok = true, key = Keys.name(vk) }
    end
    local vk, nameOrWhy = Keys.validate(data.code)
    if not vk then return { ok = false, message = nameOrWhy } end
    if state.mappingFallback then
        return { ok = false, message = 'Change the chat key in the game key settings.' }
    end
    E.kvpSet(KVP_KEY, tostring(vk))
    bindKey(vk)
    return { ok = true, key = nameOrWhy }
end)

-- Text-to-speech fallback: when the page has no speech engine it calls this, and any
-- resource can speak the line by handling the client event below. No resource ships with
-- a backend; this is a hook.
E.onNui('tts', function(data)
    if type(data.text) == 'string' and #data.text <= 1000 then
        E.emitLocal('lcore-rpchat:tts', data.text, type(data.channel) == 'string' and data.channel or nil)
    end
    return { ok = true }
end)

-- Other client resources can open the chat or post a local line.
E.on('lcore-rpchat:open', function() setOpen(true) end)

-- Background reports (slow timers, only while needed) ----------------------------------------

E.thread(function()
    while not E.sessionStarted() do E.wait(500) end
    E.wait(500)
    E.toServer('lcore-rpchat:ready')
    local lastVehicle = nil
    local lastPosAt = 0
    while true do
        E.wait(1000)
        if state.vehicleWatch then
            local v = E.inVehicle()
            if v ~= lastVehicle then
                lastVehicle = v
                E.toServer('lcore-rpchat:vehicle', v)
            end
        end
        if state.reportPos and E.timeMs() - lastPosAt >= state.reportMs then
            lastPosAt = E.timeMs()
            local x, y, z = E.coords()
            if x then E.toServer('lcore-rpchat:pos', x, y, z) end
        end
    end
end)

-- F8: `chat_screencheck` reports what the chat page has over the screen.
RegisterCommand('chat_screencheck', function() E.nui('screenCheck', {}) end, false)
