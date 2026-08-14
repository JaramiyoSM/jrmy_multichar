Bridge = Bridge or {}
Locales = Locales or {}

local function resolve()
    local forced = Config.Framework
    if forced ~= 'auto' then
        local resources = { esx = 'es_extended', qb = 'qb-core', qbox = 'qbx_core' }
        local resource = resources[forced]
        if resource and GetResourceState(resource) == 'started' then return forced end
        return 'standalone'
    end
    if GetResourceState('qbx_core') == 'started' then return 'qbox' end
    if GetResourceState('qb-core') == 'started' then return 'qb' end
    if GetResourceState('es_extended') == 'started' then return 'esx' end
    return 'standalone'
end

Bridge.name = resolve()

CreateThread(function()
    local tries = 0
    while Bridge.name == 'standalone' and tries < 100 do
        Wait(100)
        Bridge.name = resolve()
        tries = tries + 1
    end
end)

function Bridge.wait(timeout)
    local elapsed = 0
    timeout = timeout or 10000
    while Bridge.name == 'standalone' and elapsed < timeout do
        Wait(100)
        Bridge.name = resolve()
        elapsed = elapsed + 100
    end
    return Bridge.name ~= 'standalone'
end

function Bridge.T(key, ...)
    local pack = Locales[Config.Locale] or Locales.en or {}
    local str = pack[key] or (Locales.en and Locales.en[key]) or key
    if select('#', ...) > 0 then
        return string.format(str, ...)
    end
    return str
end
