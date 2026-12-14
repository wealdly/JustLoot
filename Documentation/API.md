# Cross-addon contract

Read from [JustLoot.lua](../JustLoot.lua) on 2026-12-11. JustLoot has no versioned API table
and no EventRegistry events; it does not read JustQuest.API, JustGear or JustPawn. Change
anything below only together with its consumer in the other repo.

## What JustLoot exposes

### `JustLoot_LootState()` (global function)

Returns what JustLoot is doing with the loot window that is open now:

| Return | Meaning |
|---|---|
| `"looting"` | A loot session is running; it will stop by itself. |
| `"leftovers"` | The session stopped with items left (`"stalled"` or `"unlootable"`, below) and the window is still open. The rest is the player's. Stays until `LOOT_CLOSED`, and blocks a new session until then. Never seen for a loot whose window JustLoot hid (below): that one is closed instead. |
| `nil` | Not JustLoot's loot: disabled, skipped with the auto-loot toggle key, finished normally, or no window. |

Consumer: JustFix `Fixes/QuickLoot.lua` (`JustLootState()`), which waits while it is
`"looting"` and shows the leftovers list otherwise. Check with
`type(JustLoot_LootState) == "function"`, since JustLoot may not be loaded.

### `JustLootSettings` (SavedVariables)

Keys and defaults come from the `OPTIONS` table: `enabled`, `autoConfirmBind`,
`closeUnlootable` (all default on), `autoConfirmRoll`, `probe` (default off; `/jl probe`
only, not in the options panel). Login deletes the former `muteSounds` and `debugSounds`
keys. `rollConfirmReset` is not an option: it marks that the one-time reset of
`autoConfirmRoll` to off has run (installs from before it defaulted off all held a saved
`true`). No other addon reads them.

## What JustLoot calls (optional, JustJunk)

Every call is guarded by `JustJunk and type(...) == "function"`; with JustJunk absent the
fallback is noted.

| Call | When | Provider |
|---|---|---|
| `JustJunk.ItemEngine.GetLootPriority(link, count, isQuestItem, questID)` returns `quest` (boolean), `value` (copper, already multiplied by count) | Building each sweep's queue, per unlocked slot with a link | JustJunk `ItemEngine.lua`: the higher of vendor and market price; quest if the slot says so, item class quest or bind type quest. Fallback without JustJunk: `C_Item.GetItemInfo` vendor price times count; quest when the slot says so, `classID == 12` or `bindType == 4`. |
| `JustJunk.SetAutoLootActive(true/false)` | `true` when a session starts, `false` in every `StopLooting` | JustJunk `Core.lua`: suppresses its proactive bag cleanup while looting. |
| `JustJunk.OnLootStalled()` | Only when a session stops with reason `"stalled"`, while the loot is still open. For a hidden loot JustLoot calls `CloseLoot()` right after; JustJunk's `LOOT_CLOSED` then cancels the scheduled check, so its offer comes when the player loots again (with the window). | JustJunk `Core.lua`: if loot remains, schedules its full-bags "make room" check. |

## Loot session lifecycle

All from code; none of it is verified in game by an agent.

1. **Start** on `LOOT_READY` or `LOOT_OPENED` when `enabled`, the `AUTOLOOTTOGGLE` modifier is
   not held, and no session is running or paused. Error text is hidden
   (`UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")`) and the error sound file muted.
   The response window is the world latency times 1.5 plus 0.1 s, clamped to 0.15 to 1.0 s.
   **Window**: on `LOOT_READY` only (see "Blizzard's loot window" below), JustLoot may hide
   Blizzard's window for this loot before its first batch.
2. **Hold**: if the client is auto-looting (the `LOOT_READY` `autoloot` payload, else the
   `autoLootDefault` CVar, which `PLAYER_LOGIN` sets to 1 along with `autoLootRate` 0 only while
   `enabled`: it is Blizzard's own Options > Controls > Auto Loot checkbox and the client saves
   it, so a disabled JustLoot must not touch it), the
   first sweep waits one response window, extended by each `LOOT_SLOT_CLEARED`. Otherwise the
   first sweep runs from the event. If a refusal (step 6) arrived during the hold, the hold
   ends in the one-at-a-time check instead of a sweep.
3. **Sweep**: scan up to 12 slots per frame into a queue of unlocked slots ordered money,
   quest, value (high first), then higher slot first; request up to 3 per frame, re-checking
   slot type, link and lock. Later sweeps run every response window; the pickup sound
   files are muted from the second sweep on.
4. **Finish**: nothing left, or `LOOT_SLOT_CLEARED` leaves nothing: stop and `CloseLoot()`.
   Only locked slots left: with `closeUnlootable` stop and close, else stop `"unlootable"`.
   This leftover rule is applied on the `LOOT_SLOT_CLEARED` that leaves only locked slots, not
   after the next response window (a locked slot can't have a request out). During the hold it
   also applies when a carry-cap refusal (max count, carry limit, unique-equipped) has arrived
   and exactly one slot, unlocked, is left (on that refusal or clear, whichever comes last):
   that refusal leaves its item in the loot, so the slot left is the refused one. After a roll,
   gone or can't-loot refusal the refused slot itself may clear next (the roll resolves,
   someone else takes it), so those wait for the hold to end. In the common case, where everything clears, the session ends on the
   last clear, one round trip after the loot opens; Blizzard's window then fades out (0.1 s).
