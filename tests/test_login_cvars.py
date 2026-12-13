"""PLAYER_LOGIN may force the client's auto-loot CVars only while JustLoot is enabled.

Run: python tests/test_login_cvars.py (needs pip install lupa)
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
cvarWrites = {}
function SetCVar(name, value) cvarWrites[#cvarWrites + 1] = name .. "=" .. tostring(value) end
function GetCVar() return "0" end
Settings = nil
local scripts = {}
function CreateFrame()
    local frame = stub()
    rawset(frame, "SetScript", function(_, name, fn) scripts[name] = fn end)
    rawset(frame, "RegisterEvent", function() end)
    return frame
end
function FireLogin(enabled)
    cvarWrites = {}
    JustLootSettings = { enabled = enabled }
    scripts.OnEvent(stub(), "PLAYER_LOGIN")
    return table.concat(cvarWrites, ",")
end
"""


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(ENV)
    lua.eval("function(path) return assert(loadfile(path))('JustLoot', {}) end")(
        os.path.join(ROOT, "JustLoot.lua"))
    fire = lua.globals().FireLogin
    failures = 0

    written = fire(True)
    if "autoLootDefault=1" not in written:
        failures += 1
        print(f"FAIL enabled login should turn on the client's auto-loot, wrote: {written!r}")

    written = fire(False)
    if written:
        failures += 1
        print(f"FAIL disabled login must leave the player's auto-loot CVars alone, wrote: {written!r}")

    print("PASS" if not failures else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
