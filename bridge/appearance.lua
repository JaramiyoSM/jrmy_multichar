Appearance = {}

local function has(res)
    local st = GetResourceState(res)
    return st == 'started' or st == 'starting'
end

local ILLENIUM_CFG = {
    ped = true, headBlend = true, faceFeatures = true, headOverlays = true, components = true,
    componentConfig = { masks = true, upperBody = true, lowerBody = true, bags = true, shoes = true, scarfAndChains = true, bodyArmor = true, shirts = true, decals = true, jackets = true },
    props = true, propConfig = { hats = true, glasses = true, ear = true, watches = true, bracelets = true },
    tattoos = false, enableExit = false, hasTracker = false, automaticFade = true,
}

local bucketOwned
local bucketSerial = 0
local creatorEpoch = 0
local creatorActive

local function setAppearanceState(enabled)
    pcall(function()
        LocalPlayer.state:set('jrmyMulticharAppearance', enabled == true, false)
    end)
end

local function clearCreatorUi()
    SetNuiFocus(false, false)
    if SetNuiFocusKeepInput then SetNuiFocusKeepInput(false) end
    RenderScriptCams(false, false, 0, true, true)
    ClearFocus()
    SetPlayerControl(PlayerId(), true, 0)
end

local function recoverCreatorPed()
    clearCreatorUi()
    local ped = PlayerPedId()
    if ped and ped > 0 then
        ClearPedTasksImmediately(ped)
        FreezeEntityPosition(ped, false)
        SetEntityInvincible(ped, false)
        SetEntityVisible(ped, true, false)
        SetEntityCollision(ped, true, true)
        ResetEntityAlpha(ped)
    end
    SetPlayerControl(PlayerId(), true, 0)
    DisplayHud(true)
    DisplayRadar(true)
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    if not IsScreenFadedIn() then DoScreenFadeIn(250) end
end

local function acquireIlleniumBucket()
    bucketSerial = bucketSerial + 1
    local token = bucketSerial
    bucketOwned = token
    TriggerServerEvent('jrmy_multichar:appearanceBucket', true)
    return token
end

local function resetIlleniumBucket(token)
    if not bucketOwned then return end
    if token and bucketOwned ~= token then return end
    bucketOwned = nil
    TriggerServerEvent('jrmy_multichar:appearanceBucket', false)
end

local function pedApp(res, opts)
    opts = opts or {}
    return {
        system = res,
        usesFirstCharEvent = opts.firstChar == true,
        hasStore = opts.hasStore == true,
        openCreator = function(_, cb)
            local finished = false
            local bucketToken
            local function finish(appearance, saved, aborted)
                if finished then return end
                finished = true
                if bucketToken then resetIlleniumBucket(bucketToken) end
                cb(appearance, saved, aborted)
            end
            if opts.bucket then
                bucketToken = acquireIlleniumBucket()
            end
            local ok = pcall(function()
                exports[res]:startPlayerCustomization(function(appearance)
                    if appearance then
                        pcall(function() exports[res]:setPlayerAppearance(appearance) end)
                        if opts.hasStore then
                            TriggerServerEvent('illenium-appearance:server:saveAppearance', appearance)
                        end
                        finish(appearance, opts.hasStore == true)
                    else
                        finish(nil, false)
                    end
                end, ILLENIUM_CFG)
            end)
            if not ok then finish(nil, false, true) end
        end,
        dress = function(ped, data)
            if data then pcall(function() exports[res]:setPedAppearance(ped, data) end) end
        end,
        apply = function(data)
            if data then pcall(function() exports[res]:setPlayerAppearance(data) end) end
        end,
        getCurrent = function()
            local ok, v = pcall(function() return exports[res]:getPedAppearance(PlayerPedId()) end)
            return ok and v or nil
        end,
    }
end

local function qbClothingAdapter()
    return {
        system = 'qb-clothing',
        usesFirstCharEvent = true,
        hasStore = true,
        openCreator = function(_, cb)
            pcall(function() TriggerEvent('qb-clothes:client:CreateFirstCharacter') end)
            cb(nil, true)
        end,
        dress = function(ped, data)
            if data then pcall(function() TriggerEvent('qb-clothing:client:loadPlayerClothing', data, ped) end) end
        end,
        apply = function(data)
            if data then pcall(function() TriggerEvent('qb-clothing:client:loadPlayerClothing', data, PlayerPedId()) end) end
        end,
        getCurrent = function() return nil end,
    }