5. **Stall**: no drop in item count for max(0.5 s, 2 windows + 0.2 s) (at least 5 s on a hidden
   loot, which is closed on a stall), or a bags-full error
   (`ERR_INV_FULL`, `ERR_BAG_FULL`, `ERR_LOOT_BAG_FULL`, `ERR_LOOT_NO_SPACE`): stop
   `"stalled"`, leave the window open, call `JustJunk.OnLootStalled()`. A hidden loot is
   closed instead (below). A bags-full error is
   re-shown in red because error text was hidden.
6. **Refusals** (`ERR_ITEM_MAX_COUNT`, carry-limit, unique-equipped, roll pending, can't loot,
   loot gone): the stall timer no longer applies; leftovers are asked for one at a time, one
   response window each (but see step 4 for a refusal of the last slot during the hold). All refused: step 4's leftover rule. One neither taken nor refused:
   stop `"stalled"`.
7. `LOOT_CLOSED` stops a running session and clears the `"leftovers"` state.

## Blizzard's loot window

`LootFrameMixin:OnEvent("LOOT_OPENED")` builds a list over every slot and shows the window
(`Blizzard_UIPanels_Game\Mainline\LootFrame.lua`, identical on both clients); in game
that costs a hitch on every loot. JustLoot never shows, fills, hooks or calls `LootFrame`: that
taints it and `ShowUIPanel` then refuses it in combat. The only thing it changes is LootFrame's
`LOOT_OPENED` registration (`UnregisterEvent`/`RegisterEvent`, no Lua value written into
Blizzard's tables).

- **Hide** on `LOOT_READY`, when a session starts there, and only if: `LootFrame` is not shown
  (Edit Mode, a window already open) and still has `LOOT_OPENED` registered (otherwise a
  loot-window replacement or JustFix's quick loot owns it, and whichever runs first wins);
  `C_Timer.After` exists; the loot is not from a held source (below); `IsFishingLoot()` is false; `autoConfirmBind` is on (Blizzard's
  `LOOT_BIND` popup needs the loot open until the player answers it);
  the free slots in general-purpose bags (`C_Container.GetContainerNumFreeSlots`, family 0,
  `BACKPACK_CONTAINER`..`NUM_BAG_SLOTS`) are at least the loot's slot count (money counted too,
  so there is no per-slot scan); with `closeUnlootable` off, no slot is locked. A session started
  from `LOOT_OPENED` (no `LOOT_READY`), a toggle-key loot, a disabled JustLoot or a paused session
  never hides: Blizzard opens as usual.
- On the hidden loot's `LOOT_OPENED` JustLoot plays `SOUNDKIT.UI_CONTAINER_ITEM_OPEN` when the
  event says the loot came from an item, as the window would have.
- **Leftovers** (`StopLooting` with `"stalled"` or `"unlootable"`, every site): after the
  JustJunk handoff, remember the loot's sources (`GetLootSourceInfo` GUIDs for 300 s; without
  them, the next loot within 60 s), print one chat line saying how many items were left and why,
  and `CloseLoot()`. The next loot from such a source is not hidden, and the hold is used up.
  A hidden loot has no window and no ESC, so JustLoot never leaves one open.
- **Give back** (only if JustLoot took it; never registers an event it didn't unregister): on
  `LOOT_CLOSED` (after 0.5 s if `LOOT_OPENED` never came, so a late one can't open an empty
  window), 3 s after hiding if `LOOT_OPENED` never came, on the next `LOOT_READY` once the hidden
  loot closed, on `PLAYER_ENTERING_WORLD`, and when `enabled` is turned off (`/jl toggle` or the
  options checkbox). A reload restores it through Blizzard's `OnLoad`.

Tested in `tests/test_loot_panel.py` and JustJunk's `Tests/JunkDisposal.lua`. Unverified in game:
that `LOOT_READY` comes before `LOOT_OPENED` on Retail (measured on Forever by JustFix's quick
loot), that `IsFishingLoot` and the loot APIs answer at `LOOT_READY`, `GetLootSourceInfo` on
Forever, and which item-sourced loots (disenchant, mill, prospect, pickpocket) keep their
leftovers after a close.

At session start JustLoot records whether `UIErrorsFrame` had `UI_ERROR_MESSAGE` registered
(`Frame:IsEventRegistered`, in both clients' `SimpleFrameAPIDocumentation.lua`); `StopLooting`
re-registers it only if it was, so error text another addon hid stays hidden. The error sound is
unmuted unconditionally: no API reports whether a sound file is muted, so a setup that muted that
file itself gets it back after every loot. Owner decision; tested in
`tests/test_error_text_restore.py`, unverified in game.

`MuteSoundFile`/`UnmuteSoundFile` are not referenced anywhere in either client's UI source, so
the only evidence they exist on Forever is the addon loading there; unverified by an agent.
