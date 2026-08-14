fx_version 'cerulean'
game 'gta5'

name 'jrmy_multichar'
author 'Jaramiyo'
version '1.2.1'
description 'Premium cute cacao + rose multicharacter for FiveM (ESX, QBCore, Qbox)'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'locales/*.lua',
    'shared/util.lua',
    'shared/bridge.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'bridge/esx.lua',
    'bridge/qb.lua',
    'server/main.lua',
    'server/playtime.lua',
}

client_scripts {
    'bridge/appearance.lua',
    'client/framework.lua',
    'client/scene.lua',
    'client/nui.lua',
    'client/main.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
    'html/synth.js',
    'html/es.json',
    'html/en.json',
    'html/fonts/*.woff2',
    'html/assets/*.webp',
}

dependencies {
    '/onesync',
    'oxmysql',
    'ox_lib',
}