end

local function blAppearanceAdapter()
    return {
        system = 'bl_appearance',
        usesFirstCharEvent = Bridge.name == 'qb' or Bridge.name == 'qbox',
        hasStore = true,
        openCreator = function(_, cb)
            local completed = false
            local function finish(saved, aborted)
                if completed then return end
                completed = true
                cb(nil, saved == true, aborted == true)
            end
            local ok = pcall(function()
                exports.bl_appearance:InitialCreation(function() finish(true, false) end)
            end)
            if not ok then finish(false, true) end
        end,
        dress = function(ped, data)
            if data then pcall(function() exports.bl_appearance:SetPedAppearance(ped, data) end) end
        end,
        apply = function(data)
            if data then pcall(function() exports.bl_appearance:SetPlayerPedAppearance(data) end) end
        end,
        getCurrent = function()
            local ok, value = pcall(function() return exports.bl_appearance:GetPedAppearance(PlayerPedId()) end)
            return ok and value or nil
        end,
    }
end

local function freshEsxSkin(gender)
    local components
    TriggerEvent('skinchanger:getData', function(data) components = data end)
    if type(components) ~= 'table' then return nil end

    local minusOne = {
        helmet_1 = true, ears_1 = true, watches_1 = true,
        bracelets_1 = true, bodyb_1 = true, bodyb_3 = true,
    }
    local skin = {}
    for _, component in ipairs(components) do
        local name = component and component.name
        if type(name) == 'string' and name ~= '' then
            if name == 'sex' then
                skin[name] = gender == 1 and 1 or 0
            elseif name == 'face_md_weight' or name == 'skin_md_weight' then
                skin[name] = 50
            elseif minusOne[name] then
                skin[name] = -1
            else
                skin[name] = 0
            end
        end
    end
    skin.sex = gender == 1 and 1 or 0
    return skin
end

local function skinAdapter(hasMenu)
    return {
        system = hasMenu and 'esx_skin' or 'skinchanger',
        usesFirstCharEvent = false,
        hasStore = hasMenu,
        openCreator = function(gender, cb)
            if not hasMenu then
                cb(nil, false)
                return
            end

            local skin = freshEsxSkin(gender)
            if not skin then cb(nil, false) return end
            local loaded = false
            TriggerEvent('skinchanger:loadSkin', skin, function() loaded = true end)
            local deadline = GetGameTimer() + 10000
            while not loaded and GetGameTimer() < deadline do Wait(0) end
            if not loaded then cb(nil, false) return end

            local finished = false
            local function finish(saved, aborted)
                if finished then return end
                finished = true
                local current
                TriggerEvent('skinchanger:getSkin', function(value) current = value end)
                cb(current, saved, aborted)
            end
            local ok = pcall(function()
                TriggerEvent('esx_skin:openSaveableMenu', function() finish(true) end, function() finish(false) end)
            end)
            if not ok then finish(false, true) end
        end,
        dress = function(_, data)
            if data then pcall(function() TriggerEvent('skinchanger:loadSkin', data) end) end
        end,
        apply = function(data)
            if data then pcall(function() TriggerEvent('skinchanger:loadSkin', data) end) end
        end,
        getCurrent = function()
            local r
            pcall(function() TriggerEvent('skinchanger:getSkin', function(s) r = s end) end)
            return r
        end,
    }
end

local function nativeAdapter()
    return {
        system = 'native',
        usesFirstCharEvent = false,
        hasStore = false,
        openCreator = function(_, cb) cb(nil, true) end,
        dress = function(ped, _) if ped and ped > 0 then SetPedDefaultComponentVariation(ped) end end,
        apply = function(_) SetPedDefaultComponentVariation(PlayerPedId()) end,
        getCurrent = function() return nil end,
    }
end

