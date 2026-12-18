-- Pure Lua 5.4 SHA-256, HMAC-SHA256 and PBKDF2-HMAC-SHA256 for password storage.
-- VI:MP documents no hashing API, so this is self-contained (native 64-bit integers).

LCore.Crypto = {}
local C = LCore.Crypto

local M32 = 0xffffffff
local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local H0 = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }

-- Processes one 64-byte block. H (8 words) is updated in place; W[1..16] holds the block.
local function compress(H, W)
    for t = 17, 64 do
        local w15, w2 = W[t - 15], W[t - 2]
        local s0 = (((w15 >> 7) | (w15 << 25)) ~ ((w15 >> 18) | (w15 << 14)) ~ (w15 >> 3)) & M32
        local s1 = (((w2 >> 17) | (w2 << 15)) ~ ((w2 >> 19) | (w2 << 13)) ~ (w2 >> 10)) & M32
        W[t] = (W[t - 16] + s0 + W[t - 7] + s1) & M32
    end
    local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
    for t = 1, 64 do
        local S1 = (((e >> 6) | (e << 26)) ~ ((e >> 11) | (e << 21)) ~ ((e >> 25) | (e << 7))) & M32
        local ch = (e & f) ~ ((~e) & g)
        local t1 = (h + S1 + ch + K[t] + W[t]) & M32
        local S0 = (((a >> 2) | (a << 30)) ~ ((a >> 13) | (a << 19)) ~ ((a >> 22) | (a << 10))) & M32
        local maj = (a & b) ~ (a & c) ~ (b & c)
        h, g, f, e, d, c, b, a = g, f, e, (d + t1) & M32, c, b, a, (t1 + S0 + maj) & M32
    end
    H[1] = (H[1] + a) & M32; H[2] = (H[2] + b) & M32; H[3] = (H[3] + c) & M32; H[4] = (H[4] + d) & M32
    H[5] = (H[5] + e) & M32; H[6] = (H[6] + f) & M32; H[7] = (H[7] + g) & M32; H[8] = (H[8] + h) & M32
end

local BLOCK_FMT = '>' .. string.rep('I4', 16)
local DIGEST_FMT = '>' .. string.rep('I4', 8)

local function loadBlock(W, s, pos)
    W[1], W[2], W[3], W[4], W[5], W[6], W[7], W[8],
    W[9], W[10], W[11], W[12], W[13], W[14], W[15], W[16] = string.unpack(BLOCK_FMT, s, pos)
end

-- Returns the 32-byte raw digest of msg.
function C.sha256(msg)
    local len = #msg
    local padLen = (55 - len) % 64
    local padded = msg .. '\128' .. string.rep('\0', padLen) .. string.pack('>I8', len * 8)
    local H = { H0[1], H0[2], H0[3], H0[4], H0[5], H0[6], H0[7], H0[8] }
    local W = {}
    for pos = 1, #padded, 64 do
        loadBlock(W, padded, pos)
        compress(H, W)
    end
    return string.pack(DIGEST_FMT, H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8])
end

function C.toHex(s)
    return (s:gsub('.', function(ch) return ('%02x'):format(ch:byte()) end))
end

function C.fromHex(h)
    if type(h) ~= 'string' or #h % 2 ~= 0 or h:find('[^%x]') then return nil end
    return (h:gsub('%x%x', function(pair) return string.char(tonumber(pair, 16)) end))
end

local function xorPad(key, byte)
    local out = {}
    for i = 1, 64 do out[i] = string.char((key:byte(i) or 0) ~ byte) end
    return table.concat(out)
end

