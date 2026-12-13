"""Blizzard's loot window must not be built or shown for a loot JustLoot empties by itself.

LootFrame stops listening to LOOT_OPENED for such a loot and gets it back afterwards. The stub
LootFrame models Blizzard_UIPanels_Game\\Mainline\\LootFrame.lua: it hears events only while
registered, and on LOOT_OPENED it runs Open() (the costly part) and shows itself; it is
created before any addon, so it hears an event before JustLoot does.

Run: python tests/test_loot_panel.py (needs pip install lupa)
"""
import os
import sys

import lupa.lua51 as lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

ENV = r"""
local function stub()
    return setmetatable({}, {
        __index = function(t, k) local v = stub(); rawset(t, k, v); return v end,
        __call = function() return stub() end,
    })
end
setmetatable(_G, { __index = function(t, k) local v = stub(); rawset(t, k, v); return v end })
SlashCmdList = {}
Settings = nil
strlower, strtrim = string.lower, function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
C_Item = false
GetLootSlotLink = false
ERR_INV_FULL = "Inventory is full."
ERR_ITEM_MAX_COUNT = "You can't carry any more of those items."
Enum = { LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 } }
BACKPACK_CONTAINER, NUM_BAG_SLOTS = 0, 4
SOUNDKIT = { UI_CONTAINER_ITEM_OPEN = 1 }
function PlaySound() end
function PlaySoundFile() end
function GetCVar() return "1" end
shift, fishing = false, false
function IsModifiedClick() return shift end
function IsFishingLoot() return fishing end
function MuteSoundFile() end
function UnmuteSoundFile() end
function GetNetStats() return 0, 0, 80, 80 end
now = 0
function GetTime() return now end
printed = {}
function print(msg) printed[#printed + 1] = msg end

errorText = true
UIErrorsFrame = {
    RegisterEvent = function() errorText = true end,
    UnregisterEvent = function() errorText = false end,
    IsEventRegistered = function() return errorText end,
    AddMessage = function() end,
}

freeSlots = 10
C_Container = { GetContainerNumFreeSlots = function(bag)
    if bag == 0 then return freeSlots, 0 end
    return 0, 0
end }

timers = {}
C_Timer = { After = function(delay, fn) timers[#timers + 1] = { at = now + delay, fn = fn } end }
function RunTimers(t)
    now = t
    local due = timers
    timers = {}
    for _, timer in ipairs(due) do
        if timer.at <= t + 1e-9 then timer.fn() else timers[#timers + 1] = timer end
    end
end

-- Blizzard's LootFrame.
panelEvents = { LOOT_OPENED = true, LOOT_CLOSED = true }
panelShown, panelOpens = false, 0
LootFrame = {
    RegisterEvent = function(_, e) panelEvents[e] = true end,
    UnregisterEvent = function(_, e) panelEvents[e] = nil end,
    IsEventRegistered = function(_, e) return panelEvents[e] == true end,
    IsShown = function() return panelShown end,
    Show = function() error("addon code showed LootFrame") end,
}
local function PanelOnEvent(event)
    if event == "LOOT_OPENED" then
        panelOpens = panelOpens + 1
        panelShown = true
    elseif event == "LOOT_CLOSED" then
        panelShown = false
    end
end

local frames = {}
function CreateFrame()
    local frame = stub()
    local scripts = {}
    rawset(frame, "scripts", scripts)
    rawset(frame, "SetScript", function(_, name, fn) scripts[name] = fn end)
    rawset(frame, "RegisterEvent", function() end)
    rawset(frame, "UnregisterEvent", function() end)
    frames[#frames + 1] = frame
    return frame
end

log = {}
JustJunk = {
    SetAutoLootActive = function() end,
    OnLootStalled = function() log[#log + 1] = "stalled" end,
}

-- loot[slot] = { locked = bool, money = bool }; nil once taken. sources[slot] = GUID.
loot, sources, numSlots, isOpen = {}, {}, 0, false
function GetNumLootItems() return isOpen and numSlots or 0 end
function GetLootSlotType(slot)
    if not isOpen or not loot[slot] then return Enum.LootSlotType.None end
    return loot[slot].money and Enum.LootSlotType.Money or Enum.LootSlotType.Item
end
function GetLootSlotInfo(slot)
    local l = isOpen and loot[slot]
    if not l then return nil end
    return 0, "Loot", 1, nil, 1, l.locked, false, nil
end
function GetLootSourceInfo(slot)
    if isOpen and loot[slot] then return sources[slot], 1 end
end
function LootSlot() end
function CloseLoot()
    if not isOpen then return end
    isOpen = false
    log[#log + 1] = "closed"
    Fire("LOOT_CLOSED")
end

function Fire(event, ...)
    if panelEvents[event] then PanelOnEvent(event, ...) end
    frames[1].scripts.OnEvent(frames[1], event, ...)
end
function Tick(dt)
    now = now + dt
    local onUpdate = frames[1].scripts.OnUpdate
    if onUpdate then onUpdate(frames[1], dt) end
end
function RunFor(seconds)
    local stop = now + seconds
    while now < stop - 1e-9 do Tick(1 / 60) end
end

-- slots: list of { locked, money }; source: the GUID every slot comes from.
function Loot(slots, source, opts)
    opts = opts or {}
    loot, sources, numSlots, isOpen, log = {}, {}, #slots, true, {}
    panelOpens = 0
    for i, s in ipairs(slots) do
        loot[i] = { locked = s[1], money = s[2] }
        sources[i] = source
    end
    if not opts.noReady then Fire("LOOT_READY", true) end
    if not opts.noOpened then Fire("LOOT_OPENED", true) end
end
function TakeAll()
    for slot = 1, numSlots do
        if loot[slot] and not loot[slot].locked then
            loot[slot] = nil
            Fire("LOOT_SLOT_CLEARED", slot)
        end
    end
end
"""


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(ENV)
    g = lua.globals()
    g.JustLootSettings = lua.table_from({"enabled": True, "closeUnlootable": True, "autoConfirmBind": True,
                                       "muteSounds": False})
    lua.eval("function(path) return assert(loadfile(path))('JustLoot', {}) end")(
        os.path.join(ROOT, "JustLoot.lua"))
    failures = []

    def rows(*slots):
        return lua.table_from([lua.table_from(list(s)) for s in slots])

    def check(name, ok, detail):
        if not ok:
            failures.append(name)
            print(f"FAIL {name}: {detail}")

    def registered():
        return bool(g.LootFrame.IsEventRegistered(g.LootFrame, "LOOT_OPENED"))

    def settle():
        """End whatever the previous case left open and clear pending timers."""
        g.CloseLoot()
        g.RunTimers(g.now + 10)
        g.shift, g.fishing, g.freeSlots = False, False, 10
        g.JustLootSettings.enabled = True
        g.JustLootSettings.closeUnlootable = True
        g.JustLootSettings.autoConfirmBind = True
        g.printed = lua.table()

    two_items = rows([False, False], [False, False])

    # An auto-loot JustLoot empties never opens Blizzard's window, and the event comes back after.
    settle()
    g.Loot(two_items, "Creature-1")
    check("auto-loot hides the window", g.panelOpens == 0, f"LootFrame opened {g.panelOpens}x")
    check("event taken while looting", not registered(), "LootFrame still hears LOOT_OPENED")
    g.TakeAll()
    check("auto-loot closes", g.isOpen is False, "loot left open")
    check("event given back on close", registered(), "LootFrame lost LOOT_OPENED")
    check("error text restored", g.errorText is True, "error text left hidden")

    # Loots JustLoot leaves to the player or can't promise to empty keep Blizzard's window.
    for name, setup in (
            ("toggle key held", lambda: setattr(g, "shift", True)),
            ("disabled", lambda: setattr(g.JustLootSettings, "enabled", False)),
            ("fishing", lambda: setattr(g, "fishing", True)),
            ("too few free slots", lambda: setattr(g, "freeSlots", 1)),
            # Blizzard's bind popup needs the loot open until the player answers it.
            ("bind confirm left to the player", lambda: setattr(g.JustLootSettings, "autoConfirmBind", False))):
        settle()
        setup()
        g.Loot(two_items, "Creature-2")
        check(f"{name}: window opens", g.panelOpens == 1, f"LootFrame opened {g.panelOpens}x")
    settle()
    g.JustLootSettings.closeUnlootable = False
    g.Loot(rows([False, False], [True, False]), "Creature-3")
    check("locked slot, keep leftovers: window opens", g.panelOpens == 1, f"opened {g.panelOpens}x")

    # One free bag slot per loot slot is enough.
    settle()
    g.freeSlots = 2
    g.Loot(two_items, "Creature-4")
    check("exactly enough free slots hides the window", g.panelOpens == 0, f"opened {g.panelOpens}x")

    # A loot already left to the player (paused leftovers) does not hide a fresh open.
    settle()
    g.freeSlots = 1
    g.Loot(two_items, "Creature-5")
    g.RunFor(2)
    check("paused: stalled, window kept", g.JustLoot_LootState() == "leftovers" and g.isOpen is True,
          f"state {g.JustLoot_LootState()!r}")
    g.freeSlots = 10
    g.panelOpens = 0
    g.Fire("LOOT_READY", True)
    g.Fire("LOOT_OPENED", True)
    check("paused: next open shows the window", g.panelOpens == 1, f"opened {g.panelOpens}x")

    # LOOT_OPENED without LOOT_READY (a session started from the fallback) never hides the window.
    settle()
    g.Loot(two_items, "Creature-6", lua.table_from({"noReady": True}))
    check("OPENED only: window opens", g.panelOpens == 1, f"opened {g.panelOpens}x")

    # Leftovers on a hidden loot: hand off to JustJunk, then close, tell the player once, and give
    # the same source Blizzard's window the next time it is looted.
    settle()
    g.Loot(two_items, "Creature-7")
    g.RunFor(6)
    log = [g.log[i] for i in range(1, len(g.log) + 1)]
    check("stall on hidden loot: hand off then close", log[:2] == ["stalled", "closed"], f"log {log}")
    check("stall on hidden loot: told once", len(g.printed) == 1, f"{len(g.printed)} messages")
    check("stall on hidden loot: error text restored", g.errorText is True, "error text left hidden")
    check("stall on hidden loot: event given back", registered(), "LootFrame lost LOOT_OPENED")
    g.Loot(two_items, "Creature-7")
    check("held source: window opens", g.panelOpens == 1, f"opened {g.panelOpens}x")
    g.TakeAll()
    g.Loot(two_items, "Creature-7")
    check("held source: forgotten after one open", g.panelOpens == 0, f"opened {g.panelOpens}x")
    g.TakeAll()
    g.Loot(two_items, "Creature-8")
    check("other source still hidden", g.panelOpens == 0, f"opened {g.panelOpens}x")

    # A slow server answer on a hidden loot is waited out, not closed: some sources (pickpocket)
    # lose what is left once closed.
    settle()
    g.Loot(two_items, "Creature-18")
    g.RunFor(1.5)
    check("lag on hidden loot: still open", g.isOpen is True and len(g.printed) == 0,
          f"open {g.isOpen}, {len(g.printed)} messages")
    g.TakeAll()
    check("lag on hidden loot: emptied and closed", g.isOpen is False and len(g.printed) == 0,
          f"open {g.isOpen}, {len(g.printed)} messages")

    # Bags full on a hidden loot, and a refused leftover with "keep leftovers": same handling.
    settle()
    g.Loot(two_items, "Creature-9")
    g.Fire("UI_ERROR_MESSAGE", 1, g.ERR_INV_FULL)
    check("bags full on hidden loot closes", g.isOpen is False and len(g.printed) == 1,
          f"open {g.isOpen}, {len(g.printed)} messages")
    settle()
    g.JustLootSettings.closeUnlootable = False
    g.Loot(two_items, "Creature-10")
    g.Fire("UI_ERROR_MESSAGE", 1, g.ERR_ITEM_MAX_COUNT)
    g.loot[1] = None
    g.Fire("LOOT_SLOT_CLEARED", 1)
    g.RunFor(1)
    check("refused leftover on hidden loot closes", g.isOpen is False and len(g.printed) == 1,
          f"open {g.isOpen}, {len(g.printed)} messages")

    # Without GetLootSourceInfo the next loot gets the window instead.
    settle()
    source_info = g.GetLootSourceInfo
    g.GetLootSourceInfo = None
    g.Loot(two_items, "Creature-11")
    g.RunFor(6)
    g.Loot(two_items, "Creature-12")
    check("no source info: next loot shows the window", g.panelOpens == 1, f"opened {g.panelOpens}x")
    g.TakeAll()
    g.Loot(two_items, "Creature-13")
    check("no source info: only once", g.panelOpens == 0, f"opened {g.panelOpens}x")
    g.GetLootSourceInfo = source_info

    # Never give LootFrame an event JustLoot did not take (another addon has it).
    settle()
    g.LootFrame.UnregisterEvent(g.LootFrame, "LOOT_OPENED")
    g.Loot(two_items, "Creature-14")
    g.TakeAll()
    g.RunTimers(g.now + 10)
    check("event not ours stays off", not registered(), "registered an event JustLoot never took")
    g.LootFrame.RegisterEvent(g.LootFrame, "LOOT_OPENED")

    # Closed before LOOT_OPENED: keep the event a moment so a late OPENED can't open an empty window.
    settle()
    g.Loot(two_items, "Creature-15", lua.table_from({"noOpened": True}))
    g.CloseLoot()
    check("closed before OPENED: still held", not registered(), "given back at once")
    g.Fire("LOOT_OPENED", True)
    check("late OPENED: no window", g.panelOpens == 0, f"opened {g.panelOpens}x")
    g.RunTimers(g.now + 1)
    check("closed before OPENED: given back later", registered(), "never given back")

    # LOOT_READY with no LOOT_OPENED: given back after a timeout.
    settle()
    g.Loot(two_items, "Creature-16", lua.table_from({"noOpened": True}))
    g.RunTimers(g.now + 1)
    check("no OPENED yet: still held", not registered(), "given back too soon")
    g.RunTimers(g.now + 5)
    check("no OPENED: timeout gives it back", registered(), "never given back")

    # Switching JustLoot off gives the event back at once.
    settle()
    g.Loot(two_items, "Creature-17")
    g.SlashCmdList.JUSTLOOT("toggle")
    check("/jl toggle off gives the event back", registered(), "still taken")
    g.JustLootSettings.enabled = True

    print("PASS" if not failures else f"{len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
