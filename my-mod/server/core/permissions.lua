-- Permission layer on top of VI:MP ACE.
--
-- Objects used by the framework:
--   command.<name>   each admin command (also enforced by RegisterCommand's restricted flag)
--   mymod.admin      general admin rights for API callers that want a single check
--
-- Grant them in server.cfg, e.g.
--   add_ace group.admin command.givemoney allow
--   add_principal identifier.license:<license> group.admin

MyMod.Permissions = {}
local Perm = MyMod.Permissions

function Perm.isConsole(src)
    return src == 0 or src == nil
end

function Perm.has(src, object)
    if Perm.isConsole(src) then return true end
    return MyMod.Platform.isAceAllowed(src, object)
end

function Perm.isAdmin(src)
    return Perm.has(src, 'mymod.admin')
end

function Perm.require(src, object)
    if Perm.has(src, object) then return MyMod.ok() end
    return MyMod.err('forbidden', 'You do not have permission to do that.')
end
