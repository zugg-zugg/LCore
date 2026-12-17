-- Key names <-> Windows virtual-key codes, used for the chat key and its player override.
-- The web page reports KeyboardEvent.keyCode, which equals the virtual-key code for every
-- key listed here.

RPChatClient = RPChatClient or {}
RPChatClient.Keys = {}
local K = RPChatClient.Keys

local byName, byCode = {}, {}

local function add(name, code)
    byName[name] = code
    byCode[code] = name
end

for i = 0, 25 do add(string.char(65 + i), 0x41 + i) end
for i = 0, 9 do add(tostring(i), 0x30 + i) end
for i = 1, 12 do add('F' .. i, 0x6F + i) end
for i = 0, 9 do add('NUMPAD' .. i, 0x60 + i) end
add('ENTER', 0x0D) add('TAB', 0x09) add('SPACE', 0x20)
add('PAGEUP', 0x21) add('PAGEDOWN', 0x22) add('END', 0x23) add('HOME', 0x24)
add('LEFT', 0x25) add('UP', 0x26) add('RIGHT', 0x27) add('DOWN', 0x28) add('DELETE', 0x2E)
add(';', 0xBA) add('=', 0xBB) add(',', 0xBC) add('-', 0xBD) add('.', 0xBE) add('/', 0xBF)
add('[', 0xDB) add('\\', 0xDC) add(']', 0xDD) add("'", 0xDE)

-- Reserved by VI:MP (F4-F10, INSERT, backquote) or unusable (Escape, Backspace).
local RESERVED = { [0x73] = true, [0x74] = true, [0x75] = true, [0x76] = true, [0x77] = true,
    [0x78] = true, [0x79] = true, [0x2D] = true, [0xC0] = true, [0x1B] = true, [0x08] = true }

function K.code(name)
    if type(name) ~= 'string' then return nil end
    return byName[name:upper()]
end

function K.name(code)
    return byCode[code]
end

-- Returns code, name for an allowed key, or nil, reason.
function K.validate(code)
    code = math.tointeger(tonumber(code))
    if not code then return nil, 'Unknown key.' end
    if RESERVED[code] then return nil, 'That key is reserved by the game.' end
    local name = byCode[code]
    if not name then return nil, 'That key cannot be used.' end
    return code, name
end
