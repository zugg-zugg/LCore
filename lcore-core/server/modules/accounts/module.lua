-- Accounts: username + password login portal. Every character belongs to an account.
-- Passwords are stored as salted PBKDF2-HMAC-SHA256 and never logged or echoed.

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local A = {}
LCore.Accounts = A

local function cfg()
    return LCore.Config.Server.accounts
end

-- Lets long hashes yield to the scheduler when running inside a thread.
local function yieldTick()
    if coroutine.isyieldable() then Wait(0) end
end

local dummyHash
local function getDummyHash()
    if not dummyHash then dummyHash = LCore.Crypto.hashPassword('dummy-password-0', cfg().pbkdf2Iterations, yieldTick) end
    return dummyHash
end

local function publicAccount(row)
    return { id = U.toInteger(row.id), username = row.username }
end

function A.findByUsername(username)
    if type(username) ~= 'string' then return nil end
    return DB.single('SELECT * FROM lcore_core_accounts WHERE username_lower = ?', { U.trim(username):lower() })
end

-- The account's banned flag (lcore-admin sets it with a ban and clears it when none is left).
function A.setBanned(accountId, on)
    DB.exec('UPDATE lcore_core_accounts SET banned = ? WHERE id = ?', { on and 1 or 0, U.toInteger(accountId) })
end

function A.get(accountId)
    return DB.single('SELECT id, username, created_at, last_login_at FROM lcore_core_accounts WHERE id = ?', { accountId })
end

