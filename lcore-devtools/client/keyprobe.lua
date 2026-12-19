-- /keyprobe: which GTA VI controls each key triggers, for choosing key settings. Ported from
-- Dashing's dashing_utils (client/keyprobe.lua), used with his permission.

local cfg = { WindowMs = 150, Seconds = 20 }

local CONTROLS = {
    'INPUT_NEXT_CAMERA', 'INPUT_LOOK_LR', 'INPUT_LOOK_UD', 'INPUT_LOOK_BEHIND', 'INPUT_SPRINT', 'INPUT_JUMP',
    'INPUT_ENTER', 'INPUT_ATTACK', 'INPUT_AIM', 'INPUT_LOOK_LEFT', 'INPUT_LOOK_RIGHT', 'INPUT_CHARACTER_WHEEL',
    'INPUT_MULTIPLAYER_INFO', 'INPUT_PHONE', 'INPUT_SPECIAL_ABILITY', 'INPUT_SPECIAL_ABILITY_SECONDARY',
    'INPUT_SPECIAL_ABILITY_PC', 'INPUT_MOVE_LR', 'INPUT_MOVE_UD', 'INPUT_MOVE_UP_ONLY', 'INPUT_MOVE_DOWN_ONLY',
    'INPUT_MOVE_LEFT_ONLY', 'INPUT_MOVE_RIGHT_ONLY', 'INPUT_DUCK', 'INPUT_SELECT_WEAPON', 'INPUT_PICKUP', 'INPUT_COVER',
    'INPUT_RELOAD', 'INPUT_TALK', 'INPUT_DETONATE', 'INPUT_HUD_SPECIAL', 'INPUT_ARREST', 'INPUT_ACCURATE_AIM',
    'INPUT_CONTEXT', 'INPUT_CONTEXT_SECONDARY', 'INPUT_WEAPON_SPECIAL', 'INPUT_WEAPON_SPECIAL_TWO', 'INPUT_DIVE',
    'INPUT_DROP_WEAPON', 'INPUT_DROP_AMMO', 'INPUT_THROW_GRENADE', 'INPUT_INTERACTION_MENU', 'INPUT_MAP',
    'INPUT_MAP_POI', 'INPUT_SELECT_NEXT_WEAPON', 'INPUT_SELECT_PREV_WEAPON', 'INPUT_WEAPON_WHEEL_NEXT',
    'INPUT_WEAPON_WHEEL_PREV', 'INPUT_WEAPON_WHEEL_LR', 'INPUT_WEAPON_WHEEL_UD', 'INPUT_SELECT_WEAPON_UNARMED',
    'INPUT_SELECT_WEAPON_MELEE', 'INPUT_SELECT_WEAPON_HANDGUN', 'INPUT_SELECT_WEAPON_SHOTGUN', 'INPUT_SELECT_WEAPON_SMG',
    'INPUT_SELECT_WEAPON_AUTO_RIFLE', 'INPUT_SELECT_WEAPON_SNIPER', 'INPUT_SELECT_WEAPON_HEAVY',
    'INPUT_SELECT_WEAPON_SPECIAL', 'INPUT_SELECT_CHARACTER_MICHAEL', 'INPUT_SELECT_CHARACTER_FRANKLIN',
    'INPUT_SELECT_CHARACTER_TREVOR', 'INPUT_SELECT_CHARACTER_MULTIPLAYER', 'INPUT_MELEE_ATTACK_LIGHT',
    'INPUT_MELEE_ATTACK_HEAVY', 'INPUT_MELEE_ATTACK_ALTERNATE', 'INPUT_MELEE_BLOCK', 'INPUT_MELEE_ATTACK1',
    'INPUT_MELEE_ATTACK2', 'INPUT_ATTACK2', 'INPUT_PREV_WEAPON', 'INPUT_NEXT_WEAPON', 'INPUT_SNIPER_ZOOM',
    'INPUT_SNIPER_ZOOM_IN_ONLY', 'INPUT_SNIPER_ZOOM_OUT_ONLY', 'INPUT_ENTER_CHEAT_CODE', 'INPUT_QUICK_USE_ITEM',
    'INPUT_SAVE_REPLAY_CLIP', 'INPUT_SPECIAL_ABILITY_PC', 'INPUT_CELLPHONE_UP', 'INPUT_CELLPHONE_DOWN',
    'INPUT_CELLPHONE_LEFT', 'INPUT_CELLPHONE_RIGHT', 'INPUT_CELLPHONE_SELECT', 'INPUT_CELLPHONE_CANCEL',
    'INPUT_CELLPHONE_OPTION', 'INPUT_CELLPHONE_EXTRA_OPTION', 'INPUT_CELLPHONE_SCROLL_FORWARD',
    'INPUT_CELLPHONE_SCROLL_BACKWARD', 'INPUT_CELLPHONE_CAMERA_FOCUS_LOCK', 'INPUT_CELLPHONE_CAMERA_GRID',
    'INPUT_CELLPHONE_CAMERA_SELFIE', 'INPUT_CELLPHONE_CAMERA_DOF', 'INPUT_CELLPHONE_CAMERA_EXPRESSION',
    'INPUT_FRONTEND_DOWN', 'INPUT_FRONTEND_UP', 'INPUT_FRONTEND_LEFT', 'INPUT_FRONTEND_RIGHT', 'INPUT_FRONTEND_RDOWN',
    'INPUT_FRONTEND_RUP', 'INPUT_FRONTEND_RLEFT', 'INPUT_FRONTEND_RRIGHT', 'INPUT_FRONTEND_AXIS_X',
    'INPUT_FRONTEND_AXIS_Y', 'INPUT_FRONTEND_RIGHT_AXIS_X', 'INPUT_FRONTEND_RIGHT_AXIS_Y', 'INPUT_FRONTEND_PAUSE',
    'INPUT_FRONTEND_PAUSE_ALTERNATE', 'INPUT_FRONTEND_ACCEPT', 'INPUT_FRONTEND_CANCEL', 'INPUT_FRONTEND_X',
    'INPUT_FRONTEND_Y', 'INPUT_FRONTEND_LB', 'INPUT_FRONTEND_RB', 'INPUT_FRONTEND_LT', 'INPUT_FRONTEND_RT',
    'INPUT_FRONTEND_LS', 'INPUT_FRONTEND_RS', 'INPUT_FRONTEND_LEADERBOARD', 'INPUT_FRONTEND_SOCIAL_CLUB',
    'INPUT_FRONTEND_SOCIAL_CLUB_SECONDARY', 'INPUT_FRONTEND_DELETE', 'INPUT_FRONTEND_ENDSCREEN_ACCEPT',
    'INPUT_FRONTEND_ENDSCREEN_EXPAND', 'INPUT_FRONTEND_SELECT', 'INPUT_SCRIPT_LEFT_AXIS_X', 'INPUT_SCRIPT_LEFT_AXIS_Y',
    'INPUT_SCRIPT_RIGHT_AXIS_X', 'INPUT_SCRIPT_RIGHT_AXIS_Y', 'INPUT_SCRIPT_RUP', 'INPUT_SCRIPT_RDOWN',
    'INPUT_SCRIPT_RLEFT', 'INPUT_SCRIPT_RRIGHT', 'INPUT_SCRIPT_LB', 'INPUT_SCRIPT_RB', 'INPUT_SCRIPT_LT',
    'INPUT_SCRIPT_RT', 'INPUT_SCRIPT_LS', 'INPUT_SCRIPT_RS', 'INPUT_SCRIPT_PAD_UP', 'INPUT_SCRIPT_PAD_DOWN',
    'INPUT_SCRIPT_PAD_LEFT', 'INPUT_SCRIPT_PAD_RIGHT', 'INPUT_SCRIPT_SELECT', 'INPUT_CURSOR_ACCEPT',
    'INPUT_CURSOR_CANCEL', 'INPUT_CURSOR_X', 'INPUT_CURSOR_Y', 'INPUT_CURSOR_SCROLL_UP', 'INPUT_CURSOR_SCROLL_DOWN',
    'INPUT_ENTER_CHEAT_CODE', 'INPUT_INTERACTION_MENU', 'INPUT_MP_TEXT_CHAT_ALL', 'INPUT_MP_TEXT_CHAT_TEAM',
    'INPUT_MP_TEXT_CHAT_FRIENDS', 'INPUT_MP_TEXT_CHAT_CREW', 'INPUT_PUSH_TO_TALK', 'INPUT_CREATOR_LS',
    'INPUT_CREATOR_RS', 'INPUT_CREATOR_LT', 'INPUT_CREATOR_RT', 'INPUT_CREATOR_MENU_TOGGLE', 'INPUT_CREATOR_ACCEPT',
    'INPUT_CREATOR_DELETE', 'INPUT_REPLAY_START_STOP_RECORDING', 'INPUT_REPLAY_START_STOP_RECORDING_SECONDARY',
    'INPUT_VEH_MOVE_LR', 'INPUT_VEH_MOVE_UD', 'INPUT_VEH_SPECIAL', 'INPUT_VEH_GUN_LR', 'INPUT_VEH_GUN_UD',
    'INPUT_VEH_AIM', 'INPUT_VEH_ATTACK', 'INPUT_VEH_ATTACK2', 'INPUT_VEH_ACCELERATE', 'INPUT_VEH_BRAKE',
    'INPUT_VEH_DUCK', 'INPUT_VEH_HEADLIGHT', 'INPUT_VEH_EXIT', 'INPUT_VEH_HANDBRAKE', 'INPUT_VEH_HOTWIRE_LEFT',
    'INPUT_VEH_HOTWIRE_RIGHT', 'INPUT_VEH_LOOK_BEHIND', 'INPUT_VEH_CIN_CAM', 'INPUT_VEH_NEXT_RADIO',
    'INPUT_VEH_PREV_RADIO', 'INPUT_VEH_NEXT_RADIO_TRACK', 'INPUT_VEH_PREV_RADIO_TRACK', 'INPUT_VEH_RADIO_WHEEL',
    'INPUT_VEH_HORN', 'INPUT_VEH_SHUFFLE', 'INPUT_VEH_SELECT_NEXT_WEAPON', 'INPUT_VEH_SELECT_PREV_WEAPON',
    'INPUT_VEH_ROOF', 'INPUT_VEH_JUMP', 'INPUT_VEH_GRAPPLING_HOOK', 'INPUT_VEH_PUSHBIKE_PEDAL',
    'INPUT_VEH_PUSHBIKE_SPRINT', 'INPUT_VEH_DROP_PROJECTILE', 'INPUT_VEH_MOUSE_CONTROL_OVERRIDE',
    'INPUT_VEH_FLY_THROTTLE_UP', 'INPUT_VEH_FLY_THROTTLE_DOWN', 'INPUT_VEH_FLY_YAW_LEFT', 'INPUT_VEH_FLY_YAW_RIGHT',
    'INPUT_PARACHUTE_DEPLOY', 'INPUT_PARACHUTE_DETACH', 'INPUT_MAP_POI', 'INPUT_VEH_SUB_ASCEND',
    'INPUT_VEH_SUB_DESCEND', 'INPUT_SWITCH_VISOR', 'INPUT_VEH_CINEMATIC_UP_ONLY', 'INPUT_VEH_CINEMATIC_DOWN_ONLY',
    'INPUT_FRONTEND_PAUSE', 'INPUT_REPLAY_SCREENSHOT', 'INPUT_ACTION_FOR_SCRIPT', 'INPUT_FOR_INTERACTION', 'INPUT_GAIT',
}

