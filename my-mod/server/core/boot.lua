-- Lifecycle: boot after every script has loaded, player join/drop, and resource stop.
-- Loaded last (see fxmanifest.lua).

local booted = false

local function boot()
    if booted then return end
    booted = true
    MyMod.Log.info('core', 'starting my-mod v%s', MyMod.version)
    local ok, e = pcall(MyMod.Modules.bootAll)
    if not ok then MyMod.Log.error('core', 'boot failed: %s', tostring(e)) end
    for _, m in ipairs(MyMod.Modules.list()) do
        MyMod.Log.info('core', 'module %-10s %-8s schema v%d', m.name, m.state, m.schemaVersion)
    end
    MyMod.ready = true
    MyMod.Hooks.emit('framework:ready')
end
MyMod._boot = boot

-- Lets the client ask where it is in the flow (on first load or after a UI reload).
MyMod.RPC.register('session:ready', { stage = 'any', rate = { max = 5, per = 10000 } }, function(_, session)
    if not MyMod.ready then return MyMod.err('not_ready', 'Server is starting, please wait.') end
    return MyMod.ok({
        stage = session.stage,
        username = session.username,
        character = session.character and MyMod.Characters.publicCharacter(session.character) or nil,
        allowRegistration = MyMod.Config.Server.accounts.allowRegistration,
    })
end)

AddEventHandler('onResourceStart', function(resource)
    if resource == GetCurrentResourceName() then boot() end
end)

-- Fallback in case onResourceStart for this resource fired before the handler existed.
SetTimeout(500, boot)

AddEventHandler('playerJoining', function()
    local src = tonumber(source)
    if src then MyMod.Sessions.ensure(src) end
end)

AddEventHandler('playerDropped', function(reason)
    local src = tonumber(source)
    if src then MyMod.Sessions.close(src, 'dropped') end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        -- Save everyone before the Lua state closes. Clients reload with the resource and
        -- will be asked to log in again.
        for _, s in ipairs(MyMod.Sessions.all()) do
            MyMod.Sessions.close(s.src, 'resource_stop')
        end
        MyMod.Modules.stopAll()
        MyMod.Log.info('core', 'stopped')
    else
        MyMod.Hooks.removeOwner(resource)
        MyMod.RPC.removeOwner(resource)
        MyMod.Modules.removeOwner(resource)
    end
end)
