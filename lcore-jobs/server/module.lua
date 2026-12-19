-- Jobs: registry in config.lua, per-character job + grade, duty state and paychecks.
-- Other resources use it through exports['lcore-jobs'] (server/api.lua).
--
-- Hooks emitted:
--   job:changed (characterId, job, grade, oldJob, oldGrade)
--   job:duty    (characterId, onDuty)

local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local J = {}
LCore.Jobs = J
LCore.Economy = LCore.use('lcore-economy')

-- Players on duty, by server id. Cleared when their character unloads.
local duty = {}

local function cfg() return LCore.Config.Jobs end

function J.definition(job)
    if type(job) ~= 'string' then return nil end
    return cfg().list[job]
end

function J.gradeOf(job, grade)
    local def = J.definition(job)
    if not def then return nil end
    for _, g in ipairs(def.grades) do
        if g.grade == grade then return g end
    end
    return nil
end

function J.ensure(characterId)
    DB.exec('INSERT OR IGNORE INTO lcore_jobs_characters (character_id, job, grade, updated_at) VALUES (?, ?, 0, ?)',
        { characterId, cfg().defaultJob, U.now() })
end

local function describe(job, grade, onDuty)
    local def = J.definition(job) or J.definition(cfg().defaultJob)
    local g = J.gradeOf(job, grade) or def.grades[1]
    return {
        job = job, label = def.label, grade = grade, gradeLabel = g.label, salary = g.salary or 0,
        onDuty = onDuty == true, alwaysPaid = def.alwaysPaid == true,
        isDefault = job == cfg().defaultJob,
    }
end

J.getJob = LCore.guard('jobs', function(characterId)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then return err('unknown_character', 'Character not found.') end
    J.ensure(id)
    local row = DB.single('SELECT job, grade FROM lcore_jobs_characters WHERE character_id = ?', { id })
    local src = LCore.core.getPlayerByCharacterId(id)
    return ok(describe(row.job, U.toInteger(row.grade) or 0, src and duty[src]))
end)

local function pushHud(src, info)
    LCore.RPC.push(src, 'hud:update', { job = info.label, jobGrade = info.gradeLabel, onDuty = info.onDuty or info.alwaysPaid })
end

function J.setJob(characterId, job, grade, reason)
    grade = U.toInteger(grade) or 0
    return DB.atomic(function()
        local id = U.toInteger(characterId)
        if not id or not LCore.Characters.exists(id) then DB.abort('unknown_character', 'Character not found.') end
        if not J.definition(job) then DB.abort('unknown_job', ('Unknown job "%s".'):format(tostring(job))) end
        if not J.gradeOf(job, grade) then DB.abort('unknown_grade', ('Job "%s" has no grade %d.'):format(job, grade)) end
        J.ensure(id)
        local old = DB.single('SELECT job, grade FROM lcore_jobs_characters WHERE character_id = ?', { id })
        DB.exec('UPDATE lcore_jobs_characters SET job = ?, grade = ?, updated_at = ? WHERE character_id = ?', { job, grade, U.now(), id })
        DB.afterCommit(function()
            local oldJob, oldGrade = old.job, U.toInteger(old.grade) or 0
            LCore.Log.info('jobs', 'character #%d job %s/%d -> %s/%d (%s)', id, oldJob, oldGrade, job, grade, reason or 'unspecified')
            LCore.Logs.add('job:set', nil, { character = id, job = job, grade = grade, fromJob = oldJob, fromGrade = oldGrade,
                reason = reason or 'unspecified' })
            local s = LCore.Sessions.findByCharacter(id)
            if s then
                if job ~= oldJob then duty[s.src] = J.definition(job).defaultDuty == true end
                pushHud(s.src, describe(job, grade, duty[s.src]))
            end
            LCore.Hooks.emit('job:changed', id, job, grade, oldJob, oldGrade)
        end)
        return ok(describe(job, grade, false))
    end)
end