local KEYS = {
    { 0x01, 'Mouse1' }, { 0x02, 'Mouse2' }, { 0x04, 'Mouse3' }, { 0x05, 'Mouse4' }, { 0x06, 'Mouse5' },
    { 0x08, 'Backspace' }, { 0x09, 'Tab' }, { 0x0D, 'Enter' }, { 0x10, 'Shift' }, { 0x11, 'Ctrl' }, { 0x12, 'Alt' },
    { 0x14, 'CapsLock' }, { 0x1B, 'Esc' }, { 0x20, 'Space' }, { 0x21, 'PageUp' }, { 0x22, 'PageDown' },
    { 0x23, 'End' }, { 0x24, 'Home' }, { 0x25, 'Left' }, { 0x26, 'Up' }, { 0x27, 'Right' }, { 0x28, 'Down' },
    { 0x2D, 'Insert' }, { 0x2E, 'Delete' }, { 0xC0, '`' }, { 0xBA, ';' }, { 0xBB, '=' }, { 0xBC, ',' }, { 0xBD, '-' },
    { 0xBE, '.' }, { 0xBF, '/' }, { 0xDB, '[' }, { 0xDC, '\\' }, { 0xDD, ']' }, { 0xDE, "'" },
}
for c = 0x30, 0x39 do KEYS[#KEYS + 1] = { c, string.char(c) } end
for c = 0x41, 0x5A do KEYS[#KEYS + 1] = { c, string.char(c) } end
for n = 1, 12 do KEYS[#KEYS + 1] = { 0x6F + n, 'F' .. n } end
for n = 0, 9 do KEYS[#KEYS + 1] = { 0x60 + n, 'Num' .. n } end

local hashes = {}
local seenNames = {}
for _, name in ipairs(CONTROLS) do
    if not seenNames[name] then
        seenNames[name] = true
        hashes[#hashes + 1] = { name = name, hash = GetHashKey(name) }
    end
end

local running = false
local rawReady = false
local pressedAt = {}
local keyDowns = {}
local pending = {}
local stats = { keys = 0, controls = 0 }

local function flushLine(text)
    pending[#pending + 1] = text
end

local function controlsNear(t)
    local out = {}
    for name, at in pairs(pressedAt) do
        if math.abs(at - t) <= cfg.WindowMs then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

local function onKey(name)
    if not running then return end
    stats.keys = stats.keys + 1
    keyDowns[#keyDowns + 1] = { name = name, at = GetGameTimer() }
end

local function registerRaw()
    if rawReady or type(RegisterRawKeymap) ~= 'function' then return rawReady end
    for _, k in ipairs(KEYS) do
        local vk, name = k[1], k[2]
        pcall(RegisterRawKeymap, 'lcore_keyprobe_' .. vk, function() onKey(name) end, function() end, vk)
    end
    rawReady = true
    return true
end

local function run(seconds)
    if running then return end
    running = true
    pressedAt, keyDowns, pending = {}, {}, {}
    stats = { keys = 0, controls = 0 }
    local raw = registerRaw()
    local held = {}
    local usedByKey = {}
    local loose = {}
    local ends = GetGameTimer() + seconds * 1000
    TriggerEvent('lcore-ui:notify', 'objective', ('Key probe: press keys one at a time (~b~%d s~s~)'):format(seconds), 0)
    flushLine(('started: %d s, %d control names, raw keys %s'):format(seconds, #hashes, raw and 'on' or 'unavailable'))
    CreateThread(function()
        while GetGameTimer() < ends do
            local now = GetGameTimer()
            for _, c in ipairs(hashes) do
                local ok, down = pcall(IsControlPressed, 0, c.hash)
                down = ok and (down == true or down == 1)
                if down and not held[c.name] then
                    pressedAt[c.name] = now
                    stats.controls = stats.controls + 1
                    loose[c.name] = now
                end
                held[c.name] = down
            end
            local i = 1
            while i <= #keyDowns do
                local k = keyDowns[i]
                if now - k.at >= cfg.WindowMs then
                    local names = controlsNear(k.at)
                    for _, n in ipairs(names) do usedByKey[n] = true; loose[n] = nil end
                    flushLine(('key %-9s -> %s'):format(k.name, #names > 0 and table.concat(names, ', ') or '(no game control)'))
                    table.remove(keyDowns, i)
                else
                    i = i + 1
                end
            end
            for name, at in pairs(loose) do
                if now - at > cfg.WindowMs * 2 and not usedByKey[name] then
                    flushLine(('no key   -> %s (mouse, wheel or pad)'):format(name))
                    loose[name] = nil
                end
            end
            Wait(0)
        end
        flushLine(('done: %d key presses, %d control presses'):format(stats.keys, stats.controls))
        running = false
        TriggerEvent('lcore-ui:notify', 'clearObjective')
    end)
end

CreateThread(function()
    while true do
        Wait(1000)
        if #pending > 0 then
            local batch = pending
            pending = {}
            TriggerServerEvent('lcore-devtools:keyprobe', batch)
        end
    end
end)

LCoreClient.Push.on('devtools:keyprobe', function(data)
    local seconds = type(data) == 'table' and data.seconds
    run(math.max(5, math.min(60, tonumber(seconds) or cfg.Seconds)))
end)
