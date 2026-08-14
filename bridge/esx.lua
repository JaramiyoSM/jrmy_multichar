local function decode(s)
    if type(s) ~= 'string' then return type(s) == 'table' and s or {} end
    local ok, v = pcall(json.decode, s)
    return ok and type(v) == 'table' and v or {}
end

CreateThread(function()
    Bridge.wait(10000)
    if Bridge.name ~= 'esx' then return end

    local ESX = exports['es_extended']:getSharedObject()
    local prefix = tostring(Config.EsxPrefix or 'char'):gsub('[^%w]', ''):sub(1, 16)
    if prefix == '' then prefix = 'char' end
    local characterColumns
    local pendingLoads = {}
    FW = {}

    local function operationCurrent(isCurrent)
        if type(isCurrent) ~= 'function' then return false end
        local ok, current = pcall(isCurrent)
        return ok and current == true
    end

    local function unloadCharacter(src, charkey)
        local player = ESX.GetPlayerFromId(src)
        if not player or player.identifier ~= charkey then return end
        pcall(function() TriggerEvent('esx:playerLogout', src) end)
        local elapsed = 0
        while elapsed < 5000 do
            player = ESX.GetPlayerFromId(src)
            if not player or player.identifier ~= charkey then return end
            Wait(100)
            elapsed = elapsed + 100
        end
    end

    local function awaitCharacter(src, state, isCurrent)
        local deadline = GetGameTimer() + math.max(15000, tonumber(Config.OperationTimeout) or 60000)
        while pendingLoads[src] == state and not state.player and GetGameTimer() < deadline do
            local player = ESX.GetPlayerFromId(src)
            if player and player.identifier == state.charkey then state.player = player end
            if not state.player then Wait(50) end
        end
        if not state.player then
            state.cancelled = true
            CreateThread(function()
                Wait(math.max(60000, (tonumber(Config.OperationTimeout) or 60000) * 5))
                if pendingLoads[src] == state and not state.player then pendingLoads[src] = nil end
            end)
            return nil
        end
        if pendingLoads[src] == state then pendingLoads[src] = nil end
        if operationCurrent(isCurrent) then return state.player end
        unloadCharacter(src, state.charkey)
        return nil
    end

    AddEventHandler('esx:playerLoaded', function(playerId, player)
        local state = pendingLoads[tonumber(playerId)]
        if not state or not player or player.identifier ~= state.charkey then return end
        state.player = player
        if state.cancelled or not operationCurrent(state.isCurrent) then
            pendingLoads[tonumber(playerId)] = nil
            CreateThread(function() unloadCharacter(tonumber(playerId), state.charkey) end)
        end
    end)

    local function discoverCharacterColumns()
        local ok, columns = pcall(MySQL.query.await, [[
            SELECT c.TABLE_NAME, c.COLUMN_NAME
            FROM INFORMATION_SCHEMA.COLUMNS c
            INNER JOIN INFORMATION_SCHEMA.TABLES t
                ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME
            WHERE c.TABLE_SCHEMA = DATABASE()
              AND t.TABLE_TYPE = 'BASE TABLE'
              AND c.DATA_TYPE = 'varchar'
              AND (
                    c.COLUMN_NAME IN ('identifier', 'owner')
                    OR (c.COLUMN_NAME = 'citizenid' AND c.TABLE_NAME = 'player_outfits')
              )
        ]])
        if not ok or type(columns) ~= 'table' then
            print(('[jrmy_multichar] ESX character-column discovery failed: %s'):format(columns))
            return nil
        end
        return columns
    end

    characterColumns = discoverCharacterColumns()

    function FW.isLoaded(src)
        return ESX.GetPlayerFromId(src) ~= nil
    end

    function FW.isBusy(src)
        return pendingLoads[src] ~= nil
    end

    function FW.activeKey(src)
        local player = ESX.GetPlayerFromId(src)
        local identifier = player and player.identifier
        return type(identifier) == 'string' and identifier or nil
    end

    function FW.list(src, owner)
        local frameworkOwner = ESX.GetIdentifier(src) or owner
        local pattern = prefix .. '%:' .. frameworkOwner
        local ok, rows = pcall(MySQL.query.await,
            'SELECT identifier, firstname, lastname, dateofbirth, sex, job, accounts, position, disabled FROM users WHERE identifier LIKE ?',
            { pattern })
        if not ok then
            local fallbackOk, fallbackRows = pcall(MySQL.query.await,
                'SELECT identifier, firstname, lastname, dateofbirth, sex, job, accounts, position FROM users WHERE identifier LIKE ?',
                { pattern })
            if not fallbackOk or type(fallbackRows) ~= 'table' then
                print(('[jrmy_multichar] ESX character roster query failed: %s'):format(tostring(fallbackRows)))
                return nil
            end
            rows = fallbackRows
        end
        if type(rows) ~= 'table' then return nil end
        local out = {}
        for _, r in ipairs(rows) do
            local slotText, rowOwner = (r.identifier or ''):match('^' .. prefix .. '(%d+):(.*)$')
            local slot = tonumber(slotText)
            if slot and rowOwner == frameworkOwner then
                local acc = decode(r.accounts)
                out[#out + 1] = {
                    charkey = r.identifier, slot = slot,
                    firstname = r.firstname, lastname = r.lastname,
                    gender = (r.sex == 'f' or r.sex == 1) and 1 or 0, dob = r.dateofbirth,
                    job = r.job, cash = acc.money, bank = acc.bank,
                    model = (r.sex == 'f') and Config.PedModels.female or Config.PedModels.male,
                    position = decode(r.position),
                    disabled = r.disabled == true or tonumber(r.disabled) == 1,
                }
            end
        end
        return out
    end

    function FW.getSkin(charkey)
        local row = MySQL.single.await('SELECT skin, sex FROM users WHERE identifier = ? LIMIT 1', { charkey })
        if not row then return nil, nil end
        local data = row.skin and decode(row.skin) or nil
        local model
        if type(data) == 'table' then
            if type(data.model) == 'string' and data.model ~= '' then
                model = data.model
            elseif data.sex ~= nil then
                model = (tonumber(data.sex) == 1) and 'mp_f_freemode_01' or 'mp_m_freemode_01'
            end
        end
        if not model then
            model = (row.sex == 'f' or row.sex == 'F' or row.sex == 1 or row.sex == '1') and 'mp_f_freemode_01' or 'mp_m_freemode_01'
        end
        if type(data) ~= 'table' or not next(data) then data = nil end
        return model, data
    end

    function FW.load(src, charkey, isCurrent)
        if not operationCurrent(isCurrent) then return false end
        local char = (charkey or ''):match('^(' .. prefix .. '%d+):')
        local owner = ESX.GetIdentifier(src)
        if not char or not owner then return false end
        if ESX.GetPlayerFromIdentifier and ESX.GetPlayerFromIdentifier(charkey) then return false end
        if not operationCurrent(isCurrent) then return false end
        local state = { charkey = charkey, isCurrent = isCurrent }
        pendingLoads[src] = state
        local ok = pcall(function()
            TriggerEvent('esx:onPlayerJoined', src, char)
        end)
        if not ok then
            if pendingLoads[src] == state then pendingLoads[src] = nil end
            return false
        end
        return awaitCharacter(src, state, isCurrent) ~= nil
    end

    function FW.create(src, slot, data, isCurrent)
        if not operationCurrent(isCurrent) then return nil end
        local owner = ESX.GetIdentifier(src)
        if not owner then return nil end
        local charkey = ('%s%d:%s'):format(prefix, slot, owner)
        if ESX.GetPlayerFromIdentifier and ESX.GetPlayerFromIdentifier(charkey) then return nil end
        if not operationCurrent(isCurrent) then return nil end
        local state = { charkey = charkey, isCurrent = isCurrent }
        pendingLoads[src] = state
        local ok = pcall(function()
            local char = ('%s%d'):format(prefix, slot)
            TriggerEvent('esx:onPlayerJoined', src, char, {
                firstname = data.firstname, lastname = data.lastname,
                dateofbirth = data.dob, sex = data.gender == 1 and 'f' or 'm',
                height = tonumber(data.height) or 180,
            })
        end)
        if not ok then
            if pendingLoads[src] == state then pendingLoads[src] = nil end
            return nil
        end
        local player = awaitCharacter(src, state, isCurrent)
        if not player then return nil end
        return charkey
    end

    function FW.delete(src, charkey)
        if not characterColumns then
            characterColumns = discoverCharacterColumns() or {}
        end
        local queries = {}
        for _, column in ipairs(characterColumns) do
            local tableName = tostring(column.TABLE_NAME or ''):gsub('`', '``')
            local columnName = tostring(column.COLUMN_NAME or ''):gsub('`', '``')
            if tableName ~= '' and columnName ~= '' then
                queries[#queries + 1] = {
                    query = ('DELETE FROM `%s` WHERE `%s` = ?'):format(tableName, columnName),
                    values = { charkey },
                }
            end
        end
        if #queries == 0 then return false end
        return MySQL.transaction.await(queries) == true
    end

end)
