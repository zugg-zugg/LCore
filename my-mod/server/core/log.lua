-- Console logging with a consistent "[my-mod][LEVEL][scope]" prefix.
-- Always pass untrusted text as an argument, never as the format string.

MyMod.Log = {}
local L = MyMod.Log

function L.write(level, scope, fmt, ...)
    if level == 'debug' and not (MyMod.Config.Server and MyMod.Config.Server.debug) then return end
    local message
    if select('#', ...) > 0 then
        local ok, res = pcall(string.format, fmt, ...)
        message = ok and res or tostring(fmt)
    else
        message = tostring(fmt)
    end
    -- VI:MP already prefixes print output with "[my-mod]".
    MyMod.Platform.print(('[%s][%s] %s'):format(level:upper(), scope, message))
end

function L.debug(scope, fmt, ...) L.write('debug', scope, fmt, ...) end
function L.info(scope, fmt, ...) L.write('info', scope, fmt, ...) end
function L.warn(scope, fmt, ...) L.write('warn', scope, fmt, ...) end
function L.error(scope, fmt, ...) L.write('error', scope, fmt, ...) end

-- Wraps a function so any raised error is logged and returned as a structured result.
function MyMod.guard(scope, fn)
    return function(...)
        local ok, res = pcall(fn, ...)
        if ok then return res end
        L.error(scope, '%s', tostring(res))
        return MyMod.err('internal_error', 'Something went wrong. Please try again.')
    end
end