A.register = LCore.guard('accounts', function(username, password, license)
    if not cfg().allowRegistration then
        return err('registration_closed', 'Registration is currently closed.')
    end
    local u = V.username(username)
    if not u.ok then return u end
    local p = V.password(password)
    if not p.ok then return p end
    license = license or ''

    if A.findByUsername(u.data) then
        return err('username_taken', 'That username is already taken.', { field = 'username' })
    end
    local limit = cfg().maxAccountsPerLicense
    if license ~= '' and limit > 0 then
        local n = U.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_core_accounts WHERE created_license = ?', { license }, 'n')) or 0
        if n >= limit then
            return err('too_many_accounts', ('You can only create %d accounts.'):format(limit))
        end
    end

    local hash = LCore.Crypto.hashPassword(p.data, cfg().pbkdf2Iterations, yieldTick)
    -- The username may have been taken while hashing yielded; the UNIQUE index decides.
    local inserted, idOrErr = pcall(DB.insert,
        'INSERT INTO lcore_core_accounts (username, username_lower, password_hash, created_license, last_license, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        { u.data, u.data:lower(), hash, license, license, U.now() })
    if not inserted then
        if tostring(idOrErr):lower():find('unique', 1, true) then
            return err('username_taken', 'That username is already taken.', { field = 'username' })
        end
        error(idOrErr, 0)
    end
    LCore.Log.info('accounts', 'registered account #%d (%s)', idOrErr, u.data)
    LCore.Hooks.emit('account:registered', idOrErr, u.data)
    return ok({ id = idOrErr, username = u.data })
end)

-- Checks credentials. Unknown usernames still spend the same hashing time.
A.authenticate = LCore.guard('accounts', function(username, password)
    local invalid = err('invalid_credentials', 'Incorrect username or password.')
    if type(username) ~= 'string' or type(password) ~= 'string' or #password > 200 or #username > 64 then
        return invalid
    end
    local row = A.findByUsername(username)
    local now = U.now()
    if not row then
        LCore.Crypto.verifyPassword(password, getDummyHash(), yieldTick)
        return invalid
    end
    if U.toInteger(row.banned) == 1 then
        -- lcore-admin answers with the ban's own message, or clears a ban that has run out.
        -- Without it the account stays suspended.
        local verdict = LCore.Hooks.filter('account:banned', { banned = true, message = 'This account has been suspended.' }, U.toInteger(row.id))
        if type(verdict) ~= 'table' or verdict.banned ~= false then
            return err('account_banned', type(verdict) == 'table' and tostring(verdict.message) or 'This account has been suspended.')
        end
        A.setBanned(U.toInteger(row.id), false)
    end
    local lockedUntil = U.toInteger(row.locked_until) or 0
    if lockedUntil > now then
        return err('account_locked', ('Too many failed attempts. Try again in %d minute(s).'):format(math.ceil((lockedUntil - now) / 60)))
    end

    local valid, needsRehash = LCore.Crypto.verifyPassword(password, row.password_hash, yieldTick, cfg().pbkdf2Iterations)
    if not valid then
        local fails = (U.toInteger(row.failed_attempts) or 0) + 1
        local lockUntil = 0
        if fails >= cfg().lockAfterFailedLogins then
            lockUntil = now + cfg().lockMinutes * 60
            fails = 0
            LCore.Log.warn('accounts', 'account #%s locked after repeated failed logins', tostring(row.id))
            if LCore.Logs then LCore.Logs.add('account:locked', nil, { accountId = row.id, username = row.username, minutes = cfg().lockMinutes }) end
        end
        DB.exec('UPDATE lcore_core_accounts SET failed_attempts = ?, locked_until = ? WHERE id = ?', { fails, lockUntil, row.id })
        return invalid
    end

    local hash = row.password_hash
    if needsRehash then hash = LCore.Crypto.hashPassword(password, cfg().pbkdf2Iterations, yieldTick) end
    DB.exec('UPDATE lcore_core_accounts SET failed_attempts = 0, locked_until = 0, last_login_at = ?, password_hash = ? WHERE id = ?',
        { now, hash, row.id })
    return ok(publicAccount(row))
end)

A.setPassword = LCore.guard('accounts', function(accountId, newPassword)
    local p = V.password(newPassword)
    if not p.ok then return p end
    local hash = LCore.Crypto.hashPassword(p.data, cfg().pbkdf2Iterations, yieldTick)
    local res = DB.exec('UPDATE lcore_core_accounts SET password_hash = ?, failed_attempts = 0, locked_until = 0 WHERE id = ?', { hash, accountId })
    if res.affectedRows == 0 then return err('not_found', 'Account not found.') end
    return ok({ message = 'Password updated.' })
end)

A.changePassword = LCore.guard('accounts', function(accountId, currentPassword, newPassword)
    local row = DB.single('SELECT password_hash FROM lcore_core_accounts WHERE id = ?', { accountId })
    if not row then return err('not_found', 'Account not found.') end
    if not LCore.Crypto.verifyPassword(currentPassword, row.password_hash, yieldTick) then
        return err('invalid_credentials', 'Your current password is incorrect.', { field = 'currentPassword' })
    end
    return A.setPassword(accountId, newPassword)
end)

-- Binds a verified account to a connected player's session.
function A.startSession(src, session, account)
    local other = LCore.Sessions.findByAccount(account.id)
    if other and other ~= session then
        return err('already_online', 'This account is already logged in.')
    end
    session.accountId = account.id
    session.username = account.username
    session.failedLogins = 0
    DB.exec('UPDATE lcore_core_accounts SET last_license = ? WHERE id = ?', { session.license or '', account.id })
    LCore.Sessions.setStage(session, 'select')
    LCore.Log.info('accounts', '%s (%d) logged in as %s (#%d)', session.name, src, account.username, account.id)
    if LCore.Logs then LCore.Logs.add('account:login', src, { username = account.username, license = session.license }) end
    LCore.Hooks.emit('account:login', src, LCore.Sessions.publicView(session))
    LCore.RPC.push(src, 'session:stage', { stage = 'select', username = account.username })
    return ok({ username = account.username })
end

function A.endSession(src, session)
    if not session.accountId then return end
    local accountId, username = session.accountId, session.username
    session.accountId, session.username = nil, nil
    LCore.Hooks.emit('account:logout', src, accountId, username)
end

local function onFailedLogin(src, session, result, username)
    if LCore.Logs then
        LCore.Logs.add('account:loginFailed', src, { username = tostring(username or ''):sub(1, 64), reason = result.error, license = session.license })
    end
    if result.error ~= 'invalid_credentials' then return result end
    session.failedLogins = (session.failedLogins or 0) + 1
    local max = cfg().maxFailedLoginsPerConnection
    if session.failedLogins >= max then
        LCore.Log.warn('accounts', '%s (%d) kicked after %d failed logins', session.name, src, session.failedLogins)
        if LCore.Logs then LCore.Logs.add('account:kicked', src, { attempts = session.failedLogins, license = session.license }) end
        SetTimeout(250, function() LCore.Platform.drop(src, 'Too many failed login attempts.') end)
    end
    result.details = { attemptsLeft = math.max(0, max - session.failedLogins) }
    return result
end

LCore.Modules.register({
    name = 'accounts',
    required = true,  -- core: cannot be switched off
    migrations = {
        {
            version = 1,
            name = 'create_accounts',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_core_accounts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    username TEXT NOT NULL,
                    username_lower TEXT NOT NULL UNIQUE,
                    password_hash TEXT NOT NULL,
                    created_license TEXT NOT NULL DEFAULT '',
                    last_license TEXT NOT NULL DEFAULT '',
                    created_at INTEGER NOT NULL,
                    last_login_at INTEGER NOT NULL DEFAULT 0,
                    failed_attempts INTEGER NOT NULL DEFAULT 0,
                    locked_until INTEGER NOT NULL DEFAULT 0,
                    banned INTEGER NOT NULL DEFAULT 0
                )]],
                'CREATE INDEX IF NOT EXISTS idx_lcore_core_accounts_license ON lcore_core_accounts (created_license)',
            },
        },
    },

    onStart = function()
        local credentials = {
            username = { type = 'string', max = 64 },
            password = { type = 'string', max = 200 },
        }

        LCore.RPC.register('auth:login', {
            stage = 'auth', exclusive = true, rate = { max = 5, per = 30000 }, schema = credentials,
        }, function(src, session, p)
            local res = A.authenticate(p.username, p.password)
            if LCore.Sessions.get(src) ~= session then return err('gone', 'Session ended.') end
            if not res.ok then return onFailedLogin(src, session, res, p.username) end
            return A.startSession(src, session, res.data)
        end)

        LCore.RPC.register('auth:register', {
            stage = 'auth', exclusive = true, rate = { max = 3, per = 60000 }, schema = credentials,
        }, function(src, session, p)
            local res = A.register(p.username, p.password, session.license)
            if LCore.Sessions.get(src) ~= session then return err('gone', 'Session ended.') end
            if not res.ok then return res end
            if LCore.Logs then LCore.Logs.add('account:register', src, { accountId = res.data.id, username = res.data.username, license = session.license }) end
            return A.startSession(src, session, res.data)
        end)

        LCore.RPC.register('auth:logout', { stage = 'select', exclusive = true }, function(src, session)
            A.endSession(src, session)
            LCore.Sessions.setStage(session, 'auth')
            LCore.RPC.push(src, 'session:stage', { stage = 'auth' })
            return ok()
        end)

        LCore.RPC.register('auth:changePassword', {
            stage = { 'select', 'playing' }, exclusive = true, rate = { max = 3, per = 60000 },
            schema = { currentPassword = { type = 'string', max = 200 }, newPassword = { type = 'string', max = 200 } },
        }, function(src, session, p)
            local res = A.changePassword(session.accountId, p.currentPassword, p.newPassword)
            if LCore.Logs then LCore.Logs.add('account:passwordChange', src, { ok = res.ok, error = not res.ok and res.error or nil }) end
            return res
        end)

        LCore.Hooks.on('session:closing', function(src, session)
            A.endSession(src, session)
        end, 90)
    end,
})
