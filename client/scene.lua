Scene = {}

local cam, sceneCfg, active = nil, nil, false
local dressing = false
local pending = nil
local sessionOwned = false
local sceneEpoch = 0

local function setSessionState(enabled)
    pcall(function()
        LocalPlayer.state:set('jrmyMulticharSession', enabled == true, false)
    end)
end

local function isCurrent(epoch)
    return active and sceneEpoch == epoch
end

local function waitFor(predicate, timeout)
    local deadline = GetGameTimer() + (timeout or 3000)
    while not predicate() and GetGameTimer() < deadline do Wait(0) end
    return predicate()
end

local function fadeOut(duration)
    if not IsScreenFadedOut() then DoScreenFadeOut(duration or 400) end
    return waitFor(IsScreenFadedOut, 3000)
end

local function fadeIn(duration)
    if not IsScreenFadedIn() then DoScreenFadeIn(duration or 500) end
    return waitFor(IsScreenFadedIn, 3000)
end

local function destroyCamera()
    if not cam then return end
    RenderScriptCams(false, false, 0, true, true)
    SetCamActive(cam, false)
    DestroyCam(cam, false)
    cam = nil
end

local function releaseSession()
    if sessionOwned and NetworkIsInTutorialSession() then NetworkEndTutorialSession() end
    sessionOwned = false
    setSessionState(false)
end

local function startFailed(epoch)
    if sceneEpoch ~= epoch then return false end
    active = false
    pending = nil
    dressing = false
    destroyCamera()
    releaseSession()
    local ped = PlayerPedId()
    SetEntityInvincible(ped, false)
    FreezeEntityPosition(ped, false)
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    fadeIn(250)
    return false
end

local function beginSession(epoch)
    if not NetworkIsInTutorialSession() then
        NetworkStartSoloTutorialSession()
        local t = 0
        while not NetworkIsInTutorialSession() and t < 120 do Wait(0) t = t + 1 end
        if not isCurrent(epoch) then
            if NetworkIsInTutorialSession() then NetworkEndTutorialSession() end
            return false
        end
        sessionOwned = true
        setSessionState(true)
    else
        if not (LocalPlayer.state and LocalPlayer.state.jrmyMulticharSession == true) then return false end
        sessionOwned = true
    end
    return true
end

local function placePed(epoch)
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    if not beginSession(epoch) then return false end
    if not isCurrent(epoch) then return false end
    Wait(250)
    if not isCurrent(epoch) then return false end
    if sceneCfg and sceneCfg.ped then
        RequestCollisionAtCoord(sceneCfg.ped.x, sceneCfg.ped.y, sceneCfg.ped.z)
        SetEntityCoords(ped, sceneCfg.ped.x, sceneCfg.ped.y, sceneCfg.ped.z, false, false, false, false)
        SetEntityHeading(ped, sceneCfg.ped.w or 0.0)
    end
    Wait(250)
    if not isCurrent(epoch) then return false end
    SetEntityInvincible(ped, true)
    SetEntityVisible(ped, true, false)
    FreezeEntityPosition(ped, true)
    return true
end

function Scene.start(cfg)
    if active then return true end
    sceneEpoch = sceneEpoch + 1
    local epoch = sceneEpoch
    active = true
    sceneCfg = cfg
    DisplayRadar(false)
    if not fadeOut(400) then
        return startFailed(epoch)
    end
    if not isCurrent(epoch) or not placePed(epoch) then return startFailed(epoch) end
    SetPlayerControl(PlayerId(), false, 0)
    DisplayHud(false)
    if sceneCfg and sceneCfg.weather then SetWeatherTypeNowPersist(sceneCfg.weather) end
    if sceneCfg and sceneCfg.clock then NetworkOverrideClockTime(sceneCfg.clock.h, sceneCfg.clock.m, 0) end
    local c = sceneCfg and sceneCfg.cam or vector4(0.0, 0.0, 72.0, 0.0)
    cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', c.x, c.y, c.z, -6.0, 0.0, c.w or 0.0, 40.0, false, 0)
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 1, true, true)
    local visible = fadeIn(700)
    if not visible or not isCurrent(epoch) then return startFailed(epoch) end
    return true
end

