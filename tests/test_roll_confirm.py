"""Loot-roll confirmation stays with the player unless they turn auto-confirm on.

Run: python tests/test_roll_confirm.py (needs pip install lupa)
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
function SetCVar() end
function GetCVar() return "0" end
printed = {}
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
confirmed = 0
function ConfirmLootRoll() confirmed = confirmed + 1 end
bindConfirmed = 0
function ConfirmLootSlot() bindConfirmed = bindConfirmed + 1 end
local scripts = {}
function CreateFrame()
    local frame = stub()
    rawset(frame, "SetScript", function(_, name, fn) scripts[name] = fn end)
    rawset(frame, "RegisterEvent", function() end)
    return frame
end
local frame = stub()
-- Returns the setting after login and how many chat lines the login printed.
function Login(saved)
    printed = {}
    JustLootSettings = saved
    scripts.OnEvent(frame, "PLAYER_LOGIN")
    return JustLootSettings.autoConfirmRoll, #printed, printed[1] or ""
end
function Relog()
    printed = {}
    scripts.OnEvent(frame, "PLAYER_LOGIN")
    return JustLootSettings.autoConfirmRoll, #printed
end
function Roll(event, enabled, autoRoll)
    confirmed = 0
    JustLootSettings.enabled = enabled
    JustLootSettings.autoConfirmRoll = autoRoll
    scripts.OnEvent(frame, event, 7, 1)
    return confirmed
end
function Bind(enabled)
    bindConfirmed = 0
    if enabled ~= nil then JustLootSettings.enabled = enabled end
    scripts.OnEvent(frame, "LOOT_BIND_CONFIRM", 1)
    return bindConfirmed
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

    value, lines, _ = g.Login(lua.table())
    check(value is False, f"new install: auto-confirm rolls should default off, got {value!r}")
    check(lines == 0, f"new install: nothing was changed, so no chat line, got {lines}")
    check(g.Bind() == 1, "new install: bind-on-pickup auto-confirm should still default on")
    lua.execute("JustLootSettings.autoConfirmRoll = true")
    value, lines = g.Relog()
    check(value is True, "a choice made after the reset must survive the next login")
    check(lines == 0, f"the reset is announced once only, got {lines} line(s) on the next login")

    value, lines, line = g.Login(lua.table_from({"enabled": True, "autoConfirmRoll": True, "autoConfirmBind": True}))
    check(value is False, f"existing install: the old default should be reset to off, got {value!r}")
    check(lines == 1, f"existing install: expected one chat line, got {lines}")
    check("/jl autoroll" in line, f"the chat line should say how to turn it back on, got {line!r}")
    check(g.Bind() == 1, "existing install: bind-on-pickup auto-confirm must not change")
    value, lines = g.Relog()
    check(value is False and lines == 0, f"second login: no change and no chat line, got {value!r}, {lines}")

    value, lines, _ = g.Login(lua.table_from({"enabled": True, "autoConfirmRoll": False}))
    check(value is False and lines == 0, f"already off: no chat line, got {value!r}, {lines}")

    for event in ("CONFIRM_LOOT_ROLL", "CONFIRM_DISENCHANT_ROLL"):
        check(g.Roll(event, True, True) == 1, f"{event}: on + enabled should confirm")
        check(g.Roll(event, True, False) == 0, f"{event}: off must leave the popup to the player")
        check(g.Roll(event, False, True) == 0, f"{event}: must do nothing while JustLoot is disabled")

    lua.execute("JustLootSettings.autoConfirmBind = true")
    check(g.Bind(True) == 1, "bind-on-pickup: on + enabled should confirm")
    check(g.Bind(False) == 0, "bind-on-pickup: must do nothing while JustLoot is disabled")

    print("PASS" if not failures else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
