-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2024-2025 wealdly
-- Frame-batched auto-loot for WoW Retail 12.0+
local ADDON_VERSION = "1.15.0"

-- Localize frequently called globals for speed
local GetNumLootItems = GetNumLootItems
local GetLootSlotInfo = GetLootSlotInfo
local GetLootSlotType = GetLootSlotType
local LootSlot = LootSlot
local CloseLoot = CloseLoot
local SetCVar = SetCVar
local GetCVar = GetCVar
local GetNetStats = GetNetStats
local GetTime = GetTime
local MuteSoundFile = MuteSoundFile
local UnmuteSoundFile = UnmuteSoundFile
local ConfirmLootSlot = ConfirmLootSlot
local ConfirmLootRoll = ConfirmLootRoll
local StaticPopup_Hide = StaticPopup_Hide
local IsModifiedClick = IsModifiedClick

local JustLoot = CreateFrame("Frame")
local UIErrorsFrame = UIErrorsFrame
local looting = false
local lootSessionPaused = false

-- Curated File Data IDs for loot sounds (sourced from wago.tools / wowhead).
-- MuteSoundFile/UnmuteSoundFile silences only these during auto-loot,
-- keeping music, ambience, combat SFX, and everything else fully audible.
local LOOT_SOUND_FILES = {
    -- Money
    567413,  -- LootCoinLarge.ogg
    567428,  -- LootCoinSmall.ogg
    -- Generic loot pickup
    567517,  -- uiLootPickupItem.ogg
    -- Item pickup (one per item-type category)
    567542,  -- PickUpRing.ogg
    567543,  -- PickUpBag.ogg
    567544,  -- PickUpWand.ogg
    567545,  -- PickUpBook.ogg
    567546,  -- PickUpFoodGeneric.ogg
    567550,  -- PickUpLargeChain.ogg
    567552,  -- PickUpHerb.ogg
    567554,  -- PickUpMetalLarge.ogg
    567555,  -- PickUpWater_Liquid.ogg
    567558,  -- PickUpWoodLarge.ogg
    567560,  -- PickUpMetalSmall.ogg
    567561,  -- PickUpSmallChain.ogg
    567562,  -- PickUpParchment_Paper.ogg
    567564,  -- PickUpRocks_Ore.ogg
    567565,  -- PickUpCloth_Leather.ogg
    567568,  -- PickUpGems.ogg
    567573,  -- PickUpMeat.ogg
    567576,  -- PickUpWoodSmall.ogg
}

-- Error sounds are ALWAYS muted during auto-loot to prevent stutter from
-- repeated LootSlot failures (bags full, locked corpse, etc.).
-- These are the FileDataIDs behind the relevant SOUNDKITs.
local ERROR_SOUND_FILES = {
    567459,  -- sound/interface/igquestfailed.ogg   (SOUNDKIT 846: UI_ERROR_MESSAGE, SOUNDKIT 847: IG_QUEST_FAILED)
}

local function SetSoundsMuted(fileList, muted)
    local fn = muted and MuteSoundFile or UnmuteSoundFile
    for i = 1, #fileList do
        fn(fileList[i])
    end
end

-- Only these errors abort the loot loop. Everything else (ability cooldowns,
-- range/facing spam in combat) is unrelated noise that used to kill a healthy
-- loot mid-sweep.
local ABORT_ERRORS = {}
for _, name in ipairs({ "ERR_INV_FULL", "ERR_BAG_FULL", "ERR_LOOT_BAG_FULL", "ERR_LOOT_NO_SPACE" }) do
    local msg = _G[name]
    if type(msg) == "string" then ABORT_ERRORS[msg] = true end
end
ABORT_ERRORS["Inventory is full."] = true

