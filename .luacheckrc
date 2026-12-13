-- .luacheckrc - static analysis config for JustLoot (World of Warcraft addon, Lua 5.1)
--
-- Run:  tools/check.ps1
--
-- read_globals below is harvested from the addon's actual API usage. A NEW undefined
-- global (a typo'd WoW API, or a `local` you forgot to declare) is not in this list, so
-- luacheck flags it. Do not add a name here just to silence a warning without
-- confirming the API really exists on both clients.

std = "lua51"
max_line_length = false

exclude_files = { "dist/", "tools/" }

-- Intentional writable globals: SavedVariables, slash command registration and the
-- JustLoot_LootState export read by JustFix (Documentation/API.md).
globals = {
  "JustLootSettings",
  "JustLoot_LootState",
  "SLASH_JUSTLOOT1",
  "SLASH_JUSTLOOT2",
  "SlashCmdList",
}

read_globals = {
  -- Optional companion addon; every use is guarded by a type check.
  "JustJunk",

  "BACKPACK_CONTAINER",
  "C_AddOnProfiler",
  "C_AddOns",
  "C_Container",
  "C_Item",
  "C_Timer",
  "CloseLoot",
  "ConfirmLootRoll",
  "ConfirmLootSlot",
  "CreateFrame",
  "Enum",
  "GetCVar",
  "GetLootSlotInfo",
  "GetLootSlotLink",
  "GetLootSlotType",
  "GetLootSourceInfo",
  "GetNetStats",
  "GetNumLootItems",
  "GetTime",
  "IsFishingLoot",
  "IsModifiedClick",
  "LootFrame",
  "LootSlot",
  "MuteSoundFile",
  "NUM_BAG_SLOTS",
  "PlaySound",
  "SOUNDKIT",
  "SetCVar",
  "Settings",
  "StaticPopup_Hide",
  "UIErrorsFrame",
  "UnmuteSoundFile",
  "debugprofilestop",
  "hooksecurefunc",
  "strlower",
  "strtrim",
  "wipe",
}
