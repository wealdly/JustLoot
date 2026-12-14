# Changelog

All notable changes to JustLoot will be documented in this file.

## [1.16.0] - 2026-12-14

### Options
- Auto-confirm Bind-on-Pickup now also needs Enable auto-loot on, like auto-confirm loot rolls: with auto-loot off, JustLoot leaves every loot popup to you.
- Loot pickup sounds are always quieted while JustLoot retries a loot; the "Debounce loot sounds" option and `/jl mutesounds` are gone.
- Removed the sound-logging and timing-probe debug options from the options panel, and the `/jl debugsounds` command.

## [1.15.0] - 2026-12-13

### Options
- "Auto-confirm loot rolls" is now off by default, so the confirmation popup is there to let you
  back out of a misclicked Need or Disenchant on an item that binds to you. If you already had
  JustLoot installed, it is turned off once at your next login, with a chat message. Turn it back
  on with `/jl autoroll` or in the options panel and it stays on.
- "Auto-confirm loot rolls" no longer acts while "Enable auto-loot" is turned off.

## [1.14.0] - 2026-12-13

### Looting
- Auto-loot takes items in small batches each frame instead of all at once, so large loots no
  longer cause a stutter. Money and quest items come first, then the most valuable items.
- When your bags are full, auto-loot stops and leaves the loot window open with the rest, and
  shows the bags-full error so you know why. With JustJunk installed it then offers to make room.
- Items you can't take (a quest item you already carry, an item still being rolled on, a unique
  item you already have) no longer hold up auto-loot. The window closes as soon as only those are
  left, without asking for them again, or stays open if you turn off "Close when only unlootable
  items remain".
- Blizzard's loot window no longer opens for a loot that auto-loot empties by itself, which
  removes the hitch on every loot. It still opens when you hold the auto-loot key, when fishing,
  when your bags may not have room, and when bind-on-pickup confirmation is left to you. If items are left that auto-loot can't take, the loot
  closes with a chat message; loot it again to see them in the window.
- If another addon hides error messages, auto-loot no longer turns them back on after each loot.
- With "Enable auto-loot" turned off, JustLoot no longer switches Blizzard's Auto Loot option back
  on at every login. If you had already turned JustLoot off, turn off Auto Loot once in
  Options > Controls and it now stays off.

### Options
- New options panel under Options > AddOns > JustLoot with the same settings as `/jl`.
- New `/jl probe` timing report for loot and bag sorting.

### Compatibility
- Supports the current Retail client and WoW Forever.

## [1.9.12] - 2026-05-05

### Fixed
- Added X-Curse-Project-ID to TOC so BigWigs Packager can upload to CurseForge

## [1.9.11] - 2026-05-04

### Changed
- TOC interface version updated to 12.0.5 (120005)

### Improved
- Added `LOOT_SLOT_CLEARED` event handler: resets stall timer on server confirmation and closes loot immediately when last item is taken (eliminates up to 50ms delay on close)
- `StopLooting` now safely falls back to `LootFrame:Show()` when hook is uninitialized

### Fixed
- Removed unused `GetCVar` local

## [1.9.9] - 2026-03-11

### Added
- GitHub CI/CD: tag-triggered CurseForge deploy via BigWigs Packager
- README.md with features, commands, and installation instructions
- .pkgmeta for BigWigs Packager configuration

## [1.9.8] - 2025-06-26

### Changed
- Sound debounce: first loot sweep plays natural pickup sounds, only retries are silenced
- Consolidated mute/unmute into single `SetSoundsMuted()` helper
- Table-driven settings defaults and slash command toggles
- Added 3 missing loot sound FileDataIDs (LootCoinLarge, uiLootPickupItem, PickUpBag)

### Fixed
- Corrected error sound FileDataIDs (were pointing to wrong .ogg files)