-- Server refusals that mean "this item is not yours to take" rather than
-- "make room": quest/unique items already at their carry cap, items still
-- being rolled on, and loot that is locked or gone. These never resolve by
-- retrying. The message doesn't name the item, so seeing one starts a check of
-- the leftovers one by one (see AskLeftovers).
-- Carry-cap refusals leave the item in the loot; after the others (roll, gone)
-- the refused slot itself can still clear.
local ITEM_STAYS = {
    ERR_ITEM_MAX_COUNT = true,
    ERR_ITEM_MAX_LIMIT_CATEGORY_COUNT_EXCEEDED_IS = true,
    ERR_ITEM_UNIQUE_EQUIPPABLE = true,
}
local UNLOOTABLE_ERRORS = {}    -- msg -> "stays" or "may clear"
local UNLOOTABLE_PATTERNS = {}
local UNLOOTABLE_PATTERN_KINDS = {}
for _, name in ipairs({
    "ERR_ITEM_MAX_COUNT",                          -- quest/unique item: already have it
    "ERR_ITEM_MAX_LIMIT_CATEGORY_COUNT_EXCEEDED_IS", -- "You can only carry %d %s"
    "ERR_ITEM_UNIQUE_EQUIPPABLE",
    "ERR_LOOT_ROLL_PENDING",                       -- still being rolled for
    "ERR_LOOT_CANT_LOOT_THAT_NOW",
    "ERR_LOOT_CANT_LOOT_THAT",
    "ERR_LOOT_GONE",
}) do
    local msg = _G[name]
    local kind = ITEM_STAYS[name] and "stays" or "may clear"
    if type(msg) == "string" then
        if msg:find("%%") then
            -- Format string: mark %d/%s (incl. positional %1$s), escape magic
            -- chars, then turn the markers into wildcards.
            local pat = msg:gsub("%%%d*%$?[ds]", "\1")
            pat = pat:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
            pat = pat:gsub("\1", ".-")
            UNLOOTABLE_PATTERNS[#UNLOOTABLE_PATTERNS + 1] = "^" .. pat .. "$"
            UNLOOTABLE_PATTERN_KINDS[#UNLOOTABLE_PATTERNS] = kind
        else
            UNLOOTABLE_ERRORS[msg] = kind
        end
    end
end

-- Returns "stays" or "may clear" for a refusal, nil for any other message.
local function UnlootableErrorKind(msg)
    if UNLOOTABLE_ERRORS[msg] then return UNLOOTABLE_ERRORS[msg] end
    for i = 1, #UNLOOTABLE_PATTERNS do
        if msg:find(UNLOOTABLE_PATTERNS[i]) then return UNLOOTABLE_PATTERN_KINDS[i] end
    end
    return nil
end

-- Counts slots that still hold something, and how many of those we could
-- actually take (locked = being rolled on / reserved for someone else).
local function CountRemaining(numItems)
    local remaining, lootable = 0, 0
    for slot = 1, numItems do
        if GetLootSlotType(slot) ~= Enum.LootSlotType.None then
            remaining = remaining + 1
            local _, _, _, _, _, locked = GetLootSlotInfo(slot)
            if not locked then lootable = lootable + 1 end
        end
    end
    return remaining, lootable
end

local sawUnlootable = false
local sawItemStays = false  -- a carry-cap refusal: that item is still in the loot
local lastCount = 0
local stalledTime = 0
local sinceCleared = 0
local nextLootSlot = 0
local lootQueue = {}
local scanSlot = 0
local firstSweep = true
local lootSoundsMuted = false
local SLOTS_PER_FRAME = 3
local SLOT_CHECKS_PER_FRAME = 12
local MIN_STALLED_TIME = 0.5 -- never give up sooner than this without progress
-- A hidden loot is closed on a stall, and some sources (pickpocket) lose what is left: with bags
-- checked for room a quiet stall is most likely a slow server, so wait it out longer.
local HIDDEN_STALLED_TIME = 5

-- How long the server may take to answer a loot request: the time a slot is left alone before
-- it is asked for again. Asking sooner than the round trip sends the same request two or three
-- times, and a server that queues them falls behind the client. Measured from the world
-- latency (a round trip, in milliseconds) with a margin; the old fixed 0.15s is the floor.
local RESPONSE_MIN, RESPONSE_MAX = 0.15, 1.0
local responseWindow = RESPONSE_MIN
local function ResponseWindow()
    local window = RESPONSE_MIN
    if GetNetStats then
        local _, _, _, world = GetNetStats()
        if type(world) == "number" and world > 0 then
            window = world / 1000 * 1.5 + 0.1
        end
    end
    return math.max(RESPONSE_MIN, math.min(RESPONSE_MAX, window))
end

-- When the game's own auto-loot handled this loot (PLAYER_LOGIN turns it on, at no delay between
-- items), the client has already asked for every slot by the time the loot event reaches us.
-- Our own first sweep is held for one response window: it then only asks for what the client
-- left. holdUntil is a clock time, not a countdown, so one long frame cannot use the wait up.
local holdUntil = 0
--- @param eventSays boolean|nil the loot event's own "auto-looted" flag; the setting stands in
--- when the event carries none
local function ClientAutoLoots(eventSays)
    if type(eventSays) == "boolean" then return eventSays end
    return GetCVar ~= nil and GetCVar("autoLootDefault") == "1"
end

local function BeginLootSweep()
    lootQueue = {}
    nextLootSlot = 0
    scanSlot = 1
end

local function BuildLootQueue(numItems)
    local lastSlot = math.min(numItems, scanSlot + SLOT_CHECKS_PER_FRAME - 1)
    for slot = scanSlot, lastSlot do
        local slotType = GetLootSlotType(slot)
        if slotType ~= Enum.LootSlotType.None then
            local _, _, count, _, _, locked, isQuestItem, questID = GetLootSlotInfo(slot)
            local link = GetLootSlotLink and GetLootSlotLink(slot)
            if not locked then
                local quest = isQuestItem or (type(questID) == "number" and questID > 0)
                local value = 0
                if link and JustJunk and JustJunk.ItemEngine
                    and type(JustJunk.ItemEngine.GetLootPriority) == "function" then
                    quest, value = JustJunk.ItemEngine.GetLootPriority(link, count, isQuestItem, questID)
                elseif link and C_Item and C_Item.GetItemInfo then
                    local _, _, _, _, _, _, _, _, _, _, vendor, classID, _, bindType = C_Item.GetItemInfo(link)
                    quest = quest or classID == 12 or bindType == 4
                    value = (vendor or 0) * (count or 1)
                end
                lootQueue[#lootQueue + 1] = {
                    slot = slot, link = link, slotType = slotType, quest = quest and true or false, value = value,
                }
            end
        end
    end
    scanSlot = lastSlot + 1
    if scanSlot <= numItems then return false end
    scanSlot = 0
    table.sort(lootQueue, function(a, b)
        if (a.slotType == Enum.LootSlotType.Money) ~= (b.slotType == Enum.LootSlotType.Money) then
            return a.slotType == Enum.LootSlotType.Money
        end
        if a.quest ~= b.quest then return a.quest end
        if a.value ~= b.value then return a.value > b.value end
        return a.slot > b.slot
    end)
    nextLootSlot = #lootQueue
    return true
end

local function TryLootBatch(numItems)
    for _ = 1, SLOTS_PER_FRAME do
        if not looting or nextLootSlot == 0 then break end
        local entry = lootQueue[#lootQueue - nextLootSlot + 1]
        local slot = entry.slot
        nextLootSlot = nextLootSlot - 1
        if slot <= numItems and GetLootSlotType(slot) == entry.slotType
            and (not GetLootSlotLink or GetLootSlotLink(slot) == entry.link) then
            local _, _, _, _, _, locked = GetLootSlotInfo(slot)
            if not locked then
                LootSlot(slot)
            end
        end
    end
    if not looting then return end
    if nextLootSlot == 0 then
        -- Allow the last batch a full response window before retrying.
        sinceCleared = 0
        if firstSweep then
            firstSweep = false
            stalledTime = 0
        end
    end
end

-- One-by-one check of the leftovers, run once the server has refused something as not ours to
-- take. With a single request out at a time, the refusal belongs to that slot.
local refused          -- slot -> true once refused as not ours to take; nil unless checking
local askSlot          -- the slot waiting for its answer
local askUntil = 0     -- when to stop waiting for it
-- Error text may already be hidden by something else when a loot starts; give it back only if
-- it was showing. The error sound has no such query, so it is always unmuted.
local errorTextWasShown = true

-- Blizzard's loot window costs one long frame per loot to build and show (LootFrameMixin:Open,
-- run from its LOOT_OPENED handler), even when auto-loot empties it at once. For a loot JustLoot
-- expects to empty, LootFrame stops listening to LOOT_OPENED from LOOT_READY until the loot
-- closes. Only that registration changes: LootFrame is never shown, filled or called, because
-- addon code doing that taints it and ShowUIPanel then refuses it in combat. A hidden loot has
-- no window and no ESC, so JustLoot closes it itself on every exit (see StopLooting).
local tookPanel = false     -- we unregistered LootFrame's LOOT_OPENED
local hiddenLoot = false    -- the loot open now has no window because of that
local openedSeen = false    -- LOOT_OPENED has come for the loot we took it for
local takeId = 0            -- tells timers from an older take apart
local OPEN_TIMEOUT = 3      -- LOOT_READY with no LOOT_OPENED: give the event back
local CLOSE_GRACE = 0.5     -- closed before LOOT_OPENED: a late one must not open an empty window
-- Loot closed with leftovers is shown in Blizzard's window the next time it is opened.
local heldSources = {}      -- loot source GUID -> time the hold ends
local heldNext = 0          -- without source GUIDs: the next loot until this time
local HOLD_TIME, HOLD_NEXT_TIME = 300, 60

-- Give LootFrame its LOOT_OPENED back, only if we took it: a loot-window replacement may own it.
local function RestorePanel()
    if not tookPanel then return end
    tookPanel = false
    openedSeen = false
    if LootFrame and not LootFrame:IsEventRegistered("LOOT_OPENED") then
        LootFrame:RegisterEvent("LOOT_OPENED")
    end
end

local function FreeBagSlots()
    if not (C_Container and C_Container.GetContainerNumFreeSlots) then return 0 end
    local free = 0
    -- General-purpose bags only: profession and reagent bags may not take the loot.
    for bag = BACKPACK_CONTAINER or 0, NUM_BAG_SLOTS or 4 do
        local n, family = C_Container.GetContainerNumFreeSlots(bag)
        if family == 0 and type(n) == "number" then free = free + n end
    end
    return free
end

-- Is the loot that just opened from a source whose leftovers we closed? Uses up the hold.
local function TakeHold(numItems)
    local held = false
    if heldNext > 0 then
        held = GetTime() < heldNext
        heldNext = 0
    end
    if not next(heldSources) or not GetLootSourceInfo then return held end
    local now = GetTime()
    for guid, untilTime in pairs(heldSources) do
        if untilTime <= now then heldSources[guid] = nil end
    end
    for slot = 1, numItems do
        local info = { GetLootSourceInfo(slot) }
        for i = 1, #info, 2 do
            if heldSources[info[i]] then
                heldSources[info[i]] = nil
                held = true
            end
        end
    end
    return held
end

-- Hide the window only for a loot we can promise to empty or close: a free bag slot for every
-- loot slot (money and currency counted too, so no per-slot scan on the loot event), no locked
-- slot unless those are closed anyway, not fishing (a fishing loot closed with leftovers is
-- gone), and bind confirms answered by us (Blizzard's popup needs the loot open until answered).
local function CanHidePanel(numItems)
    local lf = LootFrame
    if not (lf and lf.IsEventRegistered and lf.UnregisterEvent and lf.RegisterEvent and lf.IsShown)
        or not (C_Timer and C_Timer.After) then
        return false
    end
    -- Shown (Edit Mode, a loot left open) or not listening (another addon owns the window).
    if lf:IsShown() or not lf:IsEventRegistered("LOOT_OPENED") then return false end
    if TakeHold(numItems) then return false end
    if not JustLootSettings.autoConfirmBind then return false end
    if IsFishingLoot and IsFishingLoot() then return false end
    if FreeBagSlots() < numItems then return false end
    if not JustLootSettings.closeUnlootable then
        for slot = 1, numItems do
            local _, _, _, _, _, locked = GetLootSlotInfo(slot)
            if locked then return false end
        end
    end
    return true
end

local function HidePanel()
    LootFrame:UnregisterEvent("LOOT_OPENED")
    tookPanel, hiddenLoot, openedSeen = true, true, false
    takeId = takeId + 1
    local id = takeId
    C_Timer.After(OPEN_TIMEOUT, function()
        if takeId == id and not openedSeen then RestorePanel() end
    end)
end

-- A hidden loot can't be left open for the player: remember where it came from so its next open
-- shows Blizzard's window, and say why it closed.
local function HoldLeftovers(reason)
    local numItems = GetNumLootItems()
    local now, held = GetTime(), false
    if GetLootSourceInfo then
        for slot = 1, numItems do
            if GetLootSlotType(slot) ~= Enum.LootSlotType.None then
                local info = { GetLootSourceInfo(slot) }
                for i = 1, #info, 2 do
                    if type(info[i]) == "string" then
                        heldSources[info[i]] = now + HOLD_TIME
                        held = true
                    end
                end
            end
        end
    end
    if not held then heldNext = now + HOLD_NEXT_TIME end
    local why = reason == "unlootable" and "you can't take them yet" or "bags full or no answer from the server"
    print(string.format("|cff00ff00JustLoot|r closed the loot with %d item(s) left (%s): loot it again to see them.",
        (CountRemaining(numItems)), why))
end

-- Centralized cleanup - guarantees errors/sounds are always restored.
-- reason: nil = finished; "stalled" = stuck for an unknown reason (bags full,
-- etc.), leave the window open and hand off to JustJunk; "unlootable" = only
-- items we can't take remain, leave the window open without a handoff.
local function StopLooting(self, reason)
    self:SetScript("OnUpdate", nil)
    looting = false
    nextLootSlot = 0
    scanSlot = 0
    holdUntil = 0
    sawUnlootable = false
    sawItemStays = false
    refused = nil
    askSlot = nil
    lootSessionPaused = reason ~= nil
    if JustJunk and type(JustJunk.SetAutoLootActive) == "function" then
        JustJunk.SetAutoLootActive(false)
    end
    if errorTextWasShown then
        UIErrorsFrame:RegisterEvent("UI_ERROR_MESSAGE")
    end
    SetSoundsMuted(ERROR_SOUND_FILES, false)
    if lootSoundsMuted then
        SetSoundsMuted(LOOT_SOUND_FILES, false)
        lootSoundsMuted = false
    end
    -- Never open Blizzard's loot window from here. The game opens it on LOOT_OPENED; if it
    -- isn't showing, another addon (JustFix's quick loot, a loot-window replacement) has the
    -- leftovers, or we hid it and close the loot below. An addon call is refused in combat and
    -- taints the window for later fights.
    -- Optional handoff after our retry loop stops; JustJunk owns pricing and deletion.
    if reason == "stalled" and JustJunk and type(JustJunk.OnLootStalled) == "function" then
        JustJunk.OnLootStalled()
    end
    if reason and hiddenLoot then
        HoldLeftovers(reason)
        CloseLoot()
    end
end

-- Everything we could take is gone; whatever is left (rolled-on items,
-- quest items already carried) is out of our hands.
local function FinishWithLeftovers(self)
    if JustLootSettings.closeUnlootable then
        StopLooting(self)
        CloseLoot()
    else
        StopLooting(self, "unlootable")
    end
end

-- Ask for the next leftover. Close only once every one was refused as not ours to take; the first
-- that stays without being refused leaves the loot to the player.
local function AskLeftovers(self, numItems)
    if askSlot then
        if GetLootSlotType(askSlot) ~= Enum.LootSlotType.None then
            if GetTime() < askUntil then return end
            local _, _, _, _, _, locked = GetLootSlotInfo(askSlot)
            if not locked then
                StopLooting(self, "stalled")
                return
            end
        end
        askSlot = nil
    end
    for slot = 1, numItems do
        if not refused[slot] and GetLootSlotType(slot) ~= Enum.LootSlotType.None then
            local _, _, _, _, _, locked = GetLootSlotInfo(slot)
            if not locked then
                askSlot = slot
                askUntil = GetTime() + responseWindow
                LootSlot(slot)
                return
            end
        end
    end
    FinishWithLeftovers(self)
end

-- During the hold the only requests out are the client's own, one per slot. A carry-cap refusal
-- leaves its item in the loot, so once a single unlocked slot is left, that slot is the refused
-- one. A roll or gone refusal can't tell this: its own slot may be the one that cleared.
local function OnlyRefusedLeft()
    if holdUntil == 0 or not sawItemStays then return false end
    local remaining, lootable = CountRemaining(GetNumLootItems())
    return remaining == 1 and lootable == 1
end

-- For addons that show leftover loot (JustFix): "looting" = still working on it, "leftovers" =
-- stopped, the rest is the player's; nil = not our loot.
function JustLoot_LootState()
    return looting and "looting" or lootSessionPaused and "leftovers" or nil
end

-- Timing probe (/jl probe). Records every frame's duration around two things
-- that hitch: looting, and bag sorts (C_Container.SortBags and friends, which
-- Baganator's "blizzard" sort method calls).
--   loot: from the loot window opening until PROBE_TAIL seconds after it
--         closes, split into "during" (window open) and "after" (bag updates
--         and the item scans other addons run on them land here).
--   sort: from the sort call until bag/lock events have been quiet for
--         PROBE_TAIL seconds.
-- For the worst frame of each phase it prints the events that fired in it and,
-- where the client has C_AddOnProfiler, the addons that spent the most time in
-- it; whatever the addons don't account for is the game itself. Events are
-- matched to a frame by "fired since the previous OnUpdate", so a worst frame's
-- event list can be off by one frame.
local debugprofilestop = debugprofilestop
local PROBE_TAIL = 2.0     -- loot: watch this long after LOOT_CLOSED; sort: quiet time that ends it
local PROBE_MAX = 10.0     -- hard stop
local PROBE_SLOW_MS = 33   -- frames slower than this count as skips (<30 fps)
-- Events JustLoot doesn't already receive; registered only while a probe runs.
local PROBE_EVENTS = { "ITEM_PUSH", "CHAT_MSG_LOOT", "BAG_UPDATE", "BAG_UPDATE_DELAYED",
    "ITEM_LOCK_CHANGED", "ITEM_DATA_LOAD_RESULT", "GET_ITEM_INFO_RECEIVED" }
-- Events that mean a sort is still moving things.
local SORT_ACTIVITY = { BAG_UPDATE = true, BAG_UPDATE_DELAYED = true, ITEM_LOCK_CHANGED = true }
local Probe = CreateFrame("Frame")
local probe = { active = false, ownMs = 0 }
local frameEvents = {}

local Profiler = C_AddOnProfiler
local LAST_TIME = Enum and Enum.AddOnProfilerMetric and Enum.AddOnProfilerMetric.LastTime
local canBlame = Profiler and Profiler.GetAddOnMetric and Profiler.GetOverallMetric and LAST_TIME ~= nil
    and C_AddOns and C_AddOns.GetNumAddOns

local function ProbeCount(event)
    frameEvents[event] = (frameEvents[event] or 0) + 1
end

local function FormatEvents(counts)
    local list = {}
    for name, n in pairs(counts) do list[#list + 1] = { name, n } end
    if #list == 0 then return "no events" end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local parts = {}
    for i = 1, math.min(#list, 5) do parts[i] = list[i][1] .. " x" .. list[i][2] end
    return table.concat(parts, ", ")
end

-- Addon time in the frame that just ended: total, then the top three by name.
-- Only called for a new worst frame over PROBE_SLOW_MS, so the scan is rare.
local function Blame()
    if not canBlame then return nil end
    local ok, total = pcall(Profiler.GetOverallMetric, LAST_TIME)
    if not ok or type(total) ~= "number" then return nil end
    local top = {}
    for i = 1, C_AddOns.GetNumAddOns() do
        local name = C_AddOns.GetAddOnInfo(i)
        if name and C_AddOns.IsAddOnLoaded(i) then
            local okA, ms = pcall(Profiler.GetAddOnMetric, name, LAST_TIME)
            if okA and type(ms) == "number" and ms >= 0.5 then top[#top + 1] = { name, ms } end
        end
    end
    table.sort(top, function(a, b) return a[2] > b[2] end)
    local parts = {}
    for i = 1, math.min(#top, 3) do parts[i] = string.format("%s %.0f", top[i][1], top[i][2]) end
    return string.format("addons %.0f ms%s", total, #parts > 0 and (" (" .. table.concat(parts, ", ") .. ")") or "")
end

local function NewPhase()
    return { frames = 0, totalMs = 0, slow = 0, worstMs = 0, worstEvents = "no events" }
end

local function PhaseLine(label, ph)
    if ph.frames == 0 then return "  " .. label .. ": no frames" end
    local line = string.format("  %s: %d frames, %d over %d ms, worst %.0f ms (avg %.0f) | %s",
        label, ph.frames, ph.slow, PROBE_SLOW_MS, ph.worstMs, ph.totalMs / ph.frames, ph.worstEvents)
    if ph.worstBlame then line = line .. " | " .. ph.worstBlame end
    return line
end

local function ProbeStop()
    Probe:SetScript("OnUpdate", nil)
    for _, e in ipairs(PROBE_EVENTS) do Probe:UnregisterEvent(e) end
    probe.active = false
    local now = GetTime()
    if probe.kind == "sort" then
        print(string.format("|cff00ff00JustLoot|r [probe] bag sort (%s), settled after %.2fs",
            probe.what, (probe.lastActivity or now) - probe.startAt))
        print(PhaseLine("sort", probe.during))
        return
    end
    local openFor = probe.closedAt and string.format("%.2fs", probe.closedAt - probe.startAt) or "still open"
    print(string.format("|cff00ff00JustLoot|r [probe] loot window %s, JustLoot own time %.1f ms",
        openFor, probe.ownMs))
    print(PhaseLine("during", probe.during))
    print(PhaseLine(string.format("after %.0fs", PROBE_TAIL), probe.after))
end

local function ProbeOnUpdate(_, elapsed)
    local ms = elapsed * 1000
    local ph = probe.curPhase
    ph.frames = ph.frames + 1
    ph.totalMs = ph.totalMs + ms
    if ms > PROBE_SLOW_MS then ph.slow = ph.slow + 1 end
    if ms > ph.worstMs then
        ph.worstMs = ms
        ph.worstEvents = FormatEvents(frameEvents)
        ph.worstBlame = ms > PROBE_SLOW_MS and Blame() or nil
    end
    wipe(frameEvents)
    -- The frame LOOT_CLOSED fired in still counts as "during".
    probe.curPhase = probe.closedAt and probe.after or probe.during
    local now = GetTime()
    local done
    if probe.kind == "sort" then
        done = now - (probe.lastActivity or probe.startAt) >= PROBE_TAIL
    else
        done = probe.closedAt and now - probe.closedAt >= PROBE_TAIL
    end
    if done or now - probe.startAt >= PROBE_MAX then
        ProbeStop()
    end
end

local function ProbeStart(kind, what)
    probe.active = true
    probe.kind = kind
    probe.what = what
    probe.startAt = GetTime()
    probe.lastActivity = nil
    probe.closedAt = nil
    probe.ownMs = 0
    probe.during, probe.after = NewPhase(), NewPhase()
    probe.curPhase = probe.during
    wipe(frameEvents)
    for _, e in ipairs(PROBE_EVENTS) do Probe:RegisterEvent(e) end
    Probe:SetScript("OnUpdate", ProbeOnUpdate)
end

Probe:SetScript("OnEvent", function(_, event)
    if not probe.active then return end
    ProbeCount(event)
    if SORT_ACTIVITY[event] then probe.lastActivity = GetTime() end
end)

-- Bag sorts: hook every sort entry point this client has. A sort that starts
-- while a loot probe is running is left to that probe.
if C_Container then
    for _, fn in ipairs({ "SortBags", "SortBankBags", "SortAccountBankBags", "SortBank" }) do
        if type(C_Container[fn]) == "function" then
            hooksecurefunc(C_Container, fn, function()
                if JustLootSettings and JustLootSettings.probe and not probe.active then
                    ProbeStart("sort", fn)
                    ProbeCount(fn)
                end
            end)
        end
    end
end

-- Single reusable OnUpdate handler (avoids closure creation per loot event)
local function OnUpdateBody(self, elapsed)
    if not looting then return end
    local numItems = GetNumLootItems()
    if numItems == 0 then
        StopLooting(self)
        CloseLoot()
        return
    end

    -- The client's own requests are still in flight: ask for nothing until they have had
    -- time to land (each cleared slot restarts the wait, see LOOT_SLOT_CLEARED).
    if holdUntil > 0 then
        if GetTime() < holdUntil then return end
        holdUntil = 0
        if sawUnlootable then
            -- The client's requests were answered, one with a refusal: asking for every
            -- leftover again would only repeat it.
            refused = {}
            AskLeftovers(self, numItems)
            return
        end
        BeginLootSweep()
    end

    if scanSlot > 0 then
        if BuildLootQueue(numItems) then TryLootBatch(numItems) end
        return
    end

    if refused then
        AskLeftovers(self, numItems)
        return
    end

    -- Between sweeps, check what's actually left. Locked slots (being rolled
    -- on) can never be taken, so don't burn the stall timer waiting on them.
    -- Wait one response window first so in-flight pickups can land.
    if nextLootSlot == 0 and not firstSweep and sinceCleared + elapsed >= responseWindow then
        local remaining, lootable = CountRemaining(numItems)
        if remaining == 0 then
            StopLooting(self)
            CloseLoot()
            return
        elseif lootable == 0 then
            FinishWithLeftovers(self)
            return
        end
    end

    if numItems >= lastCount and not firstSweep then
        stalledTime = stalledTime + elapsed
    else
        stalledTime = 0
        lastCount = numItems
    end

    -- Stuck: leave the rest for manual handling. If the server refused something as not ours to
    -- take (quest item already carried, roll pending), the one-by-one check below decides instead.
    -- Long enough for one more request and its answer at the measured latency.
    local stallLimit = math.max(MIN_STALLED_TIME, responseWindow * 2 + 0.2)
    if hiddenLoot then stallLimit = math.max(stallLimit, HIDDEN_STALLED_TIME) end
    if not sawUnlootable and stalledTime >= stallLimit then
        StopLooting(self, "stalled")
        return
    end

    -- Finish each pass before considering retries; all requests share the same
    -- per-frame budget (the first batch runs from the loot event itself).
    if nextLootSlot > 0 then
        TryLootBatch(numItems)
        return
    end

    sinceCleared = sinceCleared + elapsed
    if sinceCleared >= responseWindow then
        sinceCleared = 0
        if sawUnlootable then
            -- Earlier requests have had their answers by now: ask one at a time from here.
            refused = {}
            AskLeftovers(self, numItems)
            return
        end
        BeginLootSweep()
        if JustLootSettings.muteSounds and not lootSoundsMuted then
            SetSoundsMuted(LOOT_SOUND_FILES, true)
            lootSoundsMuted = true
        end
        if BuildLootQueue(numItems) then TryLootBatch(numItems) end
    end
end

-- Run one of our handlers, adding its time to the probe while one is running.
local function Timed(handler, ...)
    if not probe.active then return handler(...) end
    local t = debugprofilestop()
    handler(...)
    probe.ownMs = probe.ownMs + debugprofilestop() - t
end

local function OnUpdateHandler(self, elapsed)
    Timed(OnUpdateBody, self, elapsed)
end

-- Debug hooks - log PlaySound/PlaySoundFile calls during loot for ID discovery.
-- Enable with /jl debugsounds, then loot something to see which IDs fire.
hooksecurefunc("PlaySound", function(soundKitID, channel)
    if looting and JustLootSettings and JustLootSettings.debugSounds then
        print("|cff00ff00JustLoot|r [sound] PlaySound id=" .. tostring(soundKitID) .. " channel=" .. tostring(channel))
    end
end)
hooksecurefunc("PlaySoundFile", function(soundFile, channel)
    if looting and JustLootSettings and JustLootSettings.debugSounds then
        print("|cff00ff00JustLoot|r [sound] PlaySoundFile file=" .. tostring(soundFile) .. " channel=" .. tostring(channel))
    end
end)

-- Single source of truth: drives defaults, the options panel, and /jl commands.
local OPTIONS = {
    { key = "enabled", cmd = "toggle", default = true,
      label = "Enable auto-loot", short = "auto-loot",
      tooltip = "Master switch. Loots in small batches each frame, without opening Blizzard's loot window when your bags have room for everything." },
    { key = "autoConfirmBind", cmd = "autobind", default = true,
      label = "Auto-confirm Bind-on-Pickup", short = "auto-confirm BoP",
      tooltip = "Skips the \"this will bind to you\" popup." },
    { key = "autoConfirmRoll", cmd = "autoroll", default = false,
      label = "Auto-confirm loot rolls", short = "auto-confirm loot rolls",
      tooltip = "Skips the confirmation popup on Need/Greed/Disenchant rolls. Off by default: that popup is your chance to back out of a misclicked roll on an item that binds to you. Needs Enable auto-loot on." },
    { key = "closeUnlootable", cmd = "autoclose", default = true,
      label = "Close when only unlootable items remain", short = "auto-close leftovers",
      tooltip = "Closes the loot window once only items you can't take are left: quest items you already carry, or items still being rolled on (rolls continue normally)." },
    { key = "muteSounds", cmd = "mutesounds", default = true,
      label = "Debounce loot sounds", short = "debounce loot SFX",
      tooltip = "Suppresses duplicate item pickup sounds while auto-looting." },
    { key = "debugSounds", cmd = "debugsounds", default = false,
      label = "Debug: log sounds during loot", short = "debug sounds",
      tooltip = "Prints every sound fired while looting, for FileDataID discovery." },
    { key = "probe", cmd = "probe", default = false,
      label = "Debug: loot & bag sort timing probe", short = "loot/sort timing probe",
      tooltip = "After each loot or bag sort, prints frame times, the events and busiest addons in the worst frame, and the time JustLoot itself spent." },
}

local settingsCategory

-- Native Settings API (Retail 11.0+) - no Ace/LibStub dependency for a handful of checkboxes.
-- RegisterAddOnSetting binds each checkbox straight to JustLootSettings[key],
-- so there is no get/set plumbing and no second copy of the state.
local function BuildOptionsPanel()
    if settingsCategory or not Settings or not Settings.RegisterAddOnSetting then return end
    local category = Settings.RegisterVerticalLayoutCategory("JustLoot")
    for _, o in ipairs(OPTIONS) do
        local setting = Settings.RegisterAddOnSetting(
            category, "JustLoot_" .. o.key, o.key, JustLootSettings,
            Settings.VarType.Boolean, o.label, o.default)
        Settings.CreateCheckbox(category, setting, o.tooltip)
    end
    if Settings.SetOnValueChangedCallback then
        Settings.SetOnValueChangedCallback("JustLoot_enabled", function()
            if not JustLootSettings.enabled then RestorePanel() end
        end)
    end
    Settings.RegisterAddOnCategory(category)
    settingsCategory = category
end

local function HandleEvent(self, event, ...)
    if event == "PLAYER_LOGIN" then
        if type(JustLootSettings) ~= "table" then
            JustLootSettings = {}
        end
        -- Auto-confirm rolls used to default on, and login wrote that default into the saved
        -- settings, so a saved true can't be told from a choice: turn it off once.
        if not JustLootSettings.rollConfirmReset then
            JustLootSettings.rollConfirmReset = true
            if JustLootSettings.autoConfirmRoll then
                JustLootSettings.autoConfirmRoll = false
                print("|cff00ff00JustLoot|r auto-confirm loot rolls is now off by default and was turned off. Turn it back on with /jl autoroll or in the options.")
            end
        end
        for _, o in ipairs(OPTIONS) do
            if JustLootSettings[o.key] == nil then
                JustLootSettings[o.key] = o.default
            end
        end
        BuildOptionsPanel()
        -- Zero delay on built-in auto-loot. Only while enabled: the CVar is Blizzard's own
        -- Auto Loot option, which a player who switched JustLoot off must be able to keep off.
        if JustLootSettings.enabled then
            SetCVar("autoLootDefault", 1)
            SetCVar("autoLootRate", 0)
        end
        -- AoE loot is always on in Retail since MoP (no CVar needed)
    elseif event == "PLAYER_ENTERING_WORLD" then
        RestorePanel()
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
        if event == "LOOT_READY" then
            -- Left over from an earlier loot (closed before its LOOT_OPENED).
            if not hiddenLoot then RestorePanel() end
        elseif tookPanel then
            if hiddenLoot then
                openedSeen = true
                -- Blizzard's window plays this only when it shows.
                local _, fromItem = ...
                if fromItem == true and PlaySound and SOUNDKIT then
                    PlaySound(SOUNDKIT.UI_CONTAINER_ITEM_OPEN)
                end
            else
                -- The loot we took it for is closed: LootFrame missed this one, so it is hidden.
                RestorePanel()
                hiddenLoot = GetNumLootItems() > 0
            end
        end

        if not JustLootSettings or not JustLootSettings.enabled then
            return
        end

        -- Respect the loot key toggle (shift by default disables auto-loot)
        if IsModifiedClick("AUTOLOOTTOGGLE") then
            return
        end

        -- Prevent overlapping loot attempts
        if looting or lootSessionPaused then return end
        looting = true
        if JustJunk and type(JustJunk.SetAutoLootActive) == "function" then
            JustJunk.SetAutoLootActive(true)
        end
        stalledTime = 0
        sinceCleared = 0
        lastCount = GetNumLootItems()
        responseWindow = ResponseWindow()
        firstSweep = true
        sawUnlootable = false
        sawItemStays = false

        -- Suppress error text and mute error sounds (always - prevents stutter)
        errorTextWasShown = UIErrorsFrame:IsEventRegistered("UI_ERROR_MESSAGE")
        UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")
        SetSoundsMuted(ERROR_SOUND_FILES, true)

        if lastCount == 0 then
            StopLooting(self)
            CloseLoot()
            return
        end

        -- Before the first batch, so a bags-full error it raises already closes a hidden loot.
        -- A session started from LOOT_OPENED is too late: LootFrame has had the event.
        if event == "LOOT_READY" and CanHidePanel(lastCount) then HidePanel() end

        -- The looting/lootSessionPaused guard above keeps a READY+OPENED pair
        -- from adding a second batch.
        if ClientAutoLoots((...)) then
            -- The client asked for every slot already: the first sweep waits (OnUpdate).
            holdUntil = GetTime() + responseWindow
            lootQueue = {}
            nextLootSlot = 0
            scanSlot = 0
        else
            -- First batch right away so the stall timer starts from real requests.
            holdUntil = 0
            BeginLootSweep()
            if BuildLootQueue(lastCount) then TryLootBatch(lastCount) end
        end

        -- A bags-full error raised by that batch already stopped us and handed
        -- off; don't restart the retry loop behind JustJunk's back.
        if looting then
            self:SetScript("OnUpdate", OnUpdateHandler)
        end
    elseif event == "LOOT_BIND_CONFIRM" then
        if JustLootSettings and JustLootSettings.autoConfirmBind then
            local slot = ...
            if slot then
                ConfirmLootSlot(slot)
                StaticPopup_Hide("LOOT_BIND")
            end
        end
    elseif event == "CONFIRM_LOOT_ROLL" or event == "CONFIRM_DISENCHANT_ROLL" then
        -- Both use Blizzard's CONFIRM_LOOT_ROLL popup.
        if JustLootSettings and JustLootSettings.enabled and JustLootSettings.autoConfirmRoll then
            local rollID, rollType = ...
            if rollID then
                ConfirmLootRoll(rollID, rollType)
                StaticPopup_Hide("CONFIRM_LOOT_ROLL")
            end
        end
    elseif event == "UI_ERROR_MESSAGE" then
        -- Abort ONLY on bags-full. "Can't take that" refusals (quest item already
        -- carried, roll pending) start the one-by-one check of the leftovers.
        -- Unrelated combat error spam must not stop a loot.
        local _, msg = ...
        local refusal = looting and msg and UnlootableErrorKind(msg)
        if refusal then
            sawUnlootable = true
            if refusal == "stays" then sawItemStays = true end
            if askSlot then
                refused[askSlot] = true
                askSlot = nil
            elseif OnlyRefusedLeft() then
                FinishWithLeftovers(self)
            end
        elseif looting and msg and ABORT_ERRORS[msg] then
            StopLooting(self, "stalled")
            -- Errors were suppressed during the loot - surface this one so the
            -- reason automation stopped isn't silent.
            UIErrorsFrame:AddMessage(msg, 1.0, 0.1, 0.1)
        end
    elseif event == "LOOT_SLOT_CLEARED" then
        -- Server confirmed a slot was taken - reset stall timer immediately
        if looting then
            stalledTime = 0
            sinceCleared = 0
            -- The client's own loot is still landing: keep out of its way a little longer.
            if holdUntil > 0 then holdUntil = GetTime() + responseWindow end
            local numItems = GetNumLootItems()
            lastCount = numItems
            local remaining, lootable = 0, 0
            if numItems > 0 then remaining, lootable = CountRemaining(numItems) end
            if remaining == 0 then
                StopLooting(self)
                CloseLoot()
            elseif not askSlot and (lootable == 0 or OnlyRefusedLeft()) then
                -- Only locked or refused slots are left, and none has a request of ours out.
                FinishWithLeftovers(self)
            end
        end
    elseif event == "LOOT_CLOSED" then
        -- Loot window closed externally
        if looting then
            StopLooting(self)
        end
        lootSessionPaused = false
        hiddenLoot = false
        if tookPanel then
            if openedSeen then
                RestorePanel()
            else
                local id = takeId
                C_Timer.After(CLOSE_GRACE, function()
                    if takeId == id then RestorePanel() end
                end)
            end
        end
    end
end

-- The probe starts here rather than on its own frame so JustLoot's handling of
-- the very first loot event is timed too.
JustLoot:SetScript("OnEvent", function(self, event, ...)
    if event == "LOOT_READY" or event == "LOOT_OPENED" then
        -- A new window during the previous loot's tail, or during a bag sort's
        -- probe: report that one first.
        if probe.active and (probe.kind == "sort" or probe.closedAt) then ProbeStop() end
        if not probe.active and JustLootSettings and JustLootSettings.probe then ProbeStart("loot") end
    end
    if probe.active then
        ProbeCount(event)
        if event == "LOOT_CLOSED" and probe.kind == "loot" and not probe.closedAt then probe.closedAt = GetTime() end
    end
    Timed(HandleEvent, self, event, ...)
end)

JustLoot:RegisterEvent("PLAYER_LOGIN")
JustLoot:RegisterEvent("PLAYER_ENTERING_WORLD")
JustLoot:RegisterEvent("LOOT_READY")
JustLoot:RegisterEvent("LOOT_OPENED") -- fallback: LOOT_READY can be missed on fast re-loots
JustLoot:RegisterEvent("LOOT_CLOSED")
JustLoot:RegisterEvent("LOOT_SLOT_CLEARED")
JustLoot:RegisterEvent("LOOT_BIND_CONFIRM")
JustLoot:RegisterEvent("CONFIRM_LOOT_ROLL")
JustLoot:RegisterEvent("CONFIRM_DISENCHANT_ROLL")
JustLoot:RegisterEvent("UI_ERROR_MESSAGE")

SLASH_JUSTLOOT1 = "/justloot"
SLASH_JUSTLOOT2 = "/jl"
SlashCmdList["JUSTLOOT"] = function(msg)
    local cmd = strlower(strtrim(msg or ""))

    local function colorBool(v) return v and "|cff00ff00on|r" or "|cffff0000off|r" end

    local toggle
    for _, o in ipairs(OPTIONS) do
        if o.cmd == cmd then toggle = o break end
    end

    if toggle then
        JustLootSettings[toggle.key] = not JustLootSettings[toggle.key]
        if toggle.key == "enabled" and not JustLootSettings.enabled then RestorePanel() end
        print("|cff00ff00JustLoot|r " .. toggle.short .. ": " .. colorBool(JustLootSettings[toggle.key]))
        return
    end

    -- Bare /jl opens the panel. Only falls through to help if Settings is unavailable.
    if cmd == "" or cmd == "config" or cmd == "options" then
        if settingsCategory then
            Settings.OpenToCategory(settingsCategory:GetID())
            return
        end
        print("|cff00ff00JustLoot|r options panel unavailable - commands:")
    elseif cmd == "status" then
        print("|cff00ff00JustLoot v" .. ADDON_VERSION .. "|r")
        for _, o in ipairs(OPTIONS) do
            print("  " .. o.label .. ": " .. colorBool(JustLootSettings[o.key]))
        end
        return
    end

    print("|cff00ff00JustLoot v" .. ADDON_VERSION .. "|r")
    print("|cffFFD700/jl|r - Open the options panel")
    for _, o in ipairs(OPTIONS) do
        print("|cffFFD700/jl " .. o.cmd .. "|r - Toggle " .. o.short)
    end
    print("|cffFFD700/jl status|r - Show all settings")
    print("|cffFFD700/jl help|r - Show this list")
end
