# jrmy_multichar ✿

**Current release: 1.2.1**

Multicharacter selector for FiveM with a cacao-and-rose interface, live ped
preview, visual character slots, playtime, last-seen information and a guided
creation flow. It supports ESX Legacy, QBCore and Qbox through one bridge.

## Features

- ESX Legacy, QBCore and Qbox support with automatic framework detection.
- Live 3D preview using the character model and saved appearance when available.
- Random configurable selector scenes, weather and clock.
- Character-specific vibe colors and emblems.
- Playtime, last seen, job, cash and bank details when supplied by the framework.
- Configurable slots through defaults, ACE tiers and per-license database grants on ESX and QBCore; Qbox keeps its own server limit authoritative.
- Optional store link for locked slots.
- Spanish and English interface files.
- Keyboard, mouse and drag-to-rotate controls.
- Server-side ownership, slot and payload validation for character operations.
- Recovery timeouts for framework, appearance and external spawn handoffs.

## Requirements

- A current FiveM server artifact with OneSync enabled.
- [oxmysql](https://github.com/overextended/oxmysql).
- [ox_lib](https://github.com/overextended/ox_lib).
- One framework: `es_extended`, `qb-core` or `qbx_core`.
- An appearance resource is recommended. The supported detection order is:
  `illenium-appearance`, `qb-clothing`, `fivem-appearance`, `esx_appearance`,
  `bl_appearance`, `esx_skin` with `skinchanger`, then `skinchanger` alone.

Enable OneSync in `server.cfg`:

```cfg
set onesync on
```

Without an appearance resource, the selector uses freemode peds with default
components. `skinchanger` alone can apply a saved skin but does not provide a
character creator; pair it with `esx_skin` when a creation menu is required.

## Installation

1. Copy `jrmy_multichar` into the server resources directory.
2. Enable OneSync and configure the selected framework as described below.
3. Open `config.lua` and review the framework, locale, slots, scenes and spawn
   coordinates.
4. Start the resource after oxmysql, ox_lib, the framework, the optional spawn
   resource and the appearance resource.
5. Restart the server. A restart of only this resource is also recovered safely
   for connected players.

The `jrmy_characters` and `jrmy_multichar_slots` tables are created at startup.
`sql/install.sql` is provided for manual installation and fresh databases.

Example Qbox order:

```cfg
ensure oxmysql
ensure ox_lib
ensure qbx_core
ensure qbx_spawn
ensure illenium-appearance
ensure jrmy_multichar
```

Example QBCore order:

```cfg
ensure oxmysql
ensure ox_lib
ensure qb-core
ensure qb-spawn
ensure illenium-appearance
ensure jrmy_multichar
```

Example ESX order:

```cfg
ensure oxmysql
ensure ox_lib
ensure es_extended
ensure skinchanger
ensure esx_skin
ensure jrmy_multichar
```

Omit optional resources that are not part of the server.

## Framework setup

Only one character selector may run. Disable the framework's stock selector or
it will compete with JRMY during login and logout.

### Qbox

Use a current `qbx_core` release. In `qbx_core/config/client.lua`, edit the
existing `characters` table:

```lua
characters = {
    useExternalCharacters = true,
}
```

Keep the other existing keys in that table. `useExternalCharacters = true`
disables Qbox's built-in selector and hands character management to JRMY.

Character limits remain configured in `qbx_core/config/server.lua`:

```lua
characters = {
    playersNumberOfCharacters = {
        ['license2:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'] = 5,
    },
    defaultNumberOfCharacters = 3,
}
```

For Qbox, `qbx_core` is the authority that permits character creation. JRMY
also limits the slots shown by the lowest of:

- Qbox's `defaultNumberOfCharacters` or matching
  `playersNumberOfCharacters` value.
- The JRMY entitlement from an ACE tier, `jrmy_multichar_slots`, or
  `Config.DefaultSlots`.
- `Config.MaxSlots`.

Existing characters are still shown. Keep the Qbox limit at or below the JRMY
entitlement. When granting more Qbox slots, update both values and keep
`Config.MaxSlots` high enough. A higher Qbox limit can still be reached through
Qbox's own public server callback, outside JRMY's interface.
Qbox's `enableDeleteButton` controls its built-in selector; JRMY uses
`Config.AllowDelete` instead.

JRMY uses Qbox's `getCharacters`, `getPreviewPedData`, `loadCharacter` and
`createCharacter` callbacks. Deletion uses the server-side `DeleteCharacter`
export and waits for the framework row to disappear before releasing the visual
slot.

For an existing character, `qbx_apartments` receives the spawn handoff first
when it is running, followed by `qbx_spawn`; otherwise JRMY uses the saved
position or `Config.DefaultSpawn`.

### QBCore

- Do not start `qb-multicharacter`.
- Keep `qb-spawn` or `qb-apartments` if the server uses one of them.
- Keep the chosen clothing or appearance resource running before JRMY.

JRMY loads through `QBCore.Player.Login` and deletes through
`QBCore.Player.DeleteCharacter`. Existing characters are handed to
`qb-apartments` first, then `qb-spawn`; without either resource they spawn at the
saved position or `Config.DefaultSpawn`.

### ESX Legacy

- Set `Config.Multichar = true` in `es_extended`.
- Do not start `esx_multicharacter`.
- Keep `spawnmanager`, identity and skin resources required by the server.
- Set `Config.EsxPrefix` to the prefix already used by the previous
  multicharacter installation, normally `char`.

JRMY loads and creates characters through `esx:onPlayerJoined`. Existing
characters use the position returned by ESX, with the saved JRMY position and
`Config.DefaultSpawn` as fallbacks.

## Character flow

| Action | ESX Legacy | QBCore | Qbox |
| --- | --- | --- | --- |
| Roster | Reads ESX character rows and JRMY metadata | Reads QBCore player rows and JRMY metadata | Reads the Qbox character callback and merges JRMY metadata |
| Select | Loads through `esx:onPlayerJoined` | Loads through `QBCore.Player.Login` | Loads through the Qbox callback |
| Create | Creates and logs in through `esx:onPlayerJoined` | Creates and logs in through `QBCore.Player.Login` | Creates through the Qbox callback |
| Delete | Deletes the owned ESX character data | Uses `QBCore.Player.DeleteCharacter` | Uses `exports.qbx_core:DeleteCharacter` and confirms completion |
| Existing spawn | ESX position, then configured fallback | Apartment, spawn selector, saved position | Apartment, spawn selector, saved position |

New characters are created by the framework before appearance editing begins.
Direct appearance adapters move the player to `Config.CreationScene`, open the
editor, save the result and finish at `Config.FirstSpawn`. QB-family resources
that own their first-character flow receive the player at `Config.FirstSpawn`
and open their own creator there.

Deleting a character is permanent. `Config.DeleteMode` only changes the
confirmation interaction; the framework still performs the deletion.

## Character slots

For ESX and QBCore entitlements, the first matching source wins:

1. Highest allowed ACE tier from `Config.SlotTiers`.
2. The value stored in `jrmy_multichar_slots` for the player's license.
3. `Config.DefaultSlots`.

Every result is capped by `Config.MaxSlots`.

Grant an ACE tier in `server.cfg`:

```cfg
add_ace group.donator jrmy_multichar.slots.5 allow
```

Or grant slots directly in the database:

```sql
INSERT INTO jrmy_multichar_slots (owner, slots)
VALUES ('license:xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx', 5)
ON DUPLICATE KEY UPDATE slots = VALUES(slots);
```

The ACE number must exist in `Config.SlotTiers`. `Config.StoreUrl` must be an
`http://` or `https://` URL; leave it empty to hide the locked-slot purchase
button.

On Qbox, configure the authoritative character count in
`qbx_core/config/server.lua` as described above. Keep it at or below the JRMY
entitlement for the same player.

## Configuration reference

| Setting | Purpose |
| --- | --- |
| `Config.Framework` | `auto`, `esx`, `qb` or `qbox`; auto-detection checks Qbox, QBCore, then ESX |
| `Config.EsxPrefix` | Existing ESX multicharacter identifier prefix |
| `Config.Locale` | Default UI and server locale: `es` or `en` |
| `Config.DefaultSlots` | Default JRMY slot entitlement |
| `Config.MaxSlots` | Hard visual and validation limit |
| `Config.SlotTiers` | ACE-backed slot counts |
| `Config.StoreUrl` | Optional URL shown on a locked slot |
| `Config.PedModels` | Male and female freemode fallback models |
| `Config.DefaultSpawn` | Emergency and no-selector spawn fallback |
| `Config.Scenes` | Selector ped, camera, weather and clock presets |
| `Config.CreationScene` | Location used by direct appearance editors |
| `Config.FirstSpawn` | Spawn after a new character is created |
| `Config.Create` | Name limits, optional date/nationality fields and framework defaults |
| `Config.AllowDelete` | Shows or hides character deletion |
| `Config.DeleteMode` | `peel` for hold-to-delete or `modal` for a standard confirmation |
| `Config.Vibes` | Available character color themes |
| `Config.Emblems` | Available character emblems |
| `Config.Sounds` | Enables or disables interface sounds |
| `Config.Cooldowns` | Server cooldowns for roster, preview and character operations |
| `Config.OperationTimeout` | Overall client operation recovery timeout |
| `Config.AppearanceTimeout` | Time allowed for an appearance editor to open |
| `Config.AppearanceSaveTimeout` | Time allowed to save a newly created character's appearance |
| `Config.MaxAppearanceSize` | Maximum accepted serialized appearance size in bytes |
| `Config.SpawnHandoffReadyTimeout` | Time allowed for an external spawn UI to take control |
| `Config.SpawnHandoffLostTimeout` | Recovery grace period after a spawn UI disappears |
| `Config.DeleteConfirmationTimeout` | Time allowed for an asynchronous QB/Qbox deletion to finish |

The current creation form uses first name, last name, gender, date of birth,
nationality, vibe and emblem. `askDateOfBirth` and `askNationality` control the
two optional identity fields.

Use the included vibe keys unless matching UI styles are added. Name, date,
nationality, gender, slot and ownership checks are repeated on the server.

## Language

Set `Config.Locale` to `es` or `en`. Interface strings are stored in
`html/es.json` and `html/en.json`; server strings are stored in `locales/es.lua`
and `locales/en.lua`.

## Installation smoke test

1. Create a character and finish the appearance editor.
2. Reconnect and select it.
3. Confirm the expected last-position, apartment or spawn-selector handoff.
4. Delete the character and immediately create another in the same visual slot.
5. Reconnect and confirm that appearance, playtime and last seen belong to the
   new character.
6. Log out once and confirm that only the JRMY selector opens.

If two selectors appear, the framework's stock multicharacter is still enabled.
If a player remains on the loading screen, verify OneSync, start order, framework
configuration and the external loading-screen shutdown setting.

## Credits

Made by Jaramiyo ✿.

The interface includes Baloo 2, Karla and JetBrains Mono fonts, plus icons from
Lucide and Feather. Their copyright notices and license terms are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

The project code is licensed under MIT; see [LICENSE](LICENSE). Bundled
third-party fonts and icons remain under their respective licenses listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
