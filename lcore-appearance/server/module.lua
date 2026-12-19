-- Appearance: what each character looks like, the creator that sets it, and the lock.
--
-- A look is a base person (a ped model: face, skin and body come with it) plus one choice per
-- slot in config.lua: an item hash, or 0 for "none" in an optional slot. Slots not
-- chosen keep what the person wears. Owns lcore_appearance_looks.
--
-- The creator opens when a character spawns without a locked look. While it is open the
-- player is in a bucket of their own. Saving locks the look (config lockAfterCreation); staff
-- reopen it with /resetlook. A barber, tailor or surgeon module can do the same later through
-- exports['lcore-appearance']:openEditor(src).
--
-- People come from data/people.lua (adult GTA VI models with sex, age and build), filtered
-- by the character's sex. Until a curated item list exists, items are what the appearance lab
-- in lcore-devtools has seen; an item only ever seen on the other sex is not offered.

local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local A = {}
LCore.Appearance = A

-- Players allowed to save a look right now (the creator is open for them), by server id.
local editing = {}

local function cfg() return LCore.Config.Appearance end
local function hexOf(n) return ('%08X'):format(n & 0xFFFFFFFF) end

local function slotDefs()
    local out = {}
    for _, section in ipairs(cfg().sections) do
        for _, def in ipairs(section.slots) do out[def.slot & 0xFFFFFFFF] = def end
    end
    return out
end

-- choices from storage or a client: { ["864B03AE"] = hash, ... } -> { [slot] = hash }
local function decodeChoices(raw)
    if type(raw) ~= 'string' or raw == '' then return {} end
    local good, data = pcall(json.decode, raw)
    if not good or type(data) ~= 'table' then return nil end
    local out = {}
    for k, v in pairs(data) do
        local slot = type(k) == 'string' and k:match('^%x%x%x%x%x%x%x%x$') and tonumber(k, 16)
        local hash = math.tointeger(tonumber(v))
        if not slot or not hash or hash < 0 or hash > 0xFFFFFFFF then return nil end
        out[slot] = hash
    end
    return out
end

