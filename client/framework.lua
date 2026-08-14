CFW = {}

local esxLoad
local pendingAppearance
local cachedQboxData
local cancelExternalHandoff
local appearanceEpoch = 0

RegisterNetEvent('esx:playerLoaded', function(playerData, isNew, skin)
    esxLoad = {
        playerData = type(playerData) == 'table' and playerData or {},
        isNew = isNew == true,
        skin = type(skin) == 'table' and skin or nil,
    }
end)

RegisterNetEvent('esx:onPlayerLogout', function()
    esxLoad = nil
end)

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    if cancelExternalHandoff then cancelExternalHandoff(false) end
    appearanceEpoch = appearanceEpoch + 1
    local epoch = appearanceEpoch
    if not pendingAppearance then return end
    local envelope = pendingAppearance
    pendingAppearance = nil
    CreateThread(function()
        Wait(500)
        if appearanceEpoch ~= epoch or (LocalPlayer.state and LocalPlayer.state.isLoggedIn == false) then return end
        Appearance.apply(envelope)
    end)
end)

RegisterNetEvent('QBCore:Player:SetPlayerData', function(data)
    if Bridge.name == 'qbox' and type(data) == 'table' then cachedQboxData = data end
end)

RegisterNetEvent('qbx_core:client:playerLoggedOut', function()
    if cancelExternalHandoff then cancelExternalHandoff(true) end
    appearanceEpoch = appearanceEpoch + 1
    cachedQboxData = nil
    pendingAppearance = nil
end)

RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
    appearanceEpoch = appearanceEpoch + 1
    pendingAppearance = nil
end)

local FORBIDDEN = {
    [`player_zero`] = true,
    [`player_one`] = true,
    [`player_two`] = true,
}

local function freemodeFor(gender)
    return (gender == 1) and `mp_f_freemode_01` or `mp_m_freemode_01`
end

local function started(resource)
    local state = GetResourceState(resource)
    return state == 'started' or state == 'starting'
end

local function waitUntil(predicate, timeout, interval)
    local deadline = GetGameTimer() + (timeout or 10000)
    local value
    repeat
        value = predicate()
        if value then return value end
        Wait(interval or 50)
    until GetGameTimer() >= deadline
    return predicate()
end

local function timedCall(timeout, fn)
    local done, ok, result = false, false, nil
    CreateThread(function()
        ok, result = pcall(fn)
        done = true
    end)
    local completed = waitUntil(function() return done end, timeout or 5000, 50)
    if not completed then return false, nil end
    return ok, result
end

local function qboxPlayerData()
    if Bridge.name ~= 'qbox' or not started('qbx_core') then return nil end
    if type(cachedQboxData) == 'table' and cachedQboxData.citizenid then return cachedQboxData end
    local imported = rawget(_G, 'QBX')
    if imported and type(imported.PlayerData) == 'table' and imported.PlayerData.citizenid then
        cachedQboxData = imported.PlayerData
        return cachedQboxData
    end
    local ok, data = pcall(function() return exports.qbx_core:GetPlayerData() end)
    if ok and type(data) == 'table' then cachedQboxData = data end
    return cachedQboxData
end

local function qboxLocalKey()
    local data = qboxPlayerData()
    local key = data and data.citizenid
    if type(key) == 'string' and key ~= '' then return key end
    return nil
end

local function qboxServerKey()
    local ok, serverKey = timedCall(5000, function()
        return lib.callback.await('jrmy_multichar:cb:qboxCurrentKey', false)
    end)
    return ok and type(serverKey) == 'string' and serverKey or nil
end

local function qboxCurrentKey()
    local serverKey = qboxServerKey()
    if serverKey then return serverKey end
    if LocalPlayer.state and LocalPlayer.state.isLoggedIn == true then return qboxLocalKey() end
    return nil
end

local function decodeTable(value)
    if type(value) == 'table' then return value end
    if type(value) ~= 'string' or value == '' then return nil end
    local ok, decoded = pcall(json.decode, value)
    return ok and type(decoded) == 'table' and decoded or nil
end

