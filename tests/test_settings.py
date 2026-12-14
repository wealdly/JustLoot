"""The options panel holds only player settings; loot sounds are always muted on retries.

Run: python tests/test_settings.py (needs pip install lupa)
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
JustJunk = false
C_Item = false
GetLootSlotLink = false
Enum = { LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 } }
function SetCVar() end
function GetCVar() return "1" end
function IsModifiedClick() return false end
function GetNetStats() return 0, 0, 80, 80 end
function strlower(s) return string.lower(s) end
function strtrim(s) return (string.gsub(s, "^%s*(.-)%s*$", "%1")) end
printed = {}
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end

hooked = {}
function hooksecurefunc(a, b)
    hooked[#hooked + 1] = type(a) == "string" and a or b
end

panelKeys, tooltips = {}, {}
Settings = {
    VarType = { Boolean = "boolean" },
    RegisterVerticalLayoutCategory = function() return { GetID = function() return 1 end } end,
    RegisterAddOnSetting = function(_, _, key) panelKeys[#panelKeys + 1] = key; return { key = key } end,
    CreateCheckbox = function(_, setting, tooltip) tooltips[setting.key] = tooltip end,
    SetOnValueChangedCallback = function() end,
    RegisterAddOnCategory = function() end,
    OpenToCategory = function() end,
}

muted = {}
function MuteSoundFile(id) muted[id] = true end
function UnmuteSoundFile(id) muted[id] = nil end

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
function Fire(event, ...) frames[1].scripts.OnEvent(frames[1], event, ...) end

-- One item that never clears, so JustLoot keeps sweeping.
function GetNumLootItems() return 1 end
function GetLootSlotType() return Enum.LootSlotType.Item end
function GetLootSlotInfo() return 0, "Loot", 1, nil, 1, false, false, nil end
function LootSlot() end
function CloseLoot() end

function Login(saved)
    JustLootSettings = saved
    Fire("PLAYER_LOGIN")
end
function Slash(msg)
    printed = {}
    SlashCmdList.JUSTLOOT(msg)
    return #printed, printed[1] or ""
end
-- Loots for `seconds` and reports whether the pickup sound was muted along the way.
function LootFor(seconds)
    local wasMuted = false
    Fire("LOOT_READY", true)
    while now < seconds do
        now = now + 1 / 60
        local onUpdate = frames[1].scripts.OnUpdate
        if onUpdate then onUpdate(frames[1], 1 / 60) end
        wasMuted = wasMuted or muted[567517] == true
    end
    Fire("LOOT_CLOSED")
    return wasMuted, muted[567517] == true
end
"""


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(ENV)
    lua.eval("function(path) return assert(loadfile(path))('JustLoot', {}) end")(
        os.path.join(ROOT, "JustLoot.lua"))
    g = lua.globals()
    failures = 0

    def check(ok, text):
        nonlocal failures
        if not ok:
            failures += 1
            print(f"FAIL {text}")

    hooked = list(g.hooked.values())
    for fn in ("PlaySound", "PlaySoundFile"):
        check(fn not in hooked, f"{fn} must not be hooked, hooks: {hooked}")

    g.Login(lua.table_from({"muteSounds": False, "debugSounds": True}))
    keys = list(g.panelKeys.values())
    expected = ["enabled", "autoConfirmBind", "autoConfirmRoll", "closeUnlootable"]
    check(keys == expected, f"options panel should hold {expected}, got {keys}")
    bindTip = g.tooltips["autoConfirmBind"] or ""
    check("Needs Enable auto-loot on." in bindTip, f"bind tooltip should name its requirement, got {bindTip!r}")
    for key in ("muteSounds", "debugSounds"):
        check(g.JustLootSettings[key] is None, f"removed setting {key} should be dropped from saved settings")

    wasMuted, stillMuted = g.LootFor(1.0)
    check(wasMuted, "loot sounds should be muted on retries even with a saved muteSounds = false")
    check(not stillMuted, "loot sounds must be unmuted when the loot ends")

    for cmd in ("debugsounds", "mutesounds"):
        lines, first = g.Slash(cmd)
        check("JustLoot v" in first and lines > 1, f"/jl {cmd} should be gone (prints help), got {first!r}")
        check(g.JustLootSettings[cmd] is None, f"/jl {cmd} must not write a setting")

    check(g.JustLootSettings.probe is False, "probe should default off")
    _, first = g.Slash("probe")
    check(g.JustLootSettings.probe is True and "probe" in first, f"/jl probe should toggle the probe, got {first!r}")
    g.Slash("probe")
    check(g.JustLootSettings.probe is False, "/jl probe should toggle the probe back off")

    print("PASS" if not failures else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