function Scene.dress(model, envelope)
    if not active then return end
    if dressing then
        pending = { model = model, envelope = envelope }
        return
    end
    dressing = true
    local epoch = sceneEpoch
    CreateThread(function()
        local changed = false
        if model then
            local hash = type(model) == 'number' and model or GetHashKey(model)
            if hash ~= 0 and IsModelInCdimage(hash) and IsModelAPed(hash) then
                local requested = pcall(function() lib.requestModel(hash, 10000) end)
                if not isCurrent(epoch) then return end
                if requested and HasModelLoaded(hash) then
                    SetPlayerModel(PlayerId(), hash)
                    SetModelAsNoLongerNeeded(hash)
                    local t = 0
                    while GetEntityModel(PlayerPedId()) ~= hash and t < 100 do Wait(0) t = t + 1 end
                    if not isCurrent(epoch) then return end
                    changed = true
                end
            end
        end
        if not isCurrent(epoch) then return end
        local ped = PlayerPedId()
        if sceneCfg and sceneCfg.ped then
            SetEntityCoords(ped, sceneCfg.ped.x, sceneCfg.ped.y, sceneCfg.ped.z, false, false, false, false)
            SetEntityHeading(ped, sceneCfg.ped.w or 0.0)
        end
        SetEntityInvincible(ped, true)
        SetEntityVisible(ped, true, false)
        FreezeEntityPosition(ped, true)
        local data = type(envelope) == 'table' and (envelope.data or envelope) or nil
        if type(data) == 'table' and next(data) then
            Appearance.dress(ped, envelope)
        elseif changed and (IsPedModel(ped, `mp_m_freemode_01`) or IsPedModel(ped, `mp_f_freemode_01`)) then
            SetPedDefaultComponentVariation(ped)
            if IsPedModel(ped, `mp_f_freemode_01`) then
                SetPedHeadBlendData(ped, 45, 21, 0, 20, 15, 0, 0.3, 0.1, 0.0, false)
            else
                SetPedHeadBlendData(ped, 0, 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, false)
            end
        end
        dressing = false
        if pending then
            local p = pending
            pending = nil
            Scene.dress(p.model, p.envelope)
        end
    end)
end

function Scene.rotate(delta)
    local ped = PlayerPedId()
    SetEntityHeading(ped, GetEntityHeading(ped) + (delta or 0.0))
end

function Scene.toCreation()
    sceneEpoch = sceneEpoch + 1
    local epoch = sceneEpoch
    active = false
    pending = nil
    dressing = false
    local c = Config.CreationScene
    if not c then return false end
    fadeOut(400)
    if sceneEpoch ~= epoch then return false end
    local ped = PlayerPedId()
    RequestCollisionAtCoord(c.x, c.y, c.z)
    SetEntityCoords(ped, c.x, c.y, c.z, false, false, false, false)
    SetEntityHeading(ped, c.w or 0.0)
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetEntityVisible(ped, true, false)
    local deadline = GetGameTimer() + 5000
    while sceneEpoch == epoch and not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < deadline do
        RequestCollisionAtCoord(c.x, c.y, c.z)
        Wait(50)
    end
    if sceneEpoch ~= epoch then return false end

    SetPlayerControl(PlayerId(), true, 0)
    return fadeIn(500)
end

function Scene.toSpawn(coords)
    sceneEpoch = sceneEpoch + 1
    local epoch = sceneEpoch
    active = false
    pending = nil
    dressing = false
    fadeOut(400)
    if sceneEpoch ~= epoch then return false end
    local ped = PlayerPedId()
    if coords then
        RequestCollisionAtCoord(coords.x, coords.y, coords.z)
        SetEntityCoords(ped, coords.x, coords.y, coords.z, false, false, false, false)
        SetEntityHeading(ped, coords.w or 0.0)
        local t = 0
        while sceneEpoch == epoch and not HasCollisionLoadedAroundEntity(ped) and t < 100 do Wait(10) t = t + 1 end
    end
    if sceneEpoch ~= epoch then return false end
    FreezeEntityPosition(ped, false)
    SetEntityInvincible(ped, false)
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    Wait(200)
    return fadeIn(500)
end

function Scene.stop(keepFrozen)
    sceneEpoch = sceneEpoch + 1
    active = false
    pending = nil
    dressing = false
    destroyCamera()
    local ped = PlayerPedId()
    SetEntityInvincible(ped, false)
    FreezeEntityPosition(ped, keepFrozen == true)
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    releaseSession()
    if sceneCfg then
        NetworkClearClockTimeOverride()
        ClearWeatherTypePersist()
    end
    sceneCfg = nil
end

function Scene.recover(hard)
    local markedSession = LocalPlayer.state and LocalPlayer.state.jrmyMulticharSession == true
    Scene.stop(false)
    local ped = PlayerPedId()
    if hard then
        if markedSession and NetworkIsInTutorialSession() then
            NetworkEndTutorialSession()
        end
        SetNuiFocus(false, false)
        if SetNuiFocusKeepInput then SetNuiFocusKeepInput(false) end
        RenderScriptCams(false, false, 0, true, true)
        ClearPedTasksImmediately(ped)
        ClearFocus()
        NewLoadSceneStop()
    end
    SetEntityVisible(ped, true, false)
    SetEntityInvincible(ped, false)
    FreezeEntityPosition(ped, false)
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    fadeIn(250)
end