local function storedAppearance(charkey)
    if type(charkey) ~= 'string' or charkey == '' then return nil end
    local ok, envelope = timedCall(5000, function()
        return lib.callback.await('jrmy_multichar:cb:appearance', false, charkey)
    end)
    return ok and type(envelope) == 'table' and envelope or nil
end

function CFW.safeModel(model, gender)
    local hash
    if type(model) == 'number' then
        hash = model
    elseif type(model) == 'string' and model ~= '' then
        hash = tonumber(model) or joaat(model)
    end
    if not hash or hash == 0 or FORBIDDEN[hash] or not IsModelInCdimage(hash) or not IsModelAPed(hash) then
        return freemodeFor(gender or 0)
    end
    return hash
end

function CFW.clientDriven()
    return Bridge.name == 'qbox'
end

function CFW.getCharacters()
    if Bridge.name == 'qbox' then
        local chars, count = lib.callback.await('qbx_core:server:getCharacters', false)
        return chars or {}, count or Config.DefaultSlots
    end
    return nil, nil
end

function CFW.getPreview(citizenid, gender)
    if Bridge.name ~= 'qbox' then return nil, nil end
    if started('bl_appearance') then
        local ok, appearance = pcall(function()
            return exports.bl_appearance:GetPlayerPedAppearance(citizenid)
        end)
        if ok and type(appearance) == 'table' and next(appearance) then
            return CFW.safeModel(appearance.model, gender or 0), appearance
        end
    end
    local clothing, model = lib.callback.await('qbx_core:server:getPreviewPedData', false, citizenid)
    local data
    if type(clothing) == 'string' then
        local ok, dec = pcall(json.decode, clothing)
        if ok then data = dec end
    elseif type(clothing) == 'table' then
        data = clothing
    end
    local modelName = model
    if type(data) == 'table' and data.model ~= nil then
        modelName = data.model
    end
    local hash = CFW.safeModel(modelName, gender or 0)
    if type(data) ~= 'table' or not next(data) then data = nil end
    return hash, data
end

function CFW.load(citizenid, token)
    if Bridge.name == 'qbox' then
        lib.callback.await('qbx_core:server:loadCharacter', false, citizenid)
        local accepted = lib.callback.await('jrmy_multichar:cb:qboxCompleteLoad', false, citizenid, token)
        if accepted ~= true then return false end
        local current = qboxServerKey() or waitUntil(qboxLocalKey, 2000, 100)
        return current == citizenid
    end
end

function CFW.create(data, token)
    if Bridge.name == 'qbox' then
        local before = CFW.getCharacters()
        local known = {}
        for _, character in ipairs(before or {}) do known[character.citizenid] = true end

        local created = lib.callback.await('qbx_core:server:createCharacter', false, data)
        if not created then return nil, nil, false end

        local direct = created.citizenid or (created.PlayerData and created.PlayerData.citizenid)
        if direct then
            local accepted = lib.callback.await('jrmy_multichar:cb:qboxCompleteCreate', false, token, direct)
            return accepted == true and direct or nil, created, true
        end

        local current = qboxServerKey() or waitUntil(qboxLocalKey, 2000, 100)
        if current and not known[current] then
            local accepted = lib.callback.await('jrmy_multichar:cb:qboxCompleteCreate', false, token, current)
            return accepted == true and current or nil, created, true
        end

        for attempt = 1, 10 do
            local characters = CFW.getCharacters()
            for _, character in ipairs(characters or {}) do
                if character.citizenid and not known[character.citizenid] then
                    local accepted = lib.callback.await('jrmy_multichar:cb:qboxCompleteCreate', false, token, character.citizenid)
                    return accepted == true and character.citizenid or nil, created, true
                end
            end
            Wait(math.min(500, attempt * 100))
        end
        return nil, created, true
    end
end

function CFW.delete(citizenid)
    if Bridge.name == 'qbox' then
        local deleted = lib.callback.await('jrmy_multichar:cb:qboxDelete', false, citizenid)
        return deleted == true
    end
    return false
end

local function coords(value, fallback)
    value = decodeTable(value) or value
    local valueType = type(value)
    local canHaveCoords = valueType == 'table' or valueType == 'vector3' or valueType == 'vector4'
    if not canHaveCoords or value.x == nil or value.y == nil or value.z == nil then
        value = fallback
    end
    if not value then return nil end
    return {
        x = tonumber(value.x) or 0.0,
        y = tonumber(value.y) or 0.0,
        z = tonumber(value.z) or 0.0,
        w = tonumber(value.w or value.a or value.heading) or 0.0,
    }
