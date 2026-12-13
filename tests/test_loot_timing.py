"""Auto-loot must close the loot as soon as nothing it can take is left.

The client's own auto-loot asks for every slot before JustLoot sees the loot event. Once the
server has answered (a clear, or a "can't take that" refusal), JustLoot has nothing to wait
for. These timelines run at 60 fps with an 80 ms round trip and check when CloseLoot happens
and how many requests JustLoot sends itself.

Run: python tests/test_loot_timing.py (needs pip install lupa)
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
JustJunk = false
C_Item = false
GetLootSlotLink = false
ERR_ITEM_MAX_COUNT = "You can't carry any more of those items."
ERR_LOOT_ROLL_PENDING = "That item is still being rolled for"
ERR_LOOT_GONE = "Already looted"
Enum = { LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 } }
function GetCVar() return "1" end
function IsModifiedClick() return false end
function MuteSoundFile() end
function UnmuteSoundFile() end
function GetNetStats() return 0, 0, 80, 80 end

now = 0
function GetTime() return now end
UIErrorsFrame = {
    RegisterEvent = function() end,
    UnregisterEvent = function() end,
    IsEventRegistered = function() return true end,
    AddMessage = function() end,
}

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

-- loot[slot] = { locked = bool, quest = bool }; nil once taken.
loot, numSlots, ownRequests, closedAt = {}, 0, 0, false
function GetNumLootItems() return closedAt and 0 or numSlots end
function GetLootSlotType(slot)
    if closedAt or not loot[slot] then return Enum.LootSlotType.None end
    return Enum.LootSlotType.Item
end
function GetLootSlotInfo(slot)
    local l = loot[slot]
    if not l then return nil end
    return 0, "Loot", 1, nil, 1, l.locked, l.quest, nil
end
function LootSlot() ownRequests = ownRequests + 1 end
function CloseLoot()
    if closedAt then return end
    closedAt = now
    Fire("LOOT_CLOSED")
end

function Fire(event, ...)
    frames[1].scripts.OnEvent(frames[1], event, ...)
end

function Tick(dt)
    now = now + dt
    local onUpdate = frames[1].scripts.OnUpdate
    if onUpdate then onUpdate(frames[1], dt) end
end

-- slots: list of { locked, quest }. Starts an auto-looted loot at time 0.
function Open(slots, closeUnlootable)
    Fire("LOOT_CLOSED") -- end whatever the previous timeline left running
    loot, numSlots, ownRequests, closedAt, now = {}, #slots, 0, false, 0
    for i, s in ipairs(slots) do loot[i] = { locked = s[1], quest = s[2] } end
    JustLootSettings = { enabled = true, closeUnlootable = closeUnlootable, muteSounds = false }
    Fire("LOOT_READY", true)
    Fire("LOOT_OPENED", true)
end

-- Run frames until time t, then deliver the server's answers that arrive at t.
function RunTo(t)
    while now + 1 / 60 <= t + 1e-9 do Tick(1 / 60) end
    now = t
end
function Clear(slot)
    loot[slot] = nil
    Fire("LOOT_SLOT_CLEARED", slot)
end
function Refuse(msg)
    Fire("UI_ERROR_MESSAGE", 1, msg or ERR_ITEM_MAX_COUNT)
end
"""

RTT = 0.08
FRAME = 1 / 60


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(ENV)
    lua.eval("function(path) return assert(loadfile(path))('JustLoot', {}) end")(
        os.path.join(ROOT, "JustLoot.lua"))
    g = lua.globals()
    failures = []

    def table(rows):
        return lua.table_from([lua.table_from(r) for r in rows])

    def check(name, ok, detail):
        if not ok:
            failures.append(f"{name}: {detail}")
            print(f"FAIL {name}: {detail}")

    def closed():
        return None if g.closedAt is False else g.closedAt

    # Item plus an item someone is rolling on: the clear that leaves only the locked one ends it.
    for close_unlootable, want_state in ((True, None), (False, "leftovers")):
        name = f"locked leftover closeUnlootable={close_unlootable}"
        g.Open(table([[False, False], [True, False]]), close_unlootable)
        g.RunTo(RTT)
        g.Clear(1)
        state = g.JustLoot_LootState()
        if close_unlootable:
            check(name, closed() is not None and closed() <= RTT,
                  f"closed at {closed()}, want at the clear ({RTT})")
        else:
            check(name, closed() is None and state == want_state,
                  f"state {state!r} closed {closed()}, want {want_state!r} at the clear")
        check(name, g.ownRequests == 0, f"{g.ownRequests} extra requests")

    # Item plus a quest item already carried: the client's own request was refused.
    for order in ("refuse-first", "clear-first"):
        name = f"refused quest item, {order}"
        g.Open(table([[False, False], [False, True]]), True)
        g.RunTo(RTT)
        if order == "refuse-first":
            g.Refuse()
            g.RunTo(RTT + FRAME)
            g.Clear(1)
        else:
            g.Clear(1)
            g.RunTo(RTT + FRAME)
            g.Refuse()
        check(name, closed() is not None and closed() <= RTT + FRAME + 1e-9,
              f"closed at {closed()}, want at the last answer ({RTT + FRAME:.3f})")
        check(name, g.ownRequests == 0, f"{g.ownRequests} requests for a slot already refused")

    # A roll-pending refusal may belong to the locked slot: an unanswered item must not be dropped.
    name = "roll refusal with an item still in flight"
    g.Open(table([[False, False], [True, False]]), True)
    g.RunTo(RTT)
    g.Refuse(g.ERR_LOOT_ROLL_PENDING)
    check(name, closed() is None, f"closed at {closed()} before the item's answer")
    g.RunTo(RTT + FRAME)
    g.Clear(1)
    check(name, closed() is not None and closed() <= RTT + FRAME + 1e-9,
          f"closed at {closed()}, want at the item's clear")

    # A refusal whose own slot then clears (the roll resolved, or someone else took it) does not
    # make the one slot left a refused one: that item's answer is still to come.
    for name, rows, msg, cleared, waiting in (
            ("roll resolved after its refusal", [[True, False], [False, False]],
             "ERR_LOOT_ROLL_PENDING", 1, 2),
            ("gone slot cleared after its refusal", [[False, False], [False, False]],
             "ERR_LOOT_GONE", 2, 1)):
        for close_unlootable in (True, False):
            label = f"{name} closeUnlootable={close_unlootable}"
            g.Open(table(rows), close_unlootable)
            g.RunTo(RTT)
            g.Refuse(g[msg])
            g.RunTo(RTT + FRAME)
            g.Clear(cleared)
            state = g.JustLoot_LootState()
            check(label, closed() is None and state == "looting",
                  f"state {state!r} closed {closed()} before slot {waiting}'s answer")
            g.RunTo(RTT + 2 * FRAME)
            g.Clear(waiting)
            check(label, closed() is not None and closed() <= RTT + 2 * FRAME + 1e-9,
                  f"closed at {closed()}, want at slot {waiting}'s clear")

    # Two quest items refused: which one is unknown, so ask one at a time, without a sweep.
    name = "two refused leftovers"
    g.Open(table([[False, False], [False, True], [False, True]]), True)
    g.RunTo(RTT)
    g.Refuse()
    g.Refuse()
    g.Clear(1)
    g.RunTo(RTT + 0.3)
    check(name, g.ownRequests == 1, f"{g.ownRequests} requests when the hold ended, want 1")

    print("PASS" if not failures else f"{len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
