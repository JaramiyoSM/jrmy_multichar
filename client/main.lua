local isOpen = false
local roster = {}
local focusGen = 0
local transitioning = false
local selectorEpoch = 0
local operationId = 0
local operationKind = nil
local operationOrigin = nil
local allowedSlots = Config.DefaultSlots
local operationTimeoutHandler
local fetchGeneration = 0
local previewCache = {}
local spawnManagerModified = false

local function restoreSpawnManager()
    if not spawnManagerModified or GetResourceState('spawnmanager') ~= 'started' then return end
    local ok = pcall(function() exports.spawnmanager:setAutoSpawn(true) end)
    if ok then spawnManagerModified = false end
end

local function defaultVibe()
    return type(Config.Vibes) == 'table' and Config.Vibes[1] or 'rose-hot'
end

local function defaultEmblem()
    return type(Config.Emblems) == 'table' and Config.Emblems[1] or 'flower'
end

local function setTransitionState(enabled)
    pcall(function()
        LocalPlayer.state:set('jrmyMulticharTransition', enabled == true, false)
    end)
end

local function armOperationTimeout(id, kind)
    local timeout = tonumber(Config.OperationTimeout) or 60000
    if timeout <= 0 then return end
    CreateThread(function()
        Wait(timeout)
        if operationTimeoutHandler then operationTimeoutHandler(id, kind) end
    end)
end

local function beginOperation(kind)
    if not isOpen or transitioning then return nil end
    operationId = operationId + 1
    operationKind = kind
    operationOrigin = kind
    transitioning = true
    setTransitionState(true)
    armOperationTimeout(operationId, kind)
    return operationId
end

local function operationCurrent(id)
    return id ~= nil and operationKind ~= nil and operationId == id
end

local function claimOperation(id, expected, nextKind)
    if not operationCurrent(id) or operationKind ~= expected then return false end
    operationKind = nextKind
    if nextKind == 'spawning' then armOperationTimeout(id, nextKind) end
    return true
end

local function endOperation(id)
    if id and not operationCurrent(id) then return end
    operationKind = nil
    operationOrigin = nil
    transitioning = false
    setTransitionState(false)
    MC_Send({ action = 'busyOff' })
end

local function invalidateOperations()
    operationId = operationId + 1
    operationKind = nil
    operationOrigin = nil
    transitioning = false
    setTransitionState(false)
end

local function localError(id, message)
    if id and not operationCurrent(id) then return end
    endOperation(id)
    MC_Send({ action = 'toast', text = message or Bridge.T('db_error') })
end

local function validNui(data)
    return type(data) == 'table' and tonumber(data.session) == selectorEpoch
end

local function responseCurrent(request, operation)
    if request ~= nil and request ~= selectorEpoch then return false end
    if operation ~= nil then
        if not operationCurrent(operation) then return false end
        if operationKind ~= 'select' and operationKind ~= 'create' and operationKind ~= 'delete' then return false end
    end
    return true
end

local function alreadyLoggedIn()
    local state = LocalPlayer.state
    if state and state.isLoggedIn ~= nil and (Bridge.name == 'qb' or Bridge.name == 'qbox') then
        return state.isLoggedIn == true
    end
    if Bridge.name == 'qbox' then
        local ok, key = pcall(CFW.currentCharacterKey)
        return ok and type(key) == 'string' and key ~= ''
    elseif Bridge.name == 'qb' then
        local ok, data = pcall(function()
            local core = exports['qb-core']:GetCoreObject()
            return core.Functions.GetPlayerData()
        end)
        return ok and type(data) == 'table' and type(data.citizenid) == 'string' and data.citizenid ~= ''
    elseif Bridge.name == 'esx' then
        local ok, esx = pcall(function() return exports['es_extended']:getSharedObject() end)
        return ok and esx and esx.PlayerLoaded == true
    end
    return false
end