end

local function signalLoaded()
    if Bridge.name ~= 'qb' and Bridge.name ~= 'qbox' then return true end
    TriggerServerEvent('QBCore:Server:OnPlayerLoaded')
    if Bridge.name == 'qbox' then TriggerEvent('QBCore:Client:OnPlayerLoaded') end
    TriggerServerEvent('qb-houses:server:SetInsideMeta', 0, false)
    TriggerServerEvent('qb-apartments:server:SetInsideMeta', 0, 0, false)
    if started('qb-weathersync') then TriggerEvent('qb-weathersync:client:EnableSync') end
    local loaded = waitUntil(function()
        return LocalPlayer.state and LocalPlayer.state.isLoggedIn == true
    end, 10000, 50)
    return loaded == true
end

local function awaitFade(fadedIn, timeout)
    local predicate = fadedIn and IsScreenFadedIn or IsScreenFadedOut
    return waitUntil(predicate, timeout or 3000, 0) == true
end

local function fadeOut()
    if not IsScreenFadedOut() then DoScreenFadeOut(500) end
    return awaitFade(false, 3000)
end

local function fadeIn()
    if not IsScreenFadedIn() then DoScreenFadeIn(500) end
    return awaitFade(true, 3000)
end

local function placeAt(spawn)
    local ped = PlayerPedId()
    if spawn then
        RequestCollisionAtCoord(spawn.x, spawn.y, spawn.z)
        NetworkResurrectLocalPlayer(spawn.x, spawn.y, spawn.z, spawn.w or 0.0, 0, true)
        ped = PlayerPedId()
        SetEntityCoordsNoOffset(ped, spawn.x, spawn.y, spawn.z, false, false, true)
        SetEntityHeading(ped, spawn.w or 0.0)
        local deadline = GetGameTimer() + 5000
        while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
            RequestCollisionAtCoord(spawn.x, spawn.y, spawn.z)
            Wait(50)
        end
    end
    ClearPedTasksImmediately(ped)
    ClearPlayerWantedLevel(PlayerId())
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    SetEntityInvincible(ped, false)
    SetEntityVisible(ped, true, false)
    ResetEntityAlpha(ped)
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    TriggerEvent('playerSpawned', spawn)
end

local function nativeSpawn(spawn)
    fadeOut()
    placeAt(spawn)
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    local visible = fadeIn()
    local loaded = signalLoaded()
    return loaded and visible
end

local handoffEpoch = 0
local handoffResource

local function setHandoffState(enabled, resource)
    pcall(function()
        LocalPlayer.state:set('jrmyMulticharHandoff', enabled == true, false)
        LocalPlayer.state:set('jrmyMulticharHandoffResource', enabled and resource or nil, false)
    end)
end

local function clearExternalUi()
    SetNuiFocus(false, false)
    if SetNuiFocusKeepInput then SetNuiFocusKeepInput(false) end
    RenderScriptCams(false, false, 0, true, true)
    ClearFocus()
end

cancelExternalHandoff = function(cleanup, preserveMarker)
    local wasMarked = LocalPlayer.state and LocalPlayer.state.jrmyMulticharHandoff == true
    local wasActive = handoffResource ~= nil or wasMarked
    local resource = handoffResource
        or (LocalPlayer.state and LocalPlayer.state.jrmyMulticharHandoffResource)
    handoffEpoch = handoffEpoch + 1
    handoffResource = nil
    setHandoffState(preserveMarker == true and wasActive, resource)
    if cleanup and wasActive then
        if resource == 'qb-spawn' and started('qb-spawn') then
            pcall(function() TriggerEvent('qb-spawn:client:openUI', false) end)
            Wait(2000)
        end
        clearExternalUi()
    end
    return wasActive
end

function CFW.cancelExternalHandoff(cleanup, preserveMarker)
    return cancelExternalHandoff(cleanup == true, preserveMarker == true)
end