local function normaliseKey(key)
    if #key > 64 then key = C.sha256(key) end
    return key .. string.rep('\0', 64 - #key)
end

function C.hmacSha256(key, msg)
    key = normaliseKey(key)
    return C.sha256(xorPad(key, 0x5c) .. C.sha256(xorPad(key, 0x36) .. msg))
end

-- PBKDF2-HMAC-SHA256. The HMAC inner/outer key states are computed once, and each round is
-- exactly two compressions on word arrays (no string building in the hot loop).
-- onYield, if given, is called every `yieldEvery` rounds so long hashes don't block a tick.
function C.pbkdf2(password, salt, iterations, dkLen, onYield, yieldEvery)
    dkLen = dkLen or 32
    yieldEvery = yieldEvery or 2000
    local key = normaliseKey(password)
    local W = {}

    local innerState = { H0[1], H0[2], H0[3], H0[4], H0[5], H0[6], H0[7], H0[8] }
    loadBlock(W, xorPad(key, 0x36), 1)
    compress(innerState, W)
    local outerState = { H0[1], H0[2], H0[3], H0[4], H0[5], H0[6], H0[7], H0[8] }
    loadBlock(W, xorPad(key, 0x5c), 1)
    compress(outerState, W)

    local Hi, Ho, U = {}, {}, {}
    local out = {}
    local blocks = math.ceil(dkLen / 32)
    for blockIndex = 1, blocks do
        -- U1 = HMAC(P, salt || INT(i)) via the generic path (salt length is arbitrary).
        local first = C.hmacSha256(password, salt .. string.pack('>I4', blockIndex))
        U[1], U[2], U[3], U[4], U[5], U[6], U[7], U[8] = string.unpack(DIGEST_FMT, first)
        local T = { U[1], U[2], U[3], U[4], U[5], U[6], U[7], U[8] }
        for round = 2, iterations do
            -- inner: state(ipad) + 32-byte message, padded to one block (total 96 bytes = 768 bits)
            for i = 1, 8 do Hi[i] = innerState[i]; W[i] = U[i] end
            W[9] = 0x80000000; W[10] = 0; W[11] = 0; W[12] = 0; W[13] = 0; W[14] = 0; W[15] = 0; W[16] = 768
            compress(Hi, W)
            for i = 1, 8 do Ho[i] = outerState[i]; W[i] = Hi[i] end
            W[9] = 0x80000000; W[10] = 0; W[11] = 0; W[12] = 0; W[13] = 0; W[14] = 0; W[15] = 0; W[16] = 768
            compress(Ho, W)
            for i = 1, 8 do
                U[i] = Ho[i]
                T[i] = T[i] ~ Ho[i]
            end
            if onYield and round % yieldEvery == 0 then onYield() end
        end
        out[#out + 1] = string.pack(DIGEST_FMT, T[1], T[2], T[3], T[4], T[5], T[6], T[7], T[8])
    end
    return table.concat(out):sub(1, dkLen)
end

-- Salt source. Lua 5.4 seeds math.random randomly per state; this mixes in clocks, a
-- counter and a fresh table address and hashes the lot. Salts need uniqueness, not secrecy.
local counter = 0
function C.randomBytes(n)
    counter = counter + 1
    local timer = (type(GetGameTimer) == 'function') and GetGameTimer() or 0
    local seed = table.concat({
        tostring(os.time()), tostring(os.clock()), tostring(timer), tostring(counter),
        tostring({}), tostring(math.random(0, 0x7fffffff)), tostring(math.random(0, 0x7fffffff)),
    }, '|')
    local buf, i = {}, 0
    local have = 0
    while have < n do
        i = i + 1
        local chunk = C.sha256(seed .. '|' .. i .. '|' .. math.random(0, 0x7fffffff))
        buf[#buf + 1] = chunk
        have = have + #chunk
    end
    return table.concat(buf):sub(1, n)
end

function C.constantTimeEquals(a, b)
    if type(a) ~= 'string' or type(b) ~= 'string' or #a ~= #b then return false end
    local diff = 0
    for i = 1, #a do diff = diff | (a:byte(i) ~ b:byte(i)) end
    return diff == 0
end

local PREFIX = 'pbkdf2-sha256'

-- Stored form: pbkdf2-sha256$<iterations>$<salt hex>$<hash hex>
function C.hashPassword(password, iterations, onYield)
    local salt = C.randomBytes(16)
    local dk = C.pbkdf2(password, salt, iterations, 32, onYield)
    return ('%s$%d$%s$%s'):format(PREFIX, iterations, C.toHex(salt), C.toHex(dk))
end

-- Returns valid, needsRehash. needsRehash is true when the stored hash used fewer
-- iterations than `wantIterations`.
function C.verifyPassword(password, stored, onYield, wantIterations)
    if type(password) ~= 'string' or type(stored) ~= 'string' then return false, false end
    local iter, saltHex, hashHex = stored:match('^pbkdf2%-sha256%$(%d+)%$(%x+)%$(%x+)$')
    iter = tonumber(iter)
    if not iter or iter < 1 or iter > 10000000 then return false, false end
    local salt, expected = C.fromHex(saltHex), C.fromHex(hashHex)
    if not salt or not expected then return false, false end
    local dk = C.pbkdf2(password, salt, iter, #expected, onYield)
    local valid = C.constantTimeEquals(dk, expected)
    return valid, valid and wantIterations ~= nil and iter < wantIterations
end