function J.setDuty(src, onDuty)
    local s = LCore.Sessions.get(src)
    if not s or not s.character then return err('not_playing', 'You are not playing a character.') end
    local info = J.getJob(s.character.id)
    if not info.ok then return info end
    if info.data.isDefault then return err('no_job', 'You have no job to clock in to.') end
    duty[src] = onDuty == true
    info.data.onDuty = duty[src]
    pushHud(src, info.data)
    LCore.Hooks.emit('job:duty', s.character.id, duty[src])
    LCore.Logs.add('job:duty', src, { job = info.data.job, onDuty = duty[src] })
    return ok({ onDuty = duty[src], message = duty[src] and ('You are now on duty as ' .. info.data.gradeLabel .. '.') or 'You are now off duty.' })
end

function J.isOnDuty(src)
    return duty[tonumber(src)] == true
end

-- Pays every playing character who is on duty (or whose job is alwaysPaid).
function J.payAll()
    local paid = 0
    for _, s in ipairs(LCore.Sessions.playing()) do
        local info = J.getJob(s.character.id)
        if info.ok and info.data.salary > 0 and (duty[s.src] or info.data.alwaysPaid) then
            local res = LCore.Economy.addMoney(s.character.id, cfg().payTo, info.data.salary, 'paycheck:' .. info.data.job)
            if res.ok then
                paid = paid + 1
                LCore.RPC.notify(s.src, ('Paycheck: %s (%s)'):format(U.formatMoney(info.data.salary), info.data.gradeLabel), 'success')
            end
        end
    end
    return paid
end

LCore.Modules.register({
    name = 'jobs',
    dependsOn = { 'economy' },
    migrations = {
        {
            version = 1,
            name = 'create_character_jobs',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_jobs_characters (
                    character_id INTEGER PRIMARY KEY,
                    job TEXT NOT NULL,
                    grade INTEGER NOT NULL DEFAULT 0,
                    updated_at INTEGER NOT NULL DEFAULT 0
                )]],
            },
        },
    },

    onStart = function()
        local Hooks = LCore.Hooks
        Hooks.on('character:creating', function(character) J.ensure(character.id) end)
        Hooks.on('character:deleting', function(character)
            DB.exec('DELETE FROM lcore_jobs_characters WHERE character_id = ?', { character.id })
        end)
        Hooks.on('character:loaded', function(src, character)
            local info = J.getJob(character.id)
            if not info.ok then return end
            duty[src] = (J.definition(info.data.job).defaultDuty == true)
            info.data.onDuty = duty[src]
            pushHud(src, info.data)
        end)
        Hooks.on('character:unloaded', function(src) duty[src] = nil end)

        Hooks.on('character:summary', function(summary, characterId)
            local row = DB.single('SELECT job, grade FROM lcore_jobs_characters WHERE character_id = ?', { characterId })
            local d = describe(row and row.job or cfg().defaultJob, row and U.toInteger(row.grade) or 0, false)
            summary.job = d.label
            summary.jobGrade = d.gradeLabel
            return summary
        end)

        LCore.RPC.register('jobs:get', { stage = 'playing' }, function(_, session)
            return J.getJob(session.character.id)
        end)

        LCore.RPC.register('jobs:toggleDuty', { stage = 'playing', rate = { max = 3, per = 10000 } }, function(src)
            return J.setDuty(src, not duty[src])
        end)

        LCore.Commands.player('duty', { help = 'Go on or off duty' }, function(src)
            return J.setDuty(src, not duty[src])
        end)

        LCore.Commands.player('job', { help = 'Show your job' }, function(_, session)
            local info = J.getJob(session.character.id)
            if not info.ok then return info end
            local d = info.data
            return ('%s - %s (%s/paycheck, %s)'):format(d.label, d.gradeLabel, U.formatMoney(d.salary),
                (d.onDuty or d.alwaysPaid) and 'on duty' or 'off duty')
        end)

        J._running = true
        CreateThread(function()
            while J._running do
                Wait(cfg().paycheckMinutes * 60000)
                if not J._running then break end
                local okPay, res = pcall(J.payAll)
                if not okPay then LCore.Log.error('jobs', 'paycheck run failed: %s', tostring(res)) end
            end
        end)
    end,

    onStop = function()
        J._running = false
    end,
})