local function beginExternalHandoff(resource, trigger, fallback)
    cancelExternalHandoff(true)
    handoffEpoch = handoffEpoch + 1
    local epoch = handoffEpoch
    handoffResource = resource
    setHandoffState(true, resource)
    local startedAt = GetGameTimer()
    local acknowledged = false
    local acknowledgedByNui = false
    local acknowledgedByCamera = false
    local lostAt

    local function recover(reason)
        if handoffEpoch ~= epoch then return end
        handoffEpoch = handoffEpoch + 1
        handoffResource = nil
        setHandoffState(false)
        print(('[jrmy_multichar] %s spawn handoff failed (%s); using the safe fallback'):format(resource, reason))
        if resource == 'qb-spawn' and started('qb-spawn') then
            pcall(function() TriggerEvent('qb-spawn:client:openUI', false) end)
            Wait(2000)
        end
        clearExternalUi()
        local ok, spawned = pcall(nativeSpawn, fallback)
        if (not ok or spawned ~= true) and Scene and Scene.recover then Scene.recover(true) end
    end

    CreateThread(function()
        local ok, err = pcall(trigger)
        if not ok then recover(tostring(err)) end
    end)

    CreateThread(function()
        local readyTimeout = math.max(3000, tonumber(Config.SpawnHandoffReadyTimeout) or 30000)
        local lostTimeout = math.max(5000, tonumber(Config.SpawnHandoffLostTimeout) or 10000)
        local readyDeadline = startedAt + readyTimeout
        while handoffEpoch == epoch do
            Wait(250)
            local state = GetResourceState(resource)
            if state ~= 'started' and state ~= 'starting' then
                recover('resource stopped')
                return
            end
            if not acknowledged and GetGameTimer() - startedAt >= 500 then
                if IsNuiFocused() then
                    acknowledgedByNui = true
                    acknowledgedByCamera = false
                else
                    acknowledgedByCamera = not IsGameplayCamRendering()
                end
                acknowledged = acknowledgedByNui or acknowledgedByCamera
            end
            if not acknowledged and GetGameTimer() >= readyDeadline then
                recover('no UI/camera acknowledgement')
                return
            elseif acknowledged then
                if IsNuiFocused() then
                    acknowledgedByNui = true
                    acknowledgedByCamera = false
                end
                local stillOwned = (acknowledgedByNui and IsNuiFocused())
                    or (acknowledgedByCamera and not IsGameplayCamRendering())
                if stillOwned then
                    lostAt = nil
                else
                    lostAt = lostAt or GetGameTimer()
                    if GetGameTimer() - lostAt >= lostTimeout then
                        recover('spawn UI/camera closed without completing')
                        return
                    end
                end
            end
        end
    end)
    return true
end

local function waitForEsxLoad(citizenid, isNew)
    return waitUntil(function()
        if not esxLoad then return false end
        local identifier = esxLoad.playerData and esxLoad.playerData.identifier
        if citizenid and identifier and identifier ~= citizenid then return false end
        if isNew ~= nil and esxLoad.isNew ~= isNew then return false end
        return esxLoad
    end, 10000, 50)
end

local function esxSpawn(payload, spawn, appearance)
    if type(payload) ~= 'table' then return false end
    fadeOut()

    local custom = type(appearance) == 'table' and appearance or nil
    local skin = custom and (custom.data or custom) or payload.skin
    if custom and type(skin) == 'table' and next(skin) then
        Appearance.apply({ data = skin })
    elseif type(skin) == 'table' and next(skin) then
        local applied = false
        if started('skinchanger') then
            local dispatched = pcall(function()
                TriggerEvent('skinchanger:loadSkin', skin, function() applied = true end)
            end)
            if dispatched then waitUntil(function() return applied end, 5000, 50) end
        end
        if not applied then Appearance.apply({ data = skin }) end
    end

    placeAt(spawn)
    TriggerServerEvent('esx:onPlayerSpawn')
    TriggerEvent('esx:onPlayerSpawn')
    TriggerEvent('esx:restoreLoadout')
    TriggerEvent('esx:loadingScreenOff')
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    local visible = fadeIn()
    esxLoad = nil
    return visible
end

