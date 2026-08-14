Config = {}

-- Framework: auto, esx, qb o qbox.
Config.Framework = 'auto'

-- Prefijo de personajes en ESX.
Config.EsxPrefix = 'char'

-- Idioma de la interfaz: es o en.
Config.Locale = 'es'

-- Cantidad de ranuras disponibles.
Config.DefaultSlots = 3
Config.MaxSlots = 8

-- Niveles de ranuras mediante ACE.
Config.SlotTiers = { 3, 4, 5, 6, 8 }

-- Enlace de la tienda para comprar ranuras.
Config.StoreUrl = ''

-- Modelos para personajes nuevos.
Config.PedModels = {
    male = 'mp_m_freemode_01',
    female = 'mp_f_freemode_01',
}

-- Aparición de emergencia.
Config.DefaultSpawn = vector4(-1035.71, -2731.87, 12.86, 0.0)

-- Escenas del selector.
Config.Scenes = {
    {
        ped = vector4(969.25, 72.61, 116.18, 276.55),
        cam = vector4(972.2, 72.9, 116.68, 97.27),
        weather = 'EXTRASUNNY',
        clock = { h = 11, m = 0 },
    },
    {
        ped = vector4(1104.49, 195.9, -49.44, 44.22),
        cam = vector4(1102.29, 198.14, -48.86, 225.07),
        weather = 'CLEAR',
        clock = { h = 15, m = 0 },
    },
}

-- Lugar para editar la apariencia.
Config.CreationScene = vector4(-1040.0, -2744.0, 21.36, 240.0)

-- Primera aparición del personaje.
Config.FirstSpawn = vector4(-1037.66, -2737.79, 20.16, 328.0)

-- Datos para crear personajes.
Config.Create = {
    minNameLength = 2,
    maxNameLength = 24,
    askNationality = true,
    askDateOfBirth = true,
    defaultNationality = 'No especificada',
    defaultDateOfBirth = '2000-01-01',
    defaultHeight = 180,
}

-- Permite eliminar personajes.
Config.AllowDelete = true

-- Confirmación: peel o modal.
Config.DeleteMode = 'peel'

-- Estilos visuales disponibles.
Config.Vibes = { 'rose-hot', 'lilac', 'mint', 'butter', 'sky', 'peach' }
Config.Emblems = { 'flower', 'heart', 'star', 'moon', 'sparkle' }

-- Sonidos de la interfaz.
Config.Sounds = true

-- Esperas del servidor en milisegundos.
Config.Cooldowns = {
    fetch = 500,
    select = 250,
    create = 2000,
    delete = 2000,
    preview = 100,
    appearance = 100,
    saveAppearance = 1000,
    meta = 500,
    sync = 500,
}

-- Tiempos máximos en milisegundos.
Config.OperationTimeout = 60000
Config.AppearanceTimeout = 30000
Config.AppearanceSaveTimeout = 3600000
Config.SpawnHandoffReadyTimeout = 30000
Config.SpawnHandoffLostTimeout = 10000
Config.DeleteConfirmationTimeout = 35000

-- Tamaño máximo de apariencia en bytes.
Config.MaxAppearanceSize = 65536
