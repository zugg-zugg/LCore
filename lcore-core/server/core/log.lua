-- Console logging with a consistent "[lcore-core][LEVEL][scope]" prefix.
-- Always pass untrusted text as an argument, never as the format string.

LCore.Log = {}
local L = LCore.Log

function L.write(level, scope, fmt, ...)
    if level == 'debug' and not (LCore.Config.Server and LCore.Config.Server.debug) then return end
    local message
    if select('#', ...) > 0 then
        local ok, res = pcall(string.format, fmt, ...)
        message = ok and res or tostring(fmt)
    else
        message = tostring(fmt)
    end
    -- VI:MP already prefixes print output with "[lcore-core]".
    LCore.Platform.print(('[%s][%s] %s'):format(level:upper(), scope, message))
end

function L.debug(scope, fmt, ...) L.write('debug', scope, fmt, ...) end
function L.info(scope, fmt, ...) L.write('info', scope, fmt, ...) end
function L.warn(scope, fmt, ...) L.write('warn', scope, fmt, ...) end
function L.error(scope, fmt, ...) L.write('error', scope, fmt, ...) end

-- Wraps a function so any raised error is logged and returned as a structured result.
function LCore.guard(scope, fn)
    return function(...)
        local ok, res = pcall(fn, ...)
        if ok then return res end
        L.error(scope, '%s', tostring(res))
        return LCore.err('internal_error', 'Something went wrong. Please try again.')
    end
end