function CFW.finishDirectSpawn(appearance)
    if Bridge.name == 'esx' then
        local payload = waitForEsxLoad(nil, true)
        return esxSpawn(payload, coords(Config.FirstSpawn, Config.DefaultSpawn), appearance)
    end
    local spawned = nativeSpawn(coords(Config.FirstSpawn, Config.DefaultSpawn))
    if spawned and type(appearance) == 'table' then Appearance.apply({ data = appearance }) end
    return spawned
end

function CFW.currentCharacterKey()
    if Bridge.name == 'qbox' then return qboxCurrentKey() end
    if Bridge.name == 'qb' then
        if LocalPlayer.state and LocalPlayer.state.isLoggedIn == false then return nil end
        local ok, data = pcall(function()
            local core = exports['qb-core']:GetCoreObject()
            return core.Functions.GetPlayerData()
        end)
        local key = ok and type(data) == 'table' and data.citizenid or nil
        return type(key) == 'string' and key ~= '' and key or nil
    end
    if Bridge.name == 'esx' then
        local ok, esx = pcall(function() return exports['es_extended']:getSharedObject() end)
        if ok and esx and esx.PlayerLoaded == false then return nil end
        local pending = esxLoad and esxLoad.playerData and esxLoad.playerData.identifier
        if type(pending) == 'string' and pending ~= '' then return pending end
        local data = ok and esx and esx.GetPlayerData and esx.GetPlayerData() or nil
        local key = type(data) == 'table' and data.identifier or nil
        return type(key) == 'string' and key ~= '' and key or nil
    end
    return nil
end

function CFW.recoverSpawn(character)
    cancelExternalHandoff(true)
    local fallback = coords(character and character.position, Config.DefaultSpawn)
    if Bridge.name == 'esx' then
        return esxSpawn(esxLoad or { playerData = {}, skin = nil }, fallback, nil)
    elseif Bridge.name == 'qb' or Bridge.name == 'qbox' then
        return nativeSpawn(fallback)
    end
    return false
end

function CFW.spawn(citizenid, isNew, character)
    if Bridge.name == 'esx' then
        local payload = waitForEsxLoad(citizenid, isNew == true)
        local spawn = isNew and coords(Config.FirstSpawn, Config.DefaultSpawn)
            or coords(payload and payload.playerData and payload.playerData.coords, coords(character and character.position, Config.DefaultSpawn))
        local custom = not Appearance.hasStore() and storedAppearance(citizenid) or nil
        return esxSpawn(payload, spawn, custom)
    end

    if isNew then
        local spawned = nativeSpawn(coords(Config.FirstSpawn, Config.DefaultSpawn))
        if not spawned then return false end
        if Appearance.trackFirstCharacter then Appearance.trackFirstCharacter() end
        TriggerEvent('qb-clothes:client:CreateFirstCharacter')
        return true
    end

    if not Appearance.hasStore() then pendingAppearance = storedAppearance(citizenid) end
    local fallback = coords(character and character.position, Config.DefaultSpawn)
    fadeOut()
    if Bridge.name == 'qbox' then
        if started('qbx_apartments') then
            return beginExternalHandoff('qbx_apartments', function()
                TriggerEvent('apartments:client:setupSpawnUI', citizenid)
            end, fallback)
        elseif started('qbx_spawn') then
            return beginExternalHandoff('qbx_spawn', function()
                TriggerEvent('qb-spawn:client:setupSpawns', citizenid)
                TriggerEvent('qb-spawn:client:openUI', true)
            end, fallback)
        else
            return nativeSpawn(fallback)
        end
    elseif Bridge.name == 'qb' then
        local cData = {
            citizenid = citizenid,
            position = character and character.position or nil,
        }
        if started('qb-apartments') then
            return beginExternalHandoff('qb-apartments', function()
                TriggerEvent('apartments:client:setupSpawnUI', cData)
            end, fallback)
        elseif started('qb-spawn') then
            return beginExternalHandoff('qb-spawn', function()
                TriggerEvent('qb-spawn:client:setupSpawns', cData, false, nil)
                TriggerEvent('qb-spawn:client:openUI', true)
            end, fallback)
        else
            return nativeSpawn(fallback)
        end
    end
    return false
end
