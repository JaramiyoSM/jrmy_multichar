local function decode(s)
    if type(s) ~= 'string' then return type(s) == 'table' and s or {} end
    local ok, v = pcall(json.decode, s)
    return ok and type(v) == 'table' and v or {}
end

CreateThread(function()
    Bridge.wait(10000)
    if Bridge.name ~= 'qb' then return end

    local QB = exports['qb-core']:GetCoreObject()
    local preloaded = {}
    FW = {}

    local function operationCurrent(isCurrent)
        if type(isCurrent) ~= 'function' then return false end
        local ok, current = pcall(isCurrent)
        return ok and current == true
    end

    local function playerMatches(player, citizenid, owner)
        local data = player and player.PlayerData
        if not data then return false end
        if citizenid then return data.citizenid == citizenid end
        return owner ~= nil and data.license == owner
    end

    local function unloadCharacter(src, citizenid, owner)
        local player = QB.Functions.GetPlayer(src)
        if not playerMatches(player, citizenid, owner) then return end
        pcall(function() QB.Player.Logout(src) end)
    end

    local function sourceLicense(src)
        local ok, owner = pcall(QB.Functions.GetIdentifier, src, 'license')
        if ok and type(owner) == 'string' and owner ~= '' then return owner end
        for _, identifier in ipairs(GetPlayerIdentifiers(src)) do
            if identifier:sub(1, 8) == 'license:' then return identifier end
        end
        return nil
    end

    function FW.isLoaded(src)
        return QB.Functions.GetPlayer(src) ~= nil
    end

    function FW.activeKey(src)
        local player = QB.Functions.GetPlayer(src)
        local citizenid = player and player.PlayerData and player.PlayerData.citizenid
        return type(citizenid) == 'string' and citizenid or nil
    end

    AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
        local playerData = player and player.PlayerData
        local src = playerData and tonumber(playerData.source)
        if src then preloaded[src] = true end
    end)

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        preloaded[tonumber(src)] = nil
    end)

    local function awaitPreload(src, isCurrent)
        local elapsed = 0
        while not preloaded[src] and elapsed < 10000 do
            if not operationCurrent(isCurrent) then return false end
            Wait(50)
            elapsed = elapsed + 50
        end
        if not preloaded[src] then return false end
        elapsed = 0
        while elapsed < 1000 do
            if not operationCurrent(isCurrent) then return false end
            Wait(50)
            elapsed = elapsed + 50
        end
        if not operationCurrent(isCurrent) then return false end
        preloaded[src] = nil
        return true
    end

    local function giveStarterItems(src, citizenid, isCurrent)
        if not operationCurrent(isCurrent) then return false end
        if GetResourceState('qb-inventory') ~= 'started' then return true end
        local items = QB.Shared and QB.Shared.StarterItems or nil
        if not items then
            local ok, shared = pcall(function() return exports['qb-core']:GetShared('StarterItems') end)
            if ok then items = shared end
        end
        if not operationCurrent(isCurrent) then return false end
        if type(items) ~= 'table' then return true end
        local player = QB.Functions.GetPlayer(src)
        if not player or not player.PlayerData or player.PlayerData.citizenid ~= citizenid then return false end
        local ci = player.PlayerData.charinfo or {}
        for _, item in pairs(items) do
            if not operationCurrent(isCurrent) then return false end
            local info = {}
            if item.item == 'id_card' then
                info = {
                    citizenid = player.PlayerData.citizenid,
                    firstname = ci.firstname,
                    lastname = ci.lastname,
                    birthdate = ci.birthdate,
                    gender = ci.gender,
                    nationality = ci.nationality,
                }
            elseif item.item == 'driver_license' then
                info = {
                    firstname = ci.firstname,
                    lastname = ci.lastname,
                    birthdate = ci.birthdate,
                    type = 'Class C Driver License',
                }
            end
            pcall(function()
                exports['qb-inventory']:AddItem(src, item.item, item.amount, false, info, 'jrmy_multichar:starterItems')
            end)
        end
        return operationCurrent(isCurrent)
    end

    local function loadHouseData(src, isCurrent)
        if not operationCurrent(isCurrent) then return false end
        if GetResourceState('qb-houses') ~= 'started' then return true end
        local ok, rows = pcall(MySQL.query.await, 'SELECT * FROM houselocations', {})
        if not operationCurrent(isCurrent) then return false end
        if not ok or type(rows) ~= 'table' then return true end
        local houses, garages = {}, {}
        for _, row in ipairs(rows) do
            local garage = decode(row.garage)
            houses[row.name] = {
                coords = decode(row.coords),
                owned = tonumber(row.owned) == 1,
                price = row.price,
                locked = true,
                adress = row.label,
                tier = row.tier,
                garage = garage,
                decorations = {},
            }
            garages[row.name] = { label = row.label, takeVehicle = garage }
        end
        if not operationCurrent(isCurrent) then return false end
        TriggerClientEvent('qb-garages:client:houseGarageConfig', src, garages)
        TriggerClientEvent('qb-houses:client:setHouseConfig', src, houses)
        return operationCurrent(isCurrent)
    end

    function FW.list(src, owner)
        local rows = MySQL.query.await('SELECT citizenid, cid, charinfo, money, job, position FROM players WHERE license = ? ORDER BY cid ASC', { owner })
        if type(rows) ~= 'table' then return nil end
        local out = {}
        for _, r in ipairs(rows) do
            local ci, mo, jo = decode(r.charinfo), decode(r.money), decode(r.job)
            local gender = tonumber(ci.gender) or 0
            out[#out + 1] = {
                charkey = r.citizenid,
                slot = tonumber(r.cid),
                firstname = ci.firstname, lastname = ci.lastname,
                gender = gender, dob = ci.birthdate, nationality = ci.nationality,
                job = (jo and (jo.label or jo.name)) or nil,
                cash = mo.cash, bank = mo.bank,
                model = gender == 1 and Config.PedModels.female or Config.PedModels.male,
                position = decode(r.position),
            }
        end
        return out
    end

    function FW.getSkin(charkey)
        local row = MySQL.single.await('SELECT model, skin FROM playerskins WHERE citizenid = ? AND active = 1', { charkey })
        if not row then return nil, nil end
        local data = decode(row.skin)
        if type(data) ~= 'table' or not next(data) then data = nil end
        return row.model, data
    end

    function FW.load(src, charkey, isCurrent)
        if not operationCurrent(isCurrent) then return false end
        preloaded[src] = nil
        local ok, loaded = pcall(function() return QB.Player.Login(src, charkey) end)
        if not operationCurrent(isCurrent) or not ok or loaded ~= true then
            unloadCharacter(src, charkey)
            return false
        end
        local player = QB.Functions.GetPlayer(src)
        if not playerMatches(player, charkey) then return false end
        if not awaitPreload(src, isCurrent) then
            unloadCharacter(src, charkey)
            return false
        end
        if not operationCurrent(isCurrent) then
            unloadCharacter(src, charkey)
            return false
        end
        pcall(function() QB.Commands.Refresh(src) end)
        if not loadHouseData(src, isCurrent) then
            unloadCharacter(src, charkey)
            return false
        end
        player = QB.Functions.GetPlayer(src)
        local current = operationCurrent(isCurrent)
            and player ~= nil
            and player.PlayerData ~= nil
            and player.PlayerData.citizenid == charkey
        if not current then unloadCharacter(src, charkey) end
        return current
    end

    function FW.create(src, slot, data, isCurrent)
        if not operationCurrent(isCurrent) then return nil end
        local owner = sourceLicense(src)
        preloaded[src] = nil
        local newData = {
            cid = slot,
            charinfo = {
                firstname = data.firstname, lastname = data.lastname,
                birthdate = data.dob, gender = data.gender, nationality = data.nationality,
            },
        }
        local ok, loaded = pcall(function() return QB.Player.Login(src, false, newData) end)
        if not operationCurrent(isCurrent) or not ok or loaded ~= true then
            unloadCharacter(src, nil, owner)
            return nil
        end
        local player = QB.Functions.GetPlayer(src)
        local citizenid = player and player.PlayerData and player.PlayerData.citizenid or nil
        if type(citizenid) ~= 'string' or citizenid == '' then
            unloadCharacter(src, nil, owner)
            return nil
        end
        if not awaitPreload(src, isCurrent) then
            unloadCharacter(src, citizenid)
            return nil
        end
        if not operationCurrent(isCurrent) then
            unloadCharacter(src, citizenid)
            return nil
        end
        pcall(function() QB.Commands.Refresh(src) end)
        if not loadHouseData(src, isCurrent) then
            unloadCharacter(src, citizenid)
            return nil
        end
        player = QB.Functions.GetPlayer(src)
        if not playerMatches(player, citizenid) then return nil end
        if not giveStarterItems(src, citizenid, isCurrent) then
            unloadCharacter(src, citizenid)
            return nil
        end
        if not operationCurrent(isCurrent) then
            unloadCharacter(src, citizenid)
            return nil
        end
        return citizenid
    end

    function FW.delete(src, charkey)
        local ok = pcall(function() QB.Player.DeleteCharacter(src, charkey) end)
        if not ok then return false end
        local timeout = math.max(1000, tonumber(Config.DeleteConfirmationTimeout) or 35000)
        local deadline = GetGameTimer() + timeout
        repeat
            local exists = MySQL.scalar.await('SELECT 1 FROM players WHERE citizenid = ? LIMIT 1', { charkey })
            if not exists then return true end
            Wait(100)
        until GetGameTimer() >= deadline
        return false
    end
end)