local function detect()
    if has('illenium-appearance') then
        local qbFamily = Bridge.name == 'qb' or Bridge.name == 'qbox'
        return pedApp('illenium-appearance', {
            firstChar = qbFamily,
            hasStore = true,
            bucket = Bridge.name == 'esx',
        })
    end
    if has('qb-clothing') then return qbClothingAdapter() end
    if has('fivem-appearance') then return pedApp('fivem-appearance', { firstChar = false, hasStore = false }) end
    if has('esx_appearance') then return pedApp('esx_appearance', { firstChar = false, hasStore = false }) end
    if has('bl_appearance') then return blAppearanceAdapter() end
    if has('esx_skin') and has('skinchanger') then return skinAdapter(true) end
    if has('skinchanger') then return skinAdapter(false) end
    return nativeAdapter()
end

local A

function Appearance.get()
    if not A or A.system == 'native' or (A.system ~= 'native' and not has(A.system)) then
        local d = detect()
        if d.system ~= 'native' or not A then A = d end
        if A and A.system ~= 'native' and not has(A.system) then A = nativeAdapter() end
    end
    return A
end

function Appearance.system() return Appearance.get().system end
function Appearance.usesFirstCharEvent() return Appearance.get().usesFirstCharEvent == true end
function Appearance.hasStore() return Appearance.get().hasStore == true end

function Appearance.prepCreate(gender)
    local model = (gender == 1) and `mp_f_freemode_01` or `mp_m_freemode_01`
    local requested = pcall(function() lib.requestModel(model, 10000) end)
    if requested and HasModelLoaded(model) then
        SetPlayerModel(PlayerId(), model)
        SetModelAsNoLongerNeeded(model)
        local t = 0
        while GetEntityModel(PlayerPedId()) ~= model and t < 100 do Wait(0) t = t + 1 end
    end
    local ped = PlayerPedId()
    local c = Config.CreationScene
    if c then
        RequestCollisionAtCoord(c.x, c.y, c.z)
        SetEntityCoords(ped, c.x, c.y, c.z, false, false, false, false)
        SetEntityHeading(ped, c.w or 0.0)
    end
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetEntityVisible(ped, true, false)
    SetPedDefaultComponentVariation(ped)
    if gender == 1 then
        SetPedHeadBlendData(ped, 45, 21, 0, 20, 15, 0, 0.3, 0.1, 0.0, false)
    else
        SetPedHeadBlendData(ped, 0, 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, false)
    end
    return ped
end

function Appearance.openCreator(gender, cb)
    creatorEpoch = creatorEpoch + 1
    local epoch = creatorEpoch
    local completed = false
    local function finish(app, saved, aborted)
        if completed then return end
        completed = true
        if aborted and creatorActive == epoch then
            clearCreatorUi()
            resetIlleniumBucket()
        end
        if creatorActive == epoch then
            creatorActive = nil
            setAppearanceState(false)
        end
        if creatorEpoch ~= epoch then return end
        cb(app, saved)
    end
    CreateThread(function()
        Wait(500)
        if creatorEpoch ~= epoch then return end
        Appearance.prepCreate(gender)
        Wait(150)
        if creatorEpoch ~= epoch then return end
        if not IsScreenFadedIn() then
            DoScreenFadeIn(250)
            local deadline = GetGameTimer() + 3000
            while not IsScreenFadedIn() and GetGameTimer() < deadline do Wait(0) end
        end
        if not IsScreenFadedIn() then
            print('[jrmy_multichar] appearance editor refused: screen is still faded out')
            finish(nil, false)
            return
        end
        if IsPlayerSwitchInProgress() then pcall(function() StopPlayerSwitch() end) end
        if IsPlayerTeleportActive() then pcall(function() StopPlayerTeleport() end) end
        local readyDeadline = GetGameTimer() + 3000
        while (IsPlayerSwitchInProgress() or IsPlayerTeleportActive()) and GetGameTimer() < readyDeadline do
            Wait(0)
        end
        if IsPlayerSwitchInProgress() or IsPlayerTeleportActive() then
            print('[jrmy_multichar] appearance editor refused: a player switch/teleport is still active')
            finish(nil, false)
            return
        end
        local adapter = Appearance.get()
        creatorActive = epoch
        setAppearanceState(true)
        CreateThread(function()
            if creatorEpoch ~= epoch or creatorActive ~= epoch then return end
            local ok, err = pcall(adapter.openCreator, gender, finish)
            if not ok then
                print(('[jrmy_multichar] appearance editor failed: %s'):format(err))
                finish(nil, false, true)
            end
        end)

        local deadline = Config.AppearanceTimeout and Config.AppearanceTimeout > 0
            and (GetGameTimer() + Config.AppearanceTimeout) or nil
        local opened = false
        local openedByNui = false
        local openedByCamera = false
        local closedAt
        while not completed and creatorEpoch == epoch do
            Wait(250)
            if adapter.system ~= 'native' and GetResourceState(adapter.system) ~= 'started' then
                print(('[jrmy_multichar] appearance resource stopped during creation: %s'):format(adapter.system))
                finish(nil, false, true)
            else
                if IsNuiFocused() then
                    openedByNui = true
                    openedByCamera = false
                elseif not opened then
                    openedByCamera = not IsGameplayCamRendering()
                end
                opened = openedByNui or openedByCamera
                local stillOwned = (openedByNui and IsNuiFocused())
                    or (openedByCamera and not IsGameplayCamRendering())
                if opened and stillOwned then
                    opened = true
                    closedAt = nil
                elseif opened then
                    closedAt = closedAt or GetGameTimer()
                    if GetGameTimer() - closedAt >= 5000 then
                        print(('[jrmy_multichar] appearance editor closed without completing: %s'):format(adapter.system))
                        finish(nil, false, true)
                    end
                elseif deadline and GetGameTimer() >= deadline then
                    print(('[jrmy_multichar] appearance editor did not open in time: %s'):format(adapter.system))
                    finish(nil, false, true)
                end
            end
        end
    end)