-- The base person's own outfit as the game rolled it: [{h = hash, v = variant}]. Kept so the
-- same face, skin and clothes come back at every spawn instead of a new random roll.
function A.cleanBase(raw)
    local list = raw
    if type(raw) == 'string' then
        if raw == '' then return nil end
        local good, data = pcall(json.decode, raw)
        if not good then return nil end
        list = data
    end
    if type(list) ~= 'table' then return nil end
    local out = {}
    for i, it in ipairs(list) do
        if i > 64 then break end
        local h = type(it) == 'table' and math.tointeger(tonumber(it.h))
        if h and h >= 0 and h <= 0xFFFFFFFF then
            local v = math.tointeger(tonumber(it.v)) or 0
            out[#out + 1] = { h = h, v = math.max(0, math.min(0xFFFFFFFF, v)) }
        end
    end
    return #out > 0 and out or nil
end

local function decodeBody(raw)
    if type(raw) ~= 'string' or raw == '' then return {} end
    local good, data = pcall(json.decode, raw)
    return good and LCore.Body.clean(data) or {}
end

local function encodeChoices(choices)
    local out = {}
    for slot, hash in pairs(choices) do out[hexOf(slot)] = hash end
    return out
end

function A.get(characterId)
    local row = DB.single('SELECT model, choices, locked, base, body FROM lcore_appearance_looks WHERE character_id = ?', { characterId })
    if not row then return nil end
    return {
        model = (row.model ~= nil and row.model ~= '') and row.model or nil,
        choices = decodeChoices(row.choices) or {},
        locked = U.toInteger(row.locked) == 1,
        base = A.cleanBase(row.base),
        body = decodeBody(row.body),
    }
end

local sexByModel = nil
local function modelSex(key)
    if not sexByModel then
        sexByModel = {}
        for _, p in ipairs(LCore.People or {}) do sexByModel[p.key] = p.sex end
    end
    return sexByModel[key]
end

-- People of this sex (any sex if the list has none of it, e.g. a sex added in config/core.lua).
local function peopleFor(sex)
    local out, all = {}, {}
    for _, p in ipairs(LCore.People or {}) do
        local entry = { key = p.key, age = p.age, build = p.build }
        all[#all + 1] = entry
        if p.sex == sex then out[#out + 1] = entry end
    end
    if #out == 0 then out = all end
    for i, p in ipairs(out) do p.label = ('Person %d'):format(i) end
    return out
end

-- The sex an item is for: the only sex of the people it was seen on, or nil if both or unknown.
local function itemSex(models)
    local found = nil
    for _, key in ipairs(models or {}) do
        local s = modelSex(key)
        if s then
            if found and found ~= s then return nil end
            found = s
        end
    end
    return found
end

-- What the creator offers this sex: people and, per section, the slots with their items.
function A.options(sex)
    local lab = LCore.Modules.isStarted('applab') and LCore.use('lcore-devtools') or nil
    local sections = {}
    for _, section in ipairs(cfg().sections) do
        local slots = {}
        for _, def in ipairs(section.slots) do
            local items = {}
            for _, it in ipairs(lab and lab.itemsWithModels(def.slot & 0xFFFFFFFF) or {}) do
                local only = itemSex(it.models)
                if not only or not sex or only == sex then items[#items + 1] = it.hash end
            end
            if #items > 0 then
                slots[#slots + 1] = { slot = hexOf(def.slot), label = def.label, optional = def.optional == true, items = items }
            end
        end
        if #slots > 0 then sections[#sections + 1] = { id = section.id, label = section.label, slots = slots } end
    end
    return { people = peopleFor(sex), sections = sections }
end

local function validate(model, choices, sex)
    local opts = A.options(sex)
    if model ~= nil or #opts.people > 0 then
        local known = false
        for _, p in ipairs(opts.people) do if p.key == model then known = true break end end
        if not known then return err('bad_model', model and 'That person is not on offer.' or 'Choose a person.') end
    end
    local defs, offered = slotDefs(), {}
    for _, section in ipairs(opts.sections) do
        for _, s in ipairs(section.slots) do
            local set = {}
            for _, h in ipairs(s.items) do set[h] = true end
            offered[tonumber(s.slot, 16)] = set
        end
    end
    for slot, hash in pairs(choices) do
        local def = defs[slot]
        if not def then return err('bad_slot', 'Unknown slot ' .. hexOf(slot) .. '.') end
        if hash == 0 then
            if not def.optional then return err('required', def.label .. ' cannot be left empty.') end
        elseif not (offered[slot] and offered[slot][hash]) then
            return err('bad_item', 'That ' .. def.label:lower() .. ' is not on offer.')
        end
    end
    return ok()
end

function A.save(characterId, model, choices, locked, base, body)
    DB.exec([[INSERT OR REPLACE INTO lcore_appearance_looks (character_id, model, choices, locked, base, body, updated_at)
              VALUES (?, ?, ?, ?, ?, ?, ?)]],
        { characterId, model or '', json.encode(encodeChoices(choices)), locked and 1 or 0,
          base and json.encode(base) or '', next(body or {}) and json.encode(body) or '', U.now() })
end

-- Everyone else sees this body through the state bag (client/body.lua applies it).
local BODY_BAG = 'lcoreBody'
function A.shareBody(src, ch, shape)
    if not LCore.Body.enabled() or not src then return end
    if ch == nil then return LCore.Platform.setState(src, BODY_BAG, nil) end
    local final, scale = LCore.Body.final(shape, ch.height, ch.weight)
    LCore.Platform.setState(src, BODY_BAG, { shape = final, scale = scale })
end

-- Lets a playing character edit their look once (staff, or later a barber or surgeon).
function A.openEditor(src)
    if not LCore.Sessions.characterId(src) then return err('not_playing', 'Not playing a character.') end
    editing[src] = true
    LCore.RPC.push(src, 'appearance:open', {})
    return ok()
end

LCore.Modules.register({
    name = 'appearance',
    dependsOn = { 'characters' },
    migrations = {
        {
            version = 1,
            name = 'create_appearance',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_appearance_looks (
                    character_id INTEGER PRIMARY KEY,
                    model TEXT NOT NULL DEFAULT '',
                    choices TEXT NOT NULL DEFAULT '{}',
                    locked INTEGER NOT NULL DEFAULT 0,
                    updated_at INTEGER NOT NULL
                )]],
            },
        },
        {
            version = 2,
            name = 'base_and_body',
            up = {
                [[ALTER TABLE lcore_appearance_looks ADD COLUMN base TEXT NOT NULL DEFAULT '']],
                [[ALTER TABLE lcore_appearance_looks ADD COLUMN body TEXT NOT NULL DEFAULT '']],
            },
        },
    },
    onStart = function()
        local Hooks, RPC, Commands = LCore.Hooks, LCore.RPC, LCore.Commands

        Hooks.on('character:spawn', function(spawn, src, ch)
            local look = A.get(ch.id)
            if look and look.model then spawn.model = look.model end
            spawn.appearance = { choices = look and encodeChoices(look.choices) or {}, base = look and look.base or nil }
            A.shareBody(src, ch, look and look.body)
            if not (look and look.locked) then
                spawn.appearance.creator = true
                editing[src] = true
            end
            return spawn
        end)

        Hooks.on('character:deleting', function(ch)
            DB.exec('DELETE FROM lcore_appearance_looks WHERE character_id = ?', { ch.id })
        end)

        Hooks.on('character:unloaded', function(src)
            editing[src] = nil
            A.shareBody(src, nil)
        end)

        -- Staff changed height or weight: everyone sees the new body.
        Hooks.on('character:updated', function(characterId, changed)
            if type(changed) ~= 'table' or not (changed.height ~= nil or changed.weight ~= nil) then return end
            local src = LCore.Sessions.findByCharacter(characterId)
            src = src and src.src
            local ch = src and LCore.Characters.get(characterId)
            local look = ch and A.get(characterId)
            if ch then A.shareBody(src, ch, look and look.body) end
        end)

        -- A look saved before bases were kept: the first spawn after the update keeps what the
        -- game rolled from then on.
        RPC.register('appearance:pinBase', {
            stage = 'playing',
            rate = { max = 2, per = 60000 },
            schema = { base = { type = 'string', max = 6000 } },
        }, function(src, session, p)
            local look = A.get(session.character.id)
            if not look or not look.locked or look.base then return err('not_needed', 'Nothing to keep.') end
            local base = A.cleanBase(p.base)
            if not base then return err('bad_base', 'Bad appearance data.') end
            DB.exec('UPDATE lcore_appearance_looks SET base = ? WHERE character_id = ?', { json.encode(base), session.character.id })
            return ok()
        end)

        -- The creator asks for its options; the player moves to a private bucket meanwhile.
        RPC.register('appearance:open', { stage = 'playing', rate = { max = 6, per = 10000 } }, function(src, session)
            if not editing[src] then return err('locked', 'Your appearance is locked.') end
            LCore.Sessions.isolate(src)
            local look = A.get(session.character.id)
            local opts = A.options(session.character.sex)
            local model = look and look.model or nil
            -- A new character starts as the first person of their sex, not as whoever they are now.
            if not model and #opts.people > 0 then model = opts.people[1].key end
            opts.current = {
                model = model,
                choices = look and encodeChoices(look.choices) or {},
                base = look and look.model == model and look.base or nil,
                body = look and look.body or {},
            }
            if LCore.Body.enabled() then
                opts.body = LCore.Body.view()
                opts.body.height = session.character.height
                opts.body.weight = session.character.weight
            end
            return ok(opts)
        end)

        RPC.register('appearance:save', {
            stage = 'playing',
            exclusive = true,
            rate = { max = 5, per = 10000 },
            schema = {
                model = { type = 'string', max = 20, optional = true },
                choices = { type = 'string', max = 4000 },
                base = { type = 'string', max = 6000, optional = true },
                body = { type = 'string', max = 3000, optional = true },
            },
        }, function(src, session, p)
            if not editing[src] then return err('locked', 'Your appearance is locked.') end
            local model = (p.model and p.model ~= '') and p.model:upper():gsub('^0X', '0x') or nil
            local choices = decodeChoices(p.choices)
            if not choices then return err('bad_choices', 'Bad appearance data.') end
            local valid = validate(model, choices, session.character.sex)
            if not valid.ok then return valid end
            local base = A.cleanBase(p.base)
            local body = decodeBody(p.body)
            A.save(session.character.id, model, choices, cfg().lockAfterCreation ~= false, base, body)
            A.shareBody(src, session.character, body)
            editing[src] = nil
            LCore.Platform.setBucket(src, LCore.Config.Server.spawn.bucket or 0)
            LCore.Log.info('appearance', '%s (%d) saved the look of #%d', session.username or '?', src, session.character.id)
            LCore.Logs.add('appearance:save', src, { model = model })
            return ok({ message = 'Appearance saved.' })
        end)

        Commands.admin('resetlook', { usage = '<id|c<charId>>', help = 'Unlock a character\'s appearance and open the creator' }, function(_, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            DB.exec('UPDATE lcore_appearance_looks SET locked = 0 WHERE character_id = ?', { t.data.characterId })
            if t.data.src then
                local opened = A.openEditor(t.data.src)
                if not opened.ok then return opened end
                return ('Opened the creator for %s.'):format(t.data.name)
            end
            return ('%s will get the creator on their next spawn.'):format(t.data.name)
        end)
    end,
})
