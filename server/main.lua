FW = FW or nil

local cooldowns = {}
local busy = {}
local busyOwners = {}
local databaseReady = false
local appearanceBuckets = {}
local appearanceAllowed = {}
local appearanceSaves = {}
local qboxOperations = {}
local connectionGenerations = {}
local disconnectedOwners = {}
local quarantinedSources = {}

MySQL.ready(function()
    local ok, err = pcall(function()
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS `jrmy_characters` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `owner` VARCHAR(64) NOT NULL,
            `charkey` VARCHAR(64) NOT NULL,
            `slot` TINYINT NOT NULL,
            `firstname` VARCHAR(24) DEFAULT NULL,
            `lastname` VARCHAR(24) DEFAULT NULL,
            `dob` VARCHAR(16) DEFAULT NULL,
            `gender` TINYINT DEFAULT 0,
            `nationality` VARCHAR(48) DEFAULT NULL,
            `vibe` VARCHAR(16) DEFAULT 'rose-hot',
            `emblem` VARCHAR(16) DEFAULT 'flower',
            `appearance` LONGTEXT DEFAULT NULL,
            `playtime` INT UNSIGNED NOT NULL DEFAULT 0,
            `last_seen` TIMESTAMP NULL DEFAULT NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `owner_slot` (`owner`,`slot`),
            UNIQUE KEY `owner_charkey` (`owner`,`charkey`),
            KEY `charkey` (`charkey`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
        MySQL.query.await([[CREATE TABLE IF NOT EXISTS `jrmy_multichar_slots` (
            `owner` VARCHAR(64) NOT NULL,
            `slots` TINYINT NOT NULL,
            PRIMARY KEY (`owner`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])

        local ownerCharacterIndexes = MySQL.query.await([[
            SELECT INDEX_NAME AS index_name, NON_UNIQUE AS non_unique,
                   GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX SEPARATOR ',') AS columns_list
            FROM INFORMATION_SCHEMA.STATISTICS
            WHERE TABLE_SCHEMA = DATABASE()
              AND TABLE_NAME = 'jrmy_characters'
            GROUP BY INDEX_NAME, NON_UNIQUE
        ]]) or {}
        local hasOwnerCharacterIndex = false
        local namedOwnerCharacterIndex
        for _, index in ipairs(ownerCharacterIndexes) do
            local valid = tonumber(index.non_unique) == 0
                and index.columns_list == 'owner,charkey'
            if valid then hasOwnerCharacterIndex = true end
            if index.index_name == 'owner_charkey' then
                namedOwnerCharacterIndex = index
            end
        end
        if namedOwnerCharacterIndex
            and (tonumber(namedOwnerCharacterIndex.non_unique) ~= 0
                or namedOwnerCharacterIndex.columns_list ~= 'owner,charkey') then
            MySQL.query.await('ALTER TABLE `jrmy_characters` DROP INDEX `owner_charkey`')
        end
        if not hasOwnerCharacterIndex then
            MySQL.query.await([[
                DELETE newer
                FROM `jrmy_characters` newer
                INNER JOIN `jrmy_characters` older
                    ON older.owner = newer.owner
                   AND older.charkey = newer.charkey
                   AND older.id < newer.id
            ]])
            MySQL.query.await('ALTER TABLE `jrmy_characters` ADD UNIQUE KEY `owner_charkey` (`owner`, `charkey`)')
        end
    end)
    if not ok then
        print(('[jrmy_multichar] database initialization failed: %s'):format(err))
        return
    end
    databaseReady = true
    _G.jrmyDatabaseReady = true
end)

local function awaitReady(needsFramework)
    local elapsed = 0
    Bridge.wait(10000)
    while not databaseReady and elapsed < 10000 do
        Wait(100)
        elapsed = elapsed + 100
    end
    if not databaseReady or Bridge.name == 'standalone' then return false end
    if needsFramework and Bridge.name ~= 'qbox' then
        elapsed = 0
        while not FW and elapsed < 10000 do
            Wait(100)
            elapsed = elapsed + 100
        end
        if not FW then return false end
    end
    return true
end

local function playerLicenses(src)
    local licenseId, license2Id
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        if id:sub(1, 8) == 'license:' then
            licenseId = id
        elseif id:sub(1, 9) == 'license2:' then
            license2Id = id
        end
    end
    return licenseId or license2Id, licenseId, license2Id
end

local function license(src)
    local canonical = playerLicenses(src)
    return canonical
end
_G.jrmyLicense = license

local function connectionCurrent(src, generation, owner)
    if (connectionGenerations[src] or 0) ~= generation or not GetPlayerName(src) then return false end
    return not owner or license(src) == owner
end

local function runExclusive(src, kind, fn)
    local owner = license(src)
    if busy[src] or quarantinedSources[src] or (owner and (busyOwners[owner] or disconnectedOwners[owner])) then return false, nil, 'busy' end
    local lock = {
        kind = kind,
        generation = connectionGenerations[src] or 0,
        owner = owner,
    }
    busy[src] = lock
    if owner then busyOwners[owner] = lock end
    local function current()
        return busy[src] == lock
            and (not lock.owner or busyOwners[lock.owner] == lock)
            and connectionCurrent(src, lock.generation, lock.owner)
    end
    local result
    local ok, err = xpcall(function() result = fn(current, lock.owner, lock.generation) end, debug.traceback)
    local recipientValid = current()
    if busy[src] == lock then busy[src] = nil end
    if lock.owner and busyOwners[lock.owner] == lock then busyOwners[lock.owner] = nil end
    if lock.owner and disconnectedOwners[lock.owner] == lock then disconnectedOwners[lock.owner] = nil end
    if quarantinedSources[src] == lock then quarantinedSources[src] = nil end
    if not ok then
        print(('[jrmy_multichar] %s operation failed for %s: %s'):format(kind, src, err))
        return false, nil, err, recipientValid
    end
    return true, result, nil, recipientValid
end

local function hasActiveSession(src)
    if _G.jrmyActive and _G.jrmyActive[src] then return true end
    if Bridge.name == 'qbox' and GetResourceState('qbx_core') == 'started' then
        local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
        if ok and player then return true end
    end
    if FW and FW.isLoaded then
        local ok, loaded = pcall(FW.isLoaded, src)
        if ok and loaded == true then return true end
    end
    return false
end

local function frameworkOperationBusy(src)
    if not FW or not FW.isBusy then return false end
    local ok, pending = pcall(FW.isBusy, src)
    return ok and pending == true
end

local function maxSlots(src, expectedOwner)
    for i = #Config.SlotTiers, 1, -1 do
        local n = Config.SlotTiers[i]
        if IsPlayerAceAllowed(src, 'jrmy_multichar.slots.' .. n) then
            return math.min(n, Config.MaxSlots)
        end
    end
    local owner = expectedOwner or license(src)
    if owner then
        local ok, row = pcall(MySQL.single.await,
            'SELECT slots FROM jrmy_multichar_slots WHERE owner = ?', { owner })
        if ok and row and row.slots then
            return math.max(1, math.min(tonumber(row.slots) or Config.DefaultSlots, Config.MaxSlots))
        end
        if not ok then
            print(('[jrmy_multichar] slot lookup failed: %s'):format(tostring(row)))
        end
    end
    return math.max(1, math.min(tonumber(Config.DefaultSlots) or 1, Config.MaxSlots))
end

local function cool(src, kind)
    local now = GetGameTimer()
    cooldowns[src] = cooldowns[src] or {}
    local wait = Config.Cooldowns[kind] or 250
    if cooldowns[src][kind] and now - cooldowns[src][kind] < wait then return false end
    cooldowns[src][kind] = now
    return true
end

local function safeStr(s, max)
    s = Util.trim(s or '')
    s = s:gsub('[<>&"\'/`{}%c]', '')
    max = max or 48
    local length = utf8.len(s)
    if not length then return '' end
    if length > max then
        local stop = utf8.offset(s, max + 1)
        s = s:sub(1, (stop or (#s + 1)) - 1)
    end
    return s
end

local function decodeTable(value)
    if type(value) == 'table' then return value end
    if type(value) ~= 'string' or value == '' then return {} end
    local ok, decoded = pcall(json.decode, value)
    return ok and type(decoded) == 'table' and decoded or {}
end

local function defaultVibe()
    return type(Config.Vibes) == 'table' and Config.Vibes[1] or 'rose-hot'
end

local function defaultEmblem()
    return type(Config.Emblems) == 'table' and Config.Emblems[1] or 'flower'
end

local function activeCharacterKey(src)
    if Bridge.name == 'qbox' and GetResourceState('qbx_core') == 'started' then
        local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
        local key = ok and player and player.PlayerData and player.PlayerData.citizenid
        return type(key) == 'string' and key ~= '' and key or nil
    end
    if FW and FW.activeKey then
        local ok, key = pcall(FW.activeKey, src)
        return ok and type(key) == 'string' and key ~= '' and key or nil
    end
    return nil
end

local function invalidateSessionOperation(src)
    connectionGenerations[src] = (connectionGenerations[src] or 0) + 1
    local lock = busy[src]
    if not lock then return end
    quarantinedSources[src] = lock
    if lock.owner then
        disconnectedOwners[lock.owner] = lock
    end
    if busy[src] == lock then busy[src] = nil end
    if lock.owner and busyOwners[lock.owner] == lock then busyOwners[lock.owner] = nil end
end

AddEventHandler('playerConnecting', function(_, _, deferrals)
    local tempSource = tonumber(source)
    if not tempSource or (not quarantinedSources[tempSource] and not frameworkOperationBusy(tempSource)) then return end
    deferrals.defer()
    Wait(0)
    local deadline = GetGameTimer() + math.max(15000, tonumber(Config.OperationTimeout) or 60000)
    while (quarantinedSources[tempSource] or frameworkOperationBusy(tempSource)) and GetGameTimer() < deadline do
        deferrals.update(Bridge.T('session_closing'))
        Wait(250)
    end
    Wait(0)
    if quarantinedSources[tempSource] or frameworkOperationBusy(tempSource) then
        deferrals.done(Bridge.T('session_retry'))
    else
        deferrals.done()
    end
end)

AddEventHandler('playerJoining', function()
    local src = tonumber(source)
    if src and (quarantinedSources[src] or frameworkOperationBusy(src)) then
        DropPlayer(src, Bridge.T('session_retry'))
    end
end)

local function allowAppearanceSave(src, owner, charkey, slot)
    appearanceSaves[src] = {
        owner = owner,
        charkey = charkey,
        slot = slot,
        deadline = GetGameTimer() + math.max(60000, tonumber(Config.AppearanceSaveTimeout) or 3600000),
    }
end

local function persistCharacterMetadata(owner, charkey, slot, data, resetFresh, isCurrent)
    if type(owner) ~= 'string' or owner == '' or type(charkey) ~= 'string' or charkey == ''
        or #charkey > 64 or not Util.isIntInRange(slot, 1, Config.MaxSlots) then
        return nil, 'invalid metadata identity'
    end

    data = type(data) == 'table' and data or {}
    local queries = {
        {
            query = 'DELETE FROM jrmy_characters WHERE owner = ? AND slot = ? AND charkey <> ?',
            values = { owner, slot, charkey },
        },
    }
    if resetFresh then
        queries[#queries + 1] = {
            query = [[
                INSERT INTO jrmy_characters
                    (owner, charkey, slot, firstname, lastname, dob, gender, nationality, vibe, emblem)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON DUPLICATE KEY UPDATE
                    slot=VALUES(slot), firstname=VALUES(firstname), lastname=VALUES(lastname),
                    dob=VALUES(dob), gender=VALUES(gender), nationality=VALUES(nationality),
                    vibe=VALUES(vibe), emblem=VALUES(emblem), appearance=NULL,
                    playtime=0, last_seen=NULL, created_at=CURRENT_TIMESTAMP
            ]],
            values = {
                owner, charkey, slot, data.firstname, data.lastname, data.dob,
                data.gender or 0, data.nationality, data.vibe or defaultVibe(), data.emblem or defaultEmblem(),
            },
        }
    else
        queries[#queries + 1] = {
            query = [[
                INSERT INTO jrmy_characters
                    (owner, charkey, slot, firstname, lastname, dob, gender, nationality)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON DUPLICATE KEY UPDATE
                    slot=VALUES(slot), firstname=VALUES(firstname), lastname=VALUES(lastname),
                    dob=VALUES(dob), gender=VALUES(gender), nationality=VALUES(nationality)
            ]],
            values = {
                owner, charkey, slot, data.firstname, data.lastname, data.dob,
                data.gender or 0, data.nationality,
            },
        }
    end

    local lastError = 'metadata transaction rejected'
    for attempt = 1, 3 do
        if isCurrent and not isCurrent() then return nil, 'stale connection' end
        local transactionOk, committed = pcall(MySQL.transaction.await, queries)
        if transactionOk and committed == true then
            local verifyOk, row = pcall(MySQL.single.await, [[
                SELECT slot, charkey, vibe, emblem, playtime,
                       UNIX_TIMESTAMP(last_seen) AS last_seen,
                       firstname, lastname, dob, gender, nationality
                FROM jrmy_characters
                WHERE owner = ? AND charkey = ? AND slot = ?
                LIMIT 1
            ]], { owner, charkey, slot })
            if verifyOk and row then
                row.slot = tonumber(row.slot)
                return row
            end
            lastError = verifyOk and 'metadata verification returned no row' or tostring(row)
        else
            lastError = transactionOk and 'metadata transaction rejected' or tostring(committed)
        end
        if attempt < 3 then Wait(attempt * 100) end
    end
    return nil, lastError
end

local function notify(src, key, request, operation)
    TriggerClientEvent('jrmy_multichar:toast', src, Bridge.T(key), key, request, operation)
end

local function restoreAppearanceBucket(src, expected)
    local state = appearanceBuckets[src]
    if not state or (expected and state ~= expected) then return end
    appearanceBuckets[src] = nil
    if GetPlayerName(src) then SetPlayerRoutingBucket(src, state.previous or 0) end
end

RegisterNetEvent('jrmy_multichar:appearanceBucket', function(enabled)
    local src = source
    if Bridge.name ~= 'esx' then return end
    if enabled == true then
        local deadline = appearanceAllowed[src]
        appearanceAllowed[src] = nil
        if not deadline or GetGameTimer() > deadline then return end
        local bucket = 10000 + src
        local state = { bucket = bucket, previous = GetPlayerRoutingBucket(src) }
        appearanceBuckets[src] = state
        SetPlayerRoutingBucket(src, bucket)
        CreateThread(function()
            Wait(math.max(60000, tonumber(Config.AppearanceSaveTimeout) or 3600000))
            restoreAppearanceBucket(src, state)
        end)
    else
        restoreAppearanceBucket(src)
    end
end)

local function buildRoster(src, expectedOwner, isCurrent)
    local owner = expectedOwner or license(src)
    if not owner or not FW then return nil, 'no_framework' end
    if isCurrent and not isCurrent() then return nil, 'stale_connection' end
    local listOk, fwChars = pcall(FW.list, src, owner)
    if not listOk or type(fwChars) ~= 'table' then
        if not listOk then
            print(('[jrmy_multichar] framework roster query failed: %s'):format(tostring(fwChars)))
        end
        return nil, 'db_error'
    end
    if isCurrent and not isCurrent() then return nil, 'stale_connection' end
    local metaOk, metaRows = pcall(MySQL.query.await,
        'SELECT slot, charkey, vibe, emblem, playtime, UNIX_TIMESTAMP(last_seen) AS last_seen, firstname, lastname, dob, gender, nationality FROM jrmy_characters WHERE owner = ?',
        { owner })
    if not metaOk or type(metaRows) ~= 'table' then
        if not metaOk then print(('[jrmy_multichar] metadata roster query failed: %s'):format(tostring(metaRows))) end
        return nil, 'db_error'
    end
    if isCurrent and not isCurrent() then return nil, 'stale_connection' end
    local byKey, used, frameworkKeys = {}, {}, {}
    for _, fc in ipairs(fwChars) do frameworkKeys[fc.charkey] = true end
    for _, m in ipairs(metaRows) do
        if frameworkKeys[m.charkey] and Util.isIntInRange(tonumber(m.slot), 1, Config.MaxSlots) then
            m.slot = tonumber(m.slot)
            byKey[m.charkey] = m
            used[m.slot] = true
        end
    end
    local function freeSlot()
        for s = 1, Config.MaxSlots do
            if not used[s] then used[s] = true return s end
        end
        return nil
    end
    local out = {}
    for _, fc in ipairs(fwChars) do
        local m = byKey[fc.charkey]
        local preferred = tonumber(fc.slot)
        local slot = m and m.slot or nil
        if not slot and Util.isIntInRange(preferred, 1, Config.MaxSlots) and not used[preferred] then
            slot = preferred
            used[slot] = true
        end
        slot = slot or freeSlot()
        if slot then
            if not m then
                local persisted, persistError = persistCharacterMetadata(owner, fc.charkey, slot, {
                    firstname = fc.firstname,
                    lastname = fc.lastname,
                    gender = fc.gender or 0,
                    dob = fc.dob,
                    nationality = fc.nationality,
                }, false, isCurrent)
                if not persisted then
                    if persistError ~= 'stale connection' then
                        print(('[jrmy_multichar] metadata reconciliation failed for %s: %s')
                            :format(fc.charkey, tostring(persistError)))
                    end
                    return nil, persistError == 'stale connection' and 'stale_connection' or 'db_error'
                end
                m = persisted
            end
            out[#out + 1] = {
                slot = slot, key = fc.charkey,
                firstname = fc.firstname or m.firstname, lastname = fc.lastname or m.lastname,
                job = fc.job, cash = fc.cash, bank = fc.bank,
                dob = fc.dob or m.dob, gender = fc.gender or m.gender, nationality = fc.nationality or m.nationality,
                vibe = Util.inList(Config.Vibes, m.vibe) and m.vibe or defaultVibe(),
                emblem = Util.inList(Config.Emblems, m.emblem) and m.emblem or defaultEmblem(),
                model = fc.model, playtime = m.playtime, last_seen = m.last_seen,
                position = fc.position,
                disabled = fc.disabled == true,
            }
        end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end

local function resolveChar(src, slot, expectedOwner, isCurrent)
    local ok, roster, err = pcall(buildRoster, src, expectedOwner, isCurrent)
    if not ok then
        print(('[jrmy_multichar] failed to resolve character for %s: %s'):format(src, roster))
        return nil, 'db_error'
    end
    if not roster then return nil, err or 'db_error' end
    for _, c in ipairs(roster) do
        if c.slot == slot then return c, nil, roster end
    end
    return nil, nil, roster
end
_G.jrmyResolveChar = resolveChar

local function sendRoster(src, request, operation, expectedGeneration, expectedOwner, fetchGeneration)
    local generation = expectedGeneration or (connectionGenerations[src] or 0)
    local owner = expectedOwner or license(src)
    if not awaitReady(true) then
        if connectionCurrent(src, generation, owner) then
            TriggerClientEvent('jrmy_multichar:error', src,
                Bridge.name == 'standalone' and 'no_framework' or 'db_error', request, operation, fetchGeneration)
        end
        return
    end
    if hasActiveSession(src) then return end
    local function current() return connectionCurrent(src, generation, owner) end
    local ok, roster, err = pcall(buildRoster, src, owner, current)
    if not ok then
        print(('[jrmy_multichar] failed to build roster for %s: %s'):format(src, roster))
        roster, err = nil, 'db_error'
    end
    if not roster then
        if connectionCurrent(src, generation, owner) then
            TriggerClientEvent('jrmy_multichar:error', src, err or 'db_error', request, operation, fetchGeneration)
        end
        return
    end
    if not connectionCurrent(src, generation, owner) then return end
    local slots = maxSlots(src, owner)
    if not connectionCurrent(src, generation, owner) then return end
    TriggerClientEvent('jrmy_multichar:roster', src, {
        characters = roster,
        slots = slots,
        hardMax = Config.MaxSlots,
        request = type(request) == 'number' and request or nil,
        operation = type(operation) == 'number' and operation or nil,
        fetch = type(fetchGeneration) == 'number' and fetchGeneration or nil,
    })
end

RegisterNetEvent('jrmy_multichar:fetch', function(request, operation, fetchGeneration)
    local src = source
    if not cool(src, 'fetch') then return end
    sendRoster(src, request, operation, nil, nil, fetchGeneration)
end)

RegisterNetEvent('jrmy_multichar:select', function(slot, request, operation)
    local src = source
    if not Util.isIntInRange(slot, 1, Config.MaxSlots) or not cool(src, 'select') then
        notify(src, 'invalid_request', request, operation)
        return
    end
    local ran, _, reason, recipientValid = runExclusive(src, 'select', function(isCurrent, owner)
        if not owner or not isCurrent() then return end
        if not awaitReady(true) then
            if isCurrent() then TriggerClientEvent('jrmy_multichar:error', src, 'no_framework', request, operation) end
            return
        end
        if not isCurrent() then return end
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local c, resolveError = resolveChar(src, slot, owner, isCurrent)
        if not isCurrent() then return end
        if resolveError then TriggerClientEvent('jrmy_multichar:error', src, resolveError, request, operation) return end
        if not c then notify(src, 'char_not_found', request, operation) return end
        if c.disabled then notify(src, 'character_disabled', request, operation) return end
        _G.jrmyActive = _G.jrmyActive or {}
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local ok, loaded = pcall(FW.load, src, c.key, isCurrent)
        if not isCurrent() then return end
        if not ok or loaded ~= true then
            if not ok then print(('[jrmy_multichar] character load failed: %s'):format(loaded)) end
            TriggerClientEvent('jrmy_multichar:error', src, 'db_error', request, operation)
            return
        end
        MySQL.update('UPDATE jrmy_characters SET last_seen = CURRENT_TIMESTAMP WHERE owner = ? AND slot = ?', { owner, slot })
        _G.jrmyActive[src] = slot
        TriggerClientEvent('jrmy_multichar:selected', src, {
            slot = slot, key = c.key, request = request, operation = operation,
        })
    end)
    if not ran and recipientValid ~= false then
        TriggerClientEvent('jrmy_multichar:error', src, reason == 'busy' and 'invalid_request' or 'db_error', request, operation)
    end
end)

RegisterNetEvent('jrmy_multichar:create', function(payload, request, operation)
    local src = source
    if type(payload) ~= 'table' or not cool(src, 'create') then
        notify(src, 'invalid_request', request, operation)
        return
    end
    local ran, _, reason, recipientValid = runExclusive(src, 'create', function(isCurrent, owner)
        if not owner or not isCurrent() then return end
        if not awaitReady(true) then
            if isCurrent() then TriggerClientEvent('jrmy_multichar:error', src, 'no_framework', request, operation) end
            return
        end
        if not isCurrent() then return end
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local slot = payload.slot
        local entitledSlots = maxSlots(src, owner)
        if not Util.isIntInRange(slot, 1, entitledSlots) then notify(src, 'slots_full', request, operation) return end
        local first = Util.cleanName(payload.firstname, Config.Create.minNameLength, Config.Create.maxNameLength)
        local last = Util.cleanName(payload.lastname, Config.Create.minNameLength, Config.Create.maxNameLength)
        if not first or not last then notify(src, 'name_invalid', request, operation) return end
        local occupied, resolveError, currentRoster = resolveChar(src, slot, owner, isCurrent)
        if not isCurrent() then return end
        if resolveError then TriggerClientEvent('jrmy_multichar:error', src, resolveError, request, operation) return end
        if #currentRoster >= entitledSlots then notify(src, 'slots_full', request, operation) return end
        if occupied then notify(src, 'invalid_request', request, operation) return end
        if payload.gender ~= 0 and payload.gender ~= 1 then notify(src, 'invalid_request', request, operation) return end
        local gender = payload.gender
        local dob = safeStr(payload.dob, 16)
        local nat = Util.cleanText(payload.nationality, 48) or ''
        if Config.Create.askDateOfBirth and dob == '' then notify(src, 'invalid_request', request, operation) return end
        if Config.Create.askNationality and nat == '' then notify(src, 'invalid_request', request, operation) return end
        if dob == '' then dob = safeStr(Config.Create.defaultDateOfBirth, 16) end
        if nat == '' then nat = Util.cleanText(Config.Create.defaultNationality, 48) or '' end
        if not Util.isDate(dob) then notify(src, 'invalid_request', request, operation) return end
        local vibe = Util.inList(Config.Vibes, payload.vibe) and payload.vibe or defaultVibe()
        local emblem = Util.inList(Config.Emblems, payload.emblem) and payload.emblem or defaultEmblem()
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local ok, charkey = pcall(FW.create, src, slot, {
            firstname = first, lastname = last, gender = gender, dob = dob, nationality = nat,
            height = Config.Create.defaultHeight,
        }, isCurrent)
        if not isCurrent() then return end
        if not ok or not charkey then
            if not ok then print(('[jrmy_multichar] character creation failed: %s'):format(charkey)) end
            TriggerClientEvent('jrmy_multichar:error', src, 'db_error', request, operation)
            return
        end
        local metadata, metadataError = persistCharacterMetadata(owner, charkey, slot, {
            firstname = first,
            lastname = last,
            dob = dob,
            gender = gender,
            nationality = nat,
            vibe = vibe,
            emblem = emblem,
        }, true, isCurrent)
        if not metadata then
            print(('[jrmy_multichar] metadata save failed for %s: %s'):format(charkey, tostring(metadataError)))
        end
        if not isCurrent() then return end
        _G.jrmyActive = _G.jrmyActive or {}
        _G.jrmyActive[src] = slot
        allowAppearanceSave(src, owner, charkey, slot)
        if Bridge.name == 'esx' then appearanceAllowed[src] = GetGameTimer() + 60000 end
        TriggerClientEvent('jrmy_multichar:created', src, {
            slot = slot, key = charkey, gender = gender, vibe = vibe,
            request = request, operation = operation,
        })
    end)
    if not ran and recipientValid ~= false then
        TriggerClientEvent('jrmy_multichar:error', src, reason == 'busy' and 'invalid_request' or 'db_error', request, operation)
    end
end)

RegisterNetEvent('jrmy_multichar:saveAppearance', function(slot, envelope)
    local src = source
    local owner = license(src)
    local generation = connectionGenerations[src] or 0
    local pending = appearanceSaves[src]
    if not databaseReady or not owner or not cool(src, 'saveAppearance')
        or not Util.isIntInRange(slot, 1, Config.MaxSlots) or type(envelope) ~= 'table'
        or type(envelope.data) ~= 'table' or type(envelope.system) ~= 'string'
        or #envelope.system < 1 or #envelope.system > 48
        or not pending or pending.owner ~= owner or pending.slot ~= slot
        or GetGameTimer() > pending.deadline or activeCharacterKey(src) ~= pending.charkey then
        return
    end
    local encodedOk, encoded = pcall(json.encode, envelope)
    local maxSize = math.max(1024, tonumber(Config.MaxAppearanceSize) or 65536)
    if not encodedOk or type(encoded) ~= 'string' or #encoded > maxSize
        or not connectionCurrent(src, generation, owner) then
        return
    end
    local ok, changed = pcall(MySQL.update.await,
        'UPDATE jrmy_characters SET appearance = ? WHERE owner = ? AND charkey = ? AND slot = ?',
        { encoded, owner, pending.charkey, slot })
    local affected = tonumber(changed)
    if ok and affected and affected > 0 and connectionCurrent(src, generation, owner) then
        appearanceSaves[src] = nil
        restoreAppearanceBucket(src)
    elseif not ok then
        print(('[jrmy_multichar] appearance save failed: %s'):format(tostring(changed)))
    end
end)

RegisterNetEvent('jrmy_multichar:getAppearance', function(slot, request)
    local src = source
    local owner = license(src)
    local generation = connectionGenerations[src] or 0
    local function current() return connectionCurrent(src, generation, owner) end
    if not owner or not cool(src, 'preview') or not Util.isIntInRange(slot, 1, Config.MaxSlots)
        or not awaitReady(true) or not current() or hasActiveSession(src) then
        return
    end
    local c, resolveError = resolveChar(src, slot, owner, current)
    if resolveError or not c or not current() then return end
    local model, data
    if GetResourceState('bl_appearance') == 'started' then
        local ok, appearance = pcall(function()
            return exports.bl_appearance:GetPlayerAppearance(c.key)
        end)
        if ok and type(appearance) == 'table' and next(appearance) then
            data = appearance
            model = appearance.model
        end
    end
    if FW and FW.getSkin then
        local ok, m, d = pcall(FW.getSkin, c.key)
        if ok then model, data = model or m, data or d end
    end
    if not current() then return end
    if not data then
        local rowOk, row = pcall(MySQL.single.await,
            'SELECT appearance FROM jrmy_characters WHERE owner = ? AND charkey = ? AND slot = ?',
            { owner, c.key, slot })
        if rowOk and row and row.appearance then
            local ok, dec = pcall(json.decode, row.appearance)
            if ok and type(dec) == 'table' then
                data = dec.data or dec
                model = model or dec.model
            end
        end
    end
    if not current() then return end
    model = model or c.model
    TriggerClientEvent('jrmy_multichar:appearance', src, {
        slot = slot,
        key = c.key,
        request = type(request) == 'number' and request or nil,
        model = model,
        envelope = data and { data = data } or nil,
    })
end)

lib.callback.register('jrmy_multichar:cb:appearance', function(src, charkey)
    local owner = license(src)
    local generation = connectionGenerations[src] or 0
    if not owner or type(charkey) ~= 'string' or charkey == '' or #charkey > 64
        or not cool(src, 'appearance') or not awaitReady(false) then
        return nil
    end
    local active = activeCharacterKey(src)
    if active and active ~= charkey then return nil end
    local ok, row = pcall(MySQL.single.await,
        'SELECT appearance FROM jrmy_characters WHERE owner = ? AND charkey = ?', { owner, charkey })
    if not connectionCurrent(src, generation, owner) then return nil end
    if ok and row and row.appearance then
        local ok, dec = pcall(json.decode, row.appearance)
        if ok and type(dec) == 'table' then return dec end
    end
    return nil
end)

lib.callback.register('jrmy_multichar:cb:qboxCurrentKey', function(src)
    if Bridge.name ~= 'qbox' or GetResourceState('qbx_core') ~= 'started' then return nil end
    local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    if not ok or not player or not player.PlayerData then return nil end
    local citizenid = player.PlayerData.citizenid
    return type(citizenid) == 'string' and citizenid or nil
end)

local function qboxOwnsCharacter(src, citizenid, expectedOwner)
    local owner, licenseId, license2Id = playerLicenses(src)
    if expectedOwner and owner ~= expectedOwner then return false, true end
    local primary = license2Id or licenseId
    local secondary = licenseId or license2Id
    if not primary then primary = secondary end
    if not secondary then secondary = primary end
    if not primary or type(citizenid) ~= 'string' or citizenid == '' or #citizenid > 64 then
        return false, true
    end
    local ok, exists = pcall(MySQL.scalar.await,
        'SELECT 1 FROM players WHERE citizenid = ? AND license IN (?, ?) LIMIT 1',
        { citizenid, primary, secondary })
    if not ok then
        print(('[jrmy_multichar] Qbox character ownership lookup failed: %s'):format(tostring(exists)))
        return false, false
    end
    return exists ~= nil, true
end

local function qboxOwnedCharacters(src, expectedOwner)
    local owner, licenseId, license2Id = playerLicenses(src)
    if expectedOwner and owner ~= expectedOwner then return nil end
    local primary = license2Id or licenseId
    local secondary = licenseId or license2Id
    if not primary then return nil end
    secondary = secondary or primary
    local ok, rows = pcall(MySQL.query.await,
        'SELECT citizenid, charinfo FROM players WHERE license IN (?, ?)',
        { primary, secondary })
    if not ok or type(rows) ~= 'table' then
        print(('[jrmy_multichar] Qbox character ownership lookup failed: %s'):format(tostring(rows)))
        return nil
    end
    local byKey = {}
    for _, row in ipairs(rows or {}) do
        if type(row.citizenid) == 'string' and row.citizenid ~= '' and #row.citizenid <= 64 then
            row.charinfo = decodeTable(row.charinfo)
            byKey[row.citizenid] = row
        end
    end
    return byKey
end

lib.callback.register('jrmy_multichar:cb:qboxPrepareLoad', function(src, citizenid)
    if Bridge.name ~= 'qbox' or type(citizenid) ~= 'string' or citizenid == ''
        or #citizenid > 64 or not cool(src, 'select') then
        return nil
    end
    local owner = license(src)
    if not owner or hasActiveSession(src) then return nil end
    local owned, lookupOk = qboxOwnsCharacter(src, citizenid, owner)
    if not lookupOk or not owned or owner ~= license(src) or hasActiveSession(src) then return nil end
    local token = ('load:%d:%d:%d'):format(src, GetGameTimer(), math.random(100000, 999999))
    qboxOperations[src] = {
        kind = 'load', token = token, owner = owner, citizenid = citizenid,
        deadline = GetGameTimer() + 60000,
    }
    return token
end)

lib.callback.register('jrmy_multichar:cb:qboxCompleteLoad', function(src, citizenid, token)
    local pending = qboxOperations[src]
    qboxOperations[src] = nil
    if Bridge.name ~= 'qbox' or not pending or pending.kind ~= 'load'
        or pending.token ~= token or pending.citizenid ~= citizenid
        or GetGameTimer() > pending.deadline or pending.owner ~= license(src) then
        return false
    end
    local playerOk, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    local playerData = playerOk and player and player.PlayerData
    return playerData and playerData.citizenid == citizenid or false
end)

lib.callback.register('jrmy_multichar:cb:qboxPrepareCreate', function(src, slot)
    if Bridge.name ~= 'qbox' or not Util.isIntInRange(slot, 1, Config.MaxSlots)
        or not cool(src, 'create') then
        return nil
    end
    local ran, token = runExclusive(src, 'qbox_prepare_create', function(isCurrent, owner)
        if not owner or not isCurrent() then return nil end
        if not awaitReady(false) or hasActiveSession(src) then return nil end
        if not isCurrent() then return nil end
        local entitledSlots = maxSlots(src, owner)
        if slot > entitledSlots then return nil end
        local owned = qboxOwnedCharacters(src, owner)
        if not isCurrent() then return nil end
        if not owner or not owned then return nil end
        local ownedCount = 0
        for _ in pairs(owned) do ownedCount = ownedCount + 1 end
        if ownedCount >= entitledSlots then return nil end
        local occupiedOk, occupied = pcall(MySQL.single.await,
            'SELECT charkey FROM jrmy_characters WHERE owner = ? AND slot = ? LIMIT 1',
            { owner, slot })
        if not occupiedOk then return nil end
        if not isCurrent() then return nil end
        if occupied and owned[occupied.charkey] then return nil end
        if hasActiveSession(src) then return nil end
        local known = {}
        for key in pairs(owned) do known[key] = true end
        local createToken = ('%d:%d:%d'):format(src, GetGameTimer(), math.random(100000, 999999))
        qboxOperations[src] = {
            kind = 'create', owner = owner,
            token = createToken,
            slot = slot,
            known = known,
            deadline = GetGameTimer() + 60000,
        }
        return createToken
    end)
    return ran and token or nil
end)

lib.callback.register('jrmy_multichar:cb:qboxCompleteCreate', function(src, token, citizenid)
    local pending = qboxOperations[src]
    if Bridge.name ~= 'qbox' or type(citizenid) ~= 'string' or citizenid == ''
        or not pending or pending.kind ~= 'create'
        or pending.token ~= token or GetGameTimer() > pending.deadline
        or pending.owner ~= license(src) or pending.known[citizenid] then
        return false
    end
    qboxOperations[src] = nil
    local playerOk, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    local playerData = playerOk and player and player.PlayerData
    if not playerData or playerData.citizenid ~= citizenid then return false end
    pending.citizenid = citizenid
    pending.kind = 'created'
    pending.deadline = GetGameTimer() + math.max(60000, tonumber(Config.AppearanceSaveTimeout) or 3600000)
    qboxOperations[src] = pending
    return true
end)

lib.callback.register('jrmy_multichar:cb:qboxDelete', function(src, citizenid)
    if Bridge.name ~= 'qbox' or not Config.AllowDelete or not cool(src, 'delete') then return false end
    local ran, deleted = runExclusive(src, 'qbox_delete', function(isCurrent, owner)
        qboxOperations[src] = nil
        if not owner or not isCurrent() then return false end
        if not awaitReady(false) or hasActiveSession(src) then return false end
        if not isCurrent() then return false end
        local owned, lookupOk = qboxOwnsCharacter(src, citizenid, owner)
        if not lookupOk or not owned then return false end
        if not isCurrent() then return false end
        if hasActiveSession(src) then return false end
        local ok, result = pcall(function() return exports.qbx_core:DeleteCharacter(citizenid) end)
        if not ok or result == false then
            print(('[jrmy_multichar] Qbox character deletion failed: %s'):format(tostring(result)))
            return false
        end

        local timeout = math.max(1000, tonumber(Config.DeleteConfirmationTimeout) or 35000)
        local deadline = GetGameTimer() + timeout
        repeat
            local existsOk, exists = pcall(MySQL.scalar.await,
                'SELECT 1 FROM players WHERE citizenid = ? LIMIT 1', { citizenid })
            if not existsOk then return false end
            if not exists then
                if owner then
                    local metaOk, metaErr = pcall(MySQL.update.await,
                        'DELETE FROM jrmy_characters WHERE owner = ? AND charkey = ?', { owner, citizenid })
                    if not metaOk then
                        print(('[jrmy_multichar] Qbox metadata cleanup failed after deleting %s: %s'):format(citizenid, metaErr))
                    end
                end
                return isCurrent()
            end
            Wait(100)
        until GetGameTimer() >= deadline
        return false
    end)
    return ran and deleted == true
end)

RegisterNetEvent('jrmy_multichar:delete', function(slot, request, operation)
    local src = source
    if not Config.AllowDelete then notify(src, 'invalid_request', request, operation) return end
    if not Util.isIntInRange(slot, 1, Config.MaxSlots) or not cool(src, 'delete') then
        notify(src, 'invalid_request', request, operation)
        return
    end
    local ran, _, reason, recipientValid = runExclusive(src, 'delete', function(isCurrent, owner, generation)
        if not owner or not isCurrent() then return end
        if not awaitReady(true) then
            if isCurrent() then TriggerClientEvent('jrmy_multichar:error', src, 'no_framework', request, operation) end
            return
        end
        if not isCurrent() then return end
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local c, resolveError = resolveChar(src, slot, owner, isCurrent)
        if not isCurrent() then return end
        if resolveError then TriggerClientEvent('jrmy_multichar:error', src, resolveError, request, operation) return end
        if not c then notify(src, 'char_not_found', request, operation) return end
        if c.disabled then notify(src, 'character_disabled', request, operation) return end
        if hasActiveSession(src) or frameworkOperationBusy(src) then notify(src, 'invalid_request', request, operation) return end
        local ok, deleted = pcall(FW.delete, src, c.key)
        if not ok or deleted ~= true then
            if not ok then print(('[jrmy_multichar] character deletion failed: %s'):format(deleted)) end
            if isCurrent() then TriggerClientEvent('jrmy_multichar:error', src, 'db_error', request, operation) end
            return
        end
        local metaOk, metaErr = pcall(MySQL.update.await,
            'DELETE FROM jrmy_characters WHERE owner = ? AND slot = ?', { owner, slot })
        if not metaOk then
            print(('[jrmy_multichar] metadata cleanup failed after deleting %s: %s'):format(c.key, metaErr))
        end
        if isCurrent() then
            notify(src, 'delete_ok', request, operation)
            sendRoster(src, request, operation, generation, owner)
        end
    end)
    if not ran and recipientValid ~= false then
        TriggerClientEvent('jrmy_multichar:error', src, reason == 'busy' and 'invalid_request' or 'db_error', request, operation)
    end
end)

local function reconcileQboxMetadata(src, keys, isCurrent, expectedOwner)
    local owner = expectedOwner or license(src)
    if not owner or type(keys) ~= 'table' then return {} end
        local owned = qboxOwnedCharacters(src, owner)
    if isCurrent and not isCurrent() then return {} end
    if not owned then return {} end

    local requested, requestedOrder = {}, {}
    for i = 1, math.min(#keys, Config.MaxSlots) do
        local key = keys[i]
        if type(key) == 'string' and #key <= 64 and owned[key] and not requested[key] then
            requested[key] = true
            requestedOrder[#requestedOrder + 1] = key
        end
    end

    local rowsOk, rows = pcall(MySQL.query.await,
        'SELECT id, slot, charkey, vibe, emblem, playtime, UNIX_TIMESTAMP(last_seen) AS last_seen FROM jrmy_characters WHERE owner = ?',
        { owner })
    if not rowsOk or type(rows) ~= 'table' then
        print(('[jrmy_multichar] Qbox metadata query failed: %s'):format(tostring(rows)))
        return {}
    end
    if isCurrent and not isCurrent() then return {} end
    local byKey, used, removeIds = {}, {}, {}
    for _, row in ipairs(rows) do
        local slot = tonumber(row.slot)
        if owned[row.charkey] and not byKey[row.charkey] then
            if Util.isIntInRange(slot, 1, Config.MaxSlots) and not used[slot] then
                row.slot = slot
                used[slot] = true
            else
                row.slot = nil
            end
            byKey[row.charkey] = row
        else
            removeIds[#removeIds + 1] = tonumber(row.id)
        end
    end

    local function freeSlot()
        for slot = 1, Config.MaxSlots do
            if not used[slot] then
                used[slot] = true
                return slot
            end
        end
    end

    local inserts = {}
    for index, key in ipairs(requestedOrder) do
        if not byKey[key] or not byKey[key].slot then
            local info = owned[key].charinfo or {}
            local preferred = tonumber(info.cid)
            local slot
            if Util.isIntInRange(preferred, 1, Config.MaxSlots) and not used[preferred] then
                slot = preferred
                used[slot] = true
            else
                slot = freeSlot()
            end
            if slot then
                local existing = byKey[key]
                byKey[key] = existing or { vibe = defaultVibe(), emblem = defaultEmblem() }
                byKey[key].slot = slot
                inserts[#inserts + 1] = {
                    key = key, slot = slot,
                    firstname = safeStr(info.firstname, 24),
                    lastname = safeStr(info.lastname, 24),
                    dob = safeStr(info.birthdate, 16),
                    gender = tonumber(info.gender) == 1 and 1 or 0,
                    nationality = safeStr(info.nationality, 48),
                    order = index,
                    id = existing and tonumber(existing.id) or nil,
                }
            end
        end
    end

    local queries = {}
    for _, id in ipairs(removeIds) do
        if id then
            queries[#queries + 1] = {
                query = 'DELETE FROM jrmy_characters WHERE owner = ? AND id = ?',
                values = { owner, id },
            }
        end
    end
    table.sort(inserts, function(a, b) return a.order < b.order end)
    for _, row in ipairs(inserts) do
        if row.id then
            queries[#queries + 1] = {
                query = 'UPDATE jrmy_characters SET slot = ? WHERE owner = ? AND id = ?',
                values = { row.slot, owner, row.id },
            }
        else
            queries[#queries + 1] = {
                query = 'INSERT IGNORE INTO jrmy_characters (owner, charkey, slot, firstname, lastname, dob, gender, nationality) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                values = { owner, row.key, row.slot, row.firstname, row.lastname, row.dob, row.gender, row.nationality },
            }
        end
    end
    if #queries > 0 then
        if isCurrent and not isCurrent() then return {} end
        local ok, committed = pcall(MySQL.transaction.await, queries)
        if not ok or committed ~= true then
            print(('[jrmy_multichar] Qbox slot reconciliation failed: %s'):format(ok and 'transaction rejected' or committed))
            return {}
        end
    end

    local out = {}
    for _, key in ipairs(requestedOrder) do
        local meta = byKey[key]
        if meta then
            out[key] = {
                slot = meta.slot,
                vibe = Util.inList(Config.Vibes, meta.vibe) and meta.vibe or defaultVibe(),
                emblem = Util.inList(Config.Emblems, meta.emblem) and meta.emblem or defaultEmblem(),
                playtime = meta.playtime,
                last_seen = meta.last_seen,
            }
        end
    end
    return out
end

lib.callback.register('jrmy_multichar:cb:meta', function(src, keys)
    if Bridge.name ~= 'qbox' or not cool(src, 'meta') then return {} end
    local ran, metadata = runExclusive(src, 'qbox_meta', function(isCurrent, owner)
        if not isCurrent() then return {} end
        if not awaitReady(false) then return {} end
        if not isCurrent() then return {} end
        if hasActiveSession(src) then return {} end
        local reconciled = reconcileQboxMetadata(src, keys, isCurrent, owner)
        if not isCurrent() then return {} end
        local slots = maxSlots(src, owner)
        if not isCurrent() then return {} end
        return { characters = reconciled, slots = slots }
    end)
    return ran and metadata or {}
end)

local function saveMeta(src, token, charkey, slot, vibe, emblem, isCurrent, expectedOwner)
    local owner = expectedOwner or license(src)
    if Bridge.name ~= 'qbox' or GetResourceState('qbx_core') ~= 'started'
        or not databaseReady or not owner or type(charkey) ~= 'string' or charkey == '' or #charkey > 64
        or not Util.isIntInRange(slot, 1, Config.MaxSlots) then
        return false
    end

    local pending = qboxOperations[src]
    if not pending or pending.kind ~= 'created' or pending.token ~= token or pending.slot ~= slot
        or pending.citizenid ~= charkey
        or GetGameTimer() > pending.deadline or pending.known[charkey] then
        return false
    end

    local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    local data = ok and player and player.PlayerData or nil
    if isCurrent and not isCurrent() then return false end
    if not data or data.citizenid ~= charkey then return false end

    local occupiedOk, occupied = pcall(MySQL.single.await,
        'SELECT charkey FROM jrmy_characters WHERE owner = ? AND slot = ? LIMIT 1',
        { owner, slot })
    if not occupiedOk then return false end
    if isCurrent and not isCurrent() then return false end
    local staleKey
    if occupied and occupied.charkey ~= charkey then
        local occupiedIsLive, lookupOk = qboxOwnsCharacter(src, occupied.charkey, owner)
        if not lookupOk or occupiedIsLive then return false end
        staleKey = occupied.charkey
    end

    local info = type(data.charinfo) == 'table' and data.charinfo or {}
    vibe = Util.inList(Config.Vibes, vibe) and vibe or defaultVibe()
    emblem = Util.inList(Config.Emblems, emblem) and emblem or defaultEmblem()
    local queries = {}
    if staleKey then
        queries[#queries + 1] = {
            query = 'DELETE FROM jrmy_characters WHERE owner = ? AND charkey = ?',
            values = { owner, staleKey },
        }
    end
    queries[#queries + 1] = {
        query = [[
            INSERT INTO jrmy_characters
                (owner, charkey, slot, vibe, emblem, firstname, lastname, dob, gender, nationality)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                slot=VALUES(slot), vibe=VALUES(vibe), emblem=VALUES(emblem),
                firstname=VALUES(firstname), lastname=VALUES(lastname), dob=VALUES(dob),
                gender=VALUES(gender), nationality=VALUES(nationality), appearance=NULL,
                playtime=0, last_seen=NULL, created_at=CURRENT_TIMESTAMP
        ]],
        values = {
            owner, charkey, slot, vibe, emblem,
            safeStr(info.firstname, 24), safeStr(info.lastname, 24),
            safeStr(info.birthdate, 16), tonumber(info.gender) == 1 and 1 or 0,
            safeStr(info.nationality, 48),
        },
    }
    if isCurrent and not isCurrent() then return false end
    local committed = false
    local commitError
    for attempt = 1, 3 do
        local commitOk, result = pcall(MySQL.transaction.await, queries)
        if commitOk and result == true then
            committed = true
            break
        end
        commitError = commitOk and 'transaction rejected' or result
        if attempt < 3 then Wait(attempt * 100) end
        if isCurrent and not isCurrent() then return false end
    end
    if not committed then
        print(('[jrmy_multichar] Qbox metadata save failed: %s'):format(tostring(commitError)))
        return false
    end
    if isCurrent and not isCurrent() then return false end
    qboxOperations[src] = nil
    _G.jrmyActive = _G.jrmyActive or {}
    _G.jrmyActive[src] = slot
    allowAppearanceSave(src, owner, charkey, slot)
    return true
end

lib.callback.register('jrmy_multichar:cb:saveMeta', function(src, token, charkey, slot, vibe, emblem)
    local ran, saved = runExclusive(src, 'qbox_save_meta', function(isCurrent, owner)
        if not isCurrent() then return false end
        return saveMeta(src, token, charkey, slot, vibe, emblem, isCurrent, owner)
    end)
    return ran and saved == true
end)

local function syncActive(src, charkey, touchLastSeen)
    local owner = license(src)
    local generation = connectionGenerations[src] or 0
    if not owner or not cool(src, 'sync') or not awaitReady(true)
        or not connectionCurrent(src, generation, owner) then
        return
    end
    local active = activeCharacterKey(src)
    if not active or (charkey ~= nil and charkey ~= active) then return end
    local ok, row = pcall(MySQL.single.await,
        'SELECT slot FROM jrmy_characters WHERE owner = ? AND charkey = ? LIMIT 1',
        { owner, active })
    if not ok or not row or not connectionCurrent(src, generation, owner) then return end
    local slot = tonumber(row.slot)
    if not Util.isIntInRange(slot, 1, Config.MaxSlots) then return end
    if touchLastSeen then
        pcall(MySQL.update.await,
            'UPDATE jrmy_characters SET last_seen = CURRENT_TIMESTAMP WHERE owner = ? AND charkey = ?',
            { owner, active })
        if not connectionCurrent(src, generation, owner) then return end
    end
    _G.jrmyActive = _G.jrmyActive or {}
    _G.jrmyActive[src] = slot
end

RegisterNetEvent('jrmy_multichar:markSeen', function(charkey)
    syncActive(source, charkey, true)
end)

RegisterNetEvent('jrmy_multichar:syncActive', function()
    syncActive(source, nil, false)
end)

AddEventHandler('playerDropped', function()
    local src = source
    invalidateSessionOperation(src)
    cooldowns[src] = nil
    appearanceBuckets[src] = nil
    appearanceAllowed[src] = nil
    appearanceSaves[src] = nil
    qboxOperations[src] = nil
    if _G.jrmyActive then _G.jrmyActive[src] = nil end
end)
AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for src, state in pairs(appearanceBuckets) do
        if GetPlayerName(src) then SetPlayerRoutingBucket(src, state.previous or 0) end
    end
end)

local function clearActiveSession(playerId)
    local eventSource = tonumber(source)
    local src = eventSource and eventSource > 0 and eventSource or tonumber(playerId)
    if not src then return end
    invalidateSessionOperation(src)
    qboxOperations[src] = nil
    appearanceSaves[src] = nil
    if _G.jrmyActive then _G.jrmyActive[src] = nil end
end

AddEventHandler('QBCore:Server:OnPlayerUnload', clearActiveSession)

AddEventHandler('esx:playerLogout', function(playerId)
    local eventSource = tonumber(source)
    local src = eventSource and eventSource > 0 and eventSource or tonumber(playerId)
    if not src then return end
    invalidateSessionOperation(src)
    appearanceAllowed[src] = nil
    appearanceSaves[src] = nil
    if appearanceBuckets[src] then
        local previous = appearanceBuckets[src].previous or 0
        appearanceBuckets[src] = nil
        SetPlayerRoutingBucket(src, previous)
    end
    if _G.jrmyActive then _G.jrmyActive[src] = nil end
end)