end

function Appearance.trackFirstCharacter()
    creatorEpoch = creatorEpoch + 1
    local epoch = creatorEpoch
    creatorActive = epoch
    setAppearanceState(true)
    local adapter = Appearance.get()
    CreateThread(function()
        local opened = false
        local openedByNui = false
        local openedByCamera = false
        local closedAt
        local deadline = GetGameTimer() + math.max(3000, tonumber(Config.AppearanceTimeout) or 30000)
        while creatorEpoch == epoch and creatorActive == epoch do
            Wait(250)
            if adapter.system ~= 'native' and GetResourceState(adapter.system) ~= 'started' then
                print(('[jrmy_multichar] first-character appearance resource stopped: %s'):format(adapter.system))
                recoverCreatorPed()
                creatorActive = nil
                setAppearanceState(false)
                return
            end
            local nuiOwned = IsNuiFocused()
            local cameraOwned = not IsGameplayCamRendering()
            if nuiOwned then
                openedByNui = true
                openedByCamera = false
                opened = true
                closedAt = nil
            elseif not opened and cameraOwned then
                openedByCamera = true
                opened = true
            end

            if openedByNui and not nuiOwned and cameraOwned then
                closedAt = closedAt or GetGameTimer()
                if GetGameTimer() - closedAt >= 5000 then
                    print(('[jrmy_multichar] first-character appearance editor left a camera active: %s'):format(adapter.system))
                    recoverCreatorPed()
                    creatorActive = nil
                    setAppearanceState(false)
                    return
                end
            elseif (openedByNui and not nuiOwned and not cameraOwned)
                or (openedByCamera and not cameraOwned) then
                creatorActive = nil
                setAppearanceState(false)
                return
            elseif not opened and GetGameTimer() >= deadline then
                print(('[jrmy_multichar] first-character appearance editor did not open: %s'):format(adapter.system))
                recoverCreatorPed()
                creatorActive = nil
                setAppearanceState(false)
                return
            end
        end
    end)
end

function Appearance.cancelPending(preserveMarker)
    local wasActive = creatorActive ~= nil
    creatorEpoch = creatorEpoch + 1
    creatorActive = nil
    resetIlleniumBucket()
    if wasActive then clearCreatorUi() end
    if preserveMarker ~= true then setAppearanceState(false) end
    return wasActive
end

function Appearance.dress(ped, envelope)
    local a = Appearance.get()
    local data = envelope and (envelope.data or envelope) or nil
    a.dress(ped, data)
end

function Appearance.apply(envelope)
    local a = Appearance.get()
    local data = envelope and (envelope.data or envelope) or nil
    a.apply(data)
end

function Appearance.envelope(data)
    return { system = Appearance.system(), data = data }
end