local function pickScene()
    if Config.Scenes and #Config.Scenes > 0 then
        return Config.Scenes[math.random(#Config.Scenes)]
    end
    return nil
end

local function keyOf(slot)
    for _, c in ipairs(roster) do
        if c.slot == slot then return c.key, c end
    end
    return nil
end

local function qboxBuild(epoch, expectedOperation, expectedFetch)
    local chars, count = CFW.getCharacters()
    if not isOpen or selectorEpoch ~= epoch or fetchGeneration ~= expectedFetch then return end
    chars = chars or {}
    local keys = {}
    for _, c in ipairs(chars) do keys[#keys + 1] = c.citizenid end
    local meta = {}
    local ok, res = pcall(function() return lib.callback.await('jrmy_multichar:cb:meta', false, keys) end)
    if not isOpen or selectorEpoch ~= epoch or fetchGeneration ~= expectedFetch then return end
    local serverSlots = Config.DefaultSlots
    if ok and type(res) == 'table' then
        if type(res.characters) == 'table' then
            meta = res.characters
            serverSlots = tonumber(res.slots) or serverSlots
        else
            meta = res
        end
    end
    roster = {}
    local pending, used = {}, {}
    for index, c in ipairs(chars) do
        local ci = c.charinfo or {}
        local m = meta[c.citizenid] or {}
        local slot = tonumber(m.slot)
        if not Util.isIntInRange(slot, 1, Config.MaxSlots) or used[slot] then slot = nil end
        if slot then used[slot] = true end
        pending[#pending + 1] = {
            index = index, character = c, info = ci, meta = m, slot = slot,
        }
    end
    local function freeSlot()
        for slot = 1, Config.MaxSlots do
            if not used[slot] then used[slot] = true return slot end
        end
    end
    for _, row in ipairs(pending) do
        local c, ci, m = row.character, row.info, row.meta
        local slot = row.slot
        if not slot then
            local preferred = tonumber(ci.cid)
            if Util.isIntInRange(preferred, 1, Config.MaxSlots) and not used[preferred] then
                slot = preferred
                used[slot] = true
            else
                slot = freeSlot()
            end
        end
        if slot then roster[#roster + 1] = {
            slot = slot, key = c.citizenid,
            firstname = ci.firstname, lastname = ci.lastname,
            gender = tonumber(ci.gender) or 0, dob = ci.birthdate, nationality = ci.nationality,
            job = c.job and (c.job.label or c.job.name) or nil,
            cash = c.money and c.money.cash, bank = c.money and c.money.bank,
            vibe = Util.inList(Config.Vibes, m.vibe) and m.vibe or defaultVibe(),
            emblem = Util.inList(Config.Emblems, m.emblem) and m.emblem or defaultEmblem(),
            playtime = m.playtime, last_seen = m.last_seen,
            position = c.position,
        } end
    end
    table.sort(roster, function(a, b) return (a.slot or 99) < (b.slot or 99) end)
    allowedSlots = math.max(1, math.min(
        tonumber(count) or Config.DefaultSlots,
        serverSlots,
        Config.MaxSlots
    ))
    allowedSlots = math.min(allowedSlots, Config.MaxSlots)
    MC_Send({ action = 'data', characters = roster, slots = allowedSlots, hardMax = Config.MaxSlots })
    if expectedOperation and operationCurrent(expectedOperation) and operationKind == 'delete' then
        endOperation(expectedOperation)
    end
end

local function fetch(expectedOperation)
    if not isOpen then return end
    local epoch = selectorEpoch
    fetchGeneration = fetchGeneration + 1
    local request = fetchGeneration
    MC_Send({ action = 'loading' })
    if CFW.clientDriven() then
        CreateThread(function()
            local ok, err = pcall(qboxBuild, epoch, expectedOperation, request)
            if not ok then
                print(('[jrmy_multichar] Qbox roster failed: %s'):format(err))
                if isOpen and selectorEpoch == epoch and fetchGeneration == request then
                    if expectedOperation and operationCurrent(expectedOperation) and operationKind == 'delete' then
                        endOperation(expectedOperation)
                    end
                    MC_Send({ action = 'error', text = Bridge.T('db_error') })
                end
            end
        end)
    else
        TriggerServerEvent('jrmy_multichar:fetch', epoch, expectedOperation, request)
    end
end

local function closeSelector(keepFrozen)
    if not isOpen then return end
    isOpen = false
    selectorEpoch = selectorEpoch + 1
    fetchGeneration = fetchGeneration + 1
    focusGen = focusGen + 1
    MC_Send({ action = 'close' })
    MC_Focus(false)
    Scene.stop(keepFrozen)
end

local function openSelector()
    if isOpen then return end
    if CFW.cancelExternalHandoff then CFW.cancelExternalHandoff(true) end
    Appearance.cancelPending()
    invalidateOperations()
    selectorEpoch = selectorEpoch + 1
    local epoch = selectorEpoch
    isOpen = true
    previewCache = {}
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    local sceneReady = Scene.start(pickScene())
    if sceneReady ~= true then
        if isOpen and selectorEpoch == epoch then
            isOpen = false
            selectorEpoch = selectorEpoch + 1
            focusGen = focusGen + 1
            MC_Focus(false)
            Scene.recover(true)
            print('[jrmy_multichar] selector scene failed to start; state was safely restored')
        end
        return false
    end
    MC_Send({
        action = 'open',
        session = selectorEpoch,
        locale = Config.Locale,
        config = {
            storeUrl = type(Config.StoreUrl) == 'string' and Config.StoreUrl:match('^https?://') and Config.StoreUrl or '',
            maxSlots = Config.MaxSlots,
            deleteMode = Config.DeleteMode,
            allowDelete = Config.AllowDelete,
            sounds = Config.Sounds,
            create = Config.Create,
            vibes = Config.Vibes,
            emblems = Config.Emblems,
        },
    })
    MC_Focus(true)
    fetch()
    focusGen = focusGen + 1
    local g = focusGen
    CreateThread(function()
        local n = 0
        while isOpen and focusGen == g and n < 6 do
            Wait(300)
            if isOpen and focusGen == g then SetNuiFocus(true, true) end
            n = n + 1
        end
    end)
    return true
end

local function doSpawn(key, isNew, character, op)
    if op then
        if not operationCurrent(op) then return false end
        if operationKind ~= 'spawning' then
            local expected = isNew and 'creating' or 'select'
            if not claimOperation(op, expected, 'spawning') then return false end
        end
    end
    local ok, spawned = pcall(CFW.spawn, key, isNew, character)
    if not ok or spawned ~= true then
        print(('[jrmy_multichar] spawn handoff failed: %s'):format(ok and 'returned false' or spawned))
        local recovered, recoveryResult = pcall(CFW.recoverSpawn, character)
        if not recovered or recoveryResult ~= true then Scene.recover(true) end
        endOperation(op)
        return false
    end
    endOperation(op)
    return true
end

local function finishCreation(gender, slot, key, op)
    if op and not claimOperation(op, 'create', 'creating') then return end
    closeSelector(false)
    if Appearance.usesFirstCharEvent() then
        doSpawn(key, true, nil, op)
    else
        if not Scene.toCreation() then
            print('[jrmy_multichar] creation scene could not be made visible; continuing with recovery safeguards')
        end
        if op and not operationCurrent(op) then return end
        operationKind = 'appearance'
        local completed = false
        Appearance.openCreator(gender, function(app, saved)
            if completed or (op and not operationCurrent(op)) then return end
            completed = true
            if app and not saved and slot then
                TriggerServerEvent('jrmy_multichar:saveAppearance', slot, Appearance.envelope(app))
            end
            local ok, spawned = pcall(CFW.finishDirectSpawn, app)
            if not ok or spawned ~= true then
                print(('[jrmy_multichar] post-creation spawn failed: %s'):format(ok and 'returned false' or spawned))
                local recovered, recoveryResult = pcall(CFW.recoverSpawn)
                if not recovered or recoveryResult ~= true then Scene.recover(true) end
            end
            Appearance.cancelPending()
            endOperation(op)
        end)
    end
end

operationTimeoutHandler = function(id, kind)
    if not operationCurrent(id) or operationKind ~= kind then return end
    local origin = operationOrigin
    operationKind = 'recovering'
    print(('[jrmy_multichar] %s operation timed out; attempting safe recovery'):format(kind))

    if kind == 'delete' then
        endOperation(id)
        if isOpen then
            MC_Send({ action = 'toast', text = Bridge.T('operation_timeout') })
            fetch()
        end
        return
    end

    local ok, key = pcall(CFW.currentCharacterKey)
    if ok and type(key) == 'string' and key ~= '' then
        closeSelector(false)
        local recovered, result = pcall(CFW.recoverSpawn)
        Appearance.cancelPending()
        if recovered and result == true and origin == 'create' and Appearance.usesFirstCharEvent() then
            if Appearance.trackFirstCharacter then Appearance.trackFirstCharacter() end
            TriggerEvent('qb-clothes:client:CreateFirstCharacter')
        elseif not recovered or result ~= true then
            Scene.recover(true)
        end
        endOperation(id)
        return
    end

    endOperation(id)
    if isOpen then
        MC_Send({ action = 'toast', text = Bridge.T('operation_timeout') })
        fetch()
    else
        Scene.recover(true)
    end
end

RegisterNetEvent('jrmy_multichar:roster', function(d)
    if not isOpen then return end
    if d.request and d.request ~= selectorEpoch then return end
    if d.operation and not operationCurrent(d.operation) then return end
    if d.fetch and d.fetch ~= fetchGeneration then return end
    roster = d.characters or {}
    allowedSlots = math.min(tonumber(d.slots) or Config.DefaultSlots, Config.MaxSlots)
    MC_Send({ action = 'data', characters = roster, slots = d.slots, hardMax = d.hardMax })
    if d.operation and operationKind == 'delete' then endOperation(d.operation) end
end)

RegisterNetEvent('jrmy_multichar:error', function(code, request, operation, responseFetch)
    if not responseCurrent(request, operation) then return end
    if responseFetch and responseFetch ~= fetchGeneration then return end
    if operation then endOperation(operation) end
    if not isOpen then
        Scene.recover(true)
        return
    end
    MC_Send({ action = 'error', text = Bridge.T(code or 'db_error') })
end)

RegisterNetEvent('jrmy_multichar:toast', function(text, code, request, operation)
    if not responseCurrent(request, operation) then return end
    if isOpen and operation and code ~= 'delete_ok' then endOperation(operation) end
    MC_Send({ action = 'toast', text = text })
end)

RegisterNetEvent('jrmy_multichar:appearance', function(d)
    if not isOpen then return end
    if d.request and d.request ~= focusGen then return end
    local key, c = keyOf(d.slot)
    if d.key and key ~= d.key then return end
    local model = CFW.safeModel(d.model, c and c.gender or 0)
    Scene.dress(model, d.envelope)
end)

RegisterNetEvent('jrmy_multichar:selected', function(d)
    if type(d) ~= 'table' or not responseCurrent(d.request, d.operation) then return end
    local op = operationKind == 'select' and operationId or beginOperation('select')
    if not op then return end
    local character
    if d and d.slot then
        local ignored
        ignored, character = keyOf(d.slot)
    end
    if character and character.disabled then localError(op, Bridge.T('character_disabled')) return end
    closeSelector(false)
    if d and d.key then doSpawn(d.key, false, character, op) else localError(op) end
end)

RegisterNetEvent('jrmy_multichar:created', function(d)
    if type(d) ~= 'table' or not responseCurrent(d.request, d.operation) then return end
    local op = operationKind == 'create' and operationId or beginOperation('create')
    if not op then return end
    finishCreation(d.gender, d.slot, d.key, op)
end)

RegisterNUICallback('focus', function(data, cb)
    cb('ok')
    if not isOpen or transitioning or not validNui(data) then return end
    local slot = data and data.slot
    if not slot then return end
    focusGen = focusGen + 1
    local request = focusGen
    local epoch = selectorEpoch
    if CFW.clientDriven() then
        local key, c = keyOf(slot)
        if key then
            CreateThread(function()
                Wait(100)
                if not isOpen or selectorEpoch ~= epoch or focusGen ~= request or keyOf(slot) ~= key then return end
                local cached = previewCache[key]
                local ok, model, appData = true, cached and cached.model, cached and cached.data
                local envelope = cached and cached.envelope
                if not cached then
                    ok, model, appData = pcall(CFW.getPreview, key, c and c.gender or 0)
                end
                if not ok or not isOpen or selectorEpoch ~= epoch or focusGen ~= request then return end
                local current = keyOf(slot)
                if current ~= key then return end
                envelope = envelope or (appData and { data = appData } or nil)
                if not envelope then
                    local storedOk, stored = pcall(function()
                        return lib.callback.await('jrmy_multichar:cb:appearance', false, key)
                    end)
                    if storedOk and type(stored) == 'table' then envelope = stored end
                end
                if not isOpen or selectorEpoch ~= epoch or focusGen ~= request or keyOf(slot) ~= key then return end
                local data = envelope and (envelope.data or envelope) or nil
                if type(data) == 'table' and data.model ~= nil then
                    model = CFW.safeModel(data.model, c and c.gender or 0)
                end
                previewCache[key] = { model = model, data = appData, envelope = envelope }
                Scene.dress(model, envelope)
            end)
        end
    else
        CreateThread(function()
            Wait(100)
            if isOpen and selectorEpoch == epoch and focusGen == request and keyOf(slot) then
                TriggerServerEvent('jrmy_multichar:getAppearance', slot, request)
            end
        end)
    end
end)

RegisterNUICallback('rotate', function(data, cb)
    cb('ok')
    if not isOpen or transitioning or not validNui(data) then return end
    local delta = tonumber(data and data.delta)
    if not delta or delta ~= delta then return end
    Scene.rotate(math.max(-45.0, math.min(45.0, delta)))
end)

RegisterNUICallback('select', function(data, cb)
    cb('ok')
    if not isOpen or transitioning or not validNui(data) then return end
    local slot = data and data.slot
    if not Util.isIntInRange(slot, 1, Config.MaxSlots) then
        MC_Send({ action = 'busyOff' })
        return
    end
    local op = beginOperation('select')
    if not op then return end
    if CFW.clientDriven() then
        local key, c = keyOf(slot)
        if not key then localError(op, Bridge.T('char_not_found')) return end
        if c and c.disabled then localError(op, Bridge.T('character_disabled')) return end
        CreateThread(function()
            local preparedOk, selectToken = pcall(function()
                return lib.callback.await('jrmy_multichar:cb:qboxPrepareLoad', false, key)
            end)
            if not operationCurrent(op) or operationKind ~= 'select' then return end
            if not preparedOk or type(selectToken) ~= 'string' or selectToken == '' then
                localError(op, Bridge.T('invalid_request'))
                return
            end
            local ok, loaded = pcall(CFW.load, key, selectToken)
            if not operationCurrent(op) or operationKind ~= 'select' then return end
            if not ok or loaded ~= true then
                local activeOk, activeKey = pcall(CFW.currentCharacterKey)
                if activeOk and activeKey == key then
                    TriggerServerEvent('jrmy_multichar:markSeen', key)
                    closeSelector(false)
                    doSpawn(key, false, c, op)
                    return
                end
                localError(op)
                return
            end
            TriggerServerEvent('jrmy_multichar:markSeen', key)
            closeSelector(false)
            doSpawn(key, false, c, op)
        end)
    else
        TriggerServerEvent('jrmy_multichar:select', slot, selectorEpoch, op)
    end
end)

RegisterNUICallback('create', function(data, cb)
    cb('ok')
    if not isOpen or transitioning or not validNui(data) then return end
    if not Util.isIntInRange(data.slot, 1, allowedSlots) or keyOf(data.slot) then
        MC_Send({ action = 'busyOff' })
        return
    end
    local firstname = Util.cleanName(data.firstname, Config.Create.minNameLength, Config.Create.maxNameLength)
    local lastname = Util.cleanName(data.lastname, Config.Create.minNameLength, Config.Create.maxNameLength)
    local nationality = Util.cleanText(
        type(data.nationality) == 'string' and data.nationality ~= '' and data.nationality
            or Config.Create.defaultNationality,
        48
    )
    local birthdate = type(data.dob) == 'string' and data.dob ~= '' and data.dob
        or Config.Create.defaultDateOfBirth
    local gender = tonumber(data.gender)
    if not firstname or not lastname or not nationality or not Util.isDate(birthdate)
        or (gender ~= 0 and gender ~= 1) then
        MC_Send({ action = 'busyOff' })
        MC_Send({ action = 'toast', text = Bridge.T('invalid_request') })
        return
    end
    data.firstname = firstname
    data.lastname = lastname
    data.nationality = nationality
    data.dob = birthdate
    data.gender = gender
    local op = beginOperation('create')
    if not op then return end
    if CFW.clientDriven() then
        CreateThread(function()
            local preparedOk, createToken = pcall(function()
                return lib.callback.await('jrmy_multichar:cb:qboxPrepareCreate', false, data.slot)
            end)
            if not operationCurrent(op) or operationKind ~= 'create' then return end
            if not preparedOk or type(createToken) ~= 'string' or createToken == '' then
                localError(op, Bridge.T('invalid_request'))
                return
            end
            local ok, key, _, sessionCreated = pcall(CFW.create, {
                firstname = firstname, lastname = lastname,
                nationality = nationality,
                gender = gender,
                birthdate = birthdate,
                cid = data.slot,
            }, createToken)
            if not operationCurrent(op) or operationKind ~= 'create' then return end
            if not ok then
                key = CFW.currentCharacterKey()
                sessionCreated = key ~= nil
            end
            if not key and not sessionCreated then
                localError(op)
                return
            end
            if key then
                local metaOk, saved = pcall(function()
                    return lib.callback.await('jrmy_multichar:cb:saveMeta', false,
                        createToken, key, data.slot, data.vibe, data.emblem)
                end)
                if not metaOk or saved ~= true then
                    print('[jrmy_multichar] character exists, but its visual-slot metadata could not be saved; it will be reconciled next login')
                end
            else
                print('[jrmy_multichar] Qbox created the character but did not expose its citizenid; completing spawn to prevent a duplicate login')
            end
            if not operationCurrent(op) or operationKind ~= 'create' then return end
            finishCreation(data.gender, data.slot, key, op)
        end)
    else
        TriggerServerEvent('jrmy_multichar:create', data, selectorEpoch, op)
    end
end)

RegisterNUICallback('delete', function(data, cb)
    cb('ok')
    if not isOpen or transitioning or not validNui(data) then return end
    if not Config.AllowDelete then
        MC_Send({ action = 'busyOff' })
        MC_Send({ action = 'toast', text = Bridge.T('invalid_request') })
        return
    end
    local slot = data and data.slot
    if not Util.isIntInRange(slot, 1, Config.MaxSlots) then
        MC_Send({ action = 'busyOff' })
        return
    end
    local op = beginOperation('delete')
    if not op then return end
    fetchGeneration = fetchGeneration + 1
    if CFW.clientDriven() then
        local key, character = keyOf(slot)
        if not key then localError(op, Bridge.T('char_not_found')) return end
        if character and character.disabled then localError(op, Bridge.T('character_disabled')) return end
        CreateThread(function()
            local ok, deleted = pcall(CFW.delete, key)
            if not operationCurrent(op) or operationKind ~= 'delete' then return end
            if not ok or deleted ~= true then
                localError(op)
                return
            end
            if not operationCurrent(op) or operationKind ~= 'delete' then return end
            fetch(op)
        end)
    else
        TriggerServerEvent('jrmy_multichar:delete', slot, selectorEpoch, op)
    end
end)

RegisterNUICallback('retry', function(data, cb)
    cb('ok')
    if not isOpen or not validNui(data) then return end
    invalidateOperations()
    fetch()
end)

RegisterNUICallback('buySlot', function(_, cb)
    cb('ok')
end)

RegisterNetEvent('qbx_core:client:playerLoggedOut', function()
    Appearance.cancelPending()
    Scene.recover(true)
    openSelector()
end)

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    TriggerServerEvent('jrmy_multichar:syncActive')
    if transitioning then return end
    if isOpen then closeSelector(false) end
end)

RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
    if Bridge.name == 'qbox' then return end
    Appearance.cancelPending()
    Scene.recover(true)
    openSelector()
end)

RegisterNetEvent('esx:onPlayerLogout', function()
    Appearance.cancelPending()
    Scene.recover(true)
    openSelector()
end)

RegisterNetEvent('esx:playerLoaded', function()
    TriggerServerEvent('jrmy_multichar:syncActive')
end)

AddEventHandler('onClientResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    math.randomseed(GetGameTimer())
    if GetResourceState('spawnmanager') == 'started' then
        local ok = pcall(function() exports.spawnmanager:setAutoSpawn(false) end)
        spawnManagerModified = ok
    end
    CreateThread(function()
        local t = 0
        while not NetworkIsPlayerActive(PlayerId()) and t < 300 do Wait(100) t = t + 1 end
        if not Bridge.wait(10000) then
            print('[jrmy_multichar] no supported framework is running')
            Scene.recover(true)
            restoreSpawnManager()
            return
        end
        print(('[jrmy_multichar] framework: %s | appearance: %s'):format(Bridge.name or 'none', Appearance.system() or 'none'))
        local state = LocalPlayer.state
        local interruptedHandoff = state and state.jrmyMulticharHandoff == true
        local interruptedTransition = state and state.jrmyMulticharTransition == true
        local interruptedAppearance = state and state.jrmyMulticharAppearance == true
        if alreadyLoggedIn() then
            TriggerServerEvent('jrmy_multichar:syncActive')
            if interruptedHandoff or interruptedTransition or interruptedAppearance then
                if interruptedAppearance and not interruptedHandoff and not interruptedTransition then
                    Scene.recover(true)
                else
                    local ok, recovered = pcall(CFW.recoverSpawn)
                    if not ok or recovered ~= true then Scene.recover(true) end
                end
                Appearance.cancelPending()
                setTransitionState(false)
            end
            return
        end
        Wait(500)
        openSelector()
    end)
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    local handoffWasActive = CFW.cancelExternalHandoff and CFW.cancelExternalHandoff(false, true) or false
    local editorWasActive = Appearance.cancelPending(true)
    if isOpen or editorWasActive or (transitioning and not handoffWasActive) then Scene.recover(true) end
    if not handoffWasActive then MC_Focus(false) end
    restoreSpawnManager()
end)
