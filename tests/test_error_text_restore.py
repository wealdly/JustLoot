"""A loot session must give UIErrorsFrame's error text back as it found it.

Run: python tests/test_error_text_restore.py (needs pip install lupa)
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
function GetCVar() return "0" end
function IsModifiedClick() return false end
function GetNumLootItems() return 0 end
local registered = {}
UIErrorsFrame = {
    RegisterEvent = function(_, event) registered[event] = true end,
    UnregisterEvent = function(_, event) registered[event] = nil end,
    IsEventRegistered = function(_, event) return registered[event] == true end,
    AddMessage = function() end,
}
local scripts = {}
function CreateFrame()
    local frame = stub()
    rawset(frame, "SetScript", function(_, name, fn) scripts[name] = fn end)
    rawset(frame, "RegisterEvent", function() end)
    return frame
end
-- An empty loot starts a session and stops it at once, through StopLooting.
function LootWithErrorText(shown)
    registered.UI_ERROR_MESSAGE = shown or nil
    JustLootSettings = { enabled = true }
    scripts.OnEvent(stub(), "LOOT_READY", false)
    return registered.UI_ERROR_MESSAGE == true
end
"""


def main():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(ENV)
    lua.eval("function(path) return assert(loadfile(path))('JustLoot', {}) end")(
        os.path.join(ROOT, "JustLoot.lua"))
    loot = lua.globals().LootWithErrorText
    failures = 0

    if not loot(True):
        failures += 1
        print("FAIL error text shown before the loot must be shown again after it")

    if loot(False):
        failures += 1
        print("FAIL error text another addon had hidden must stay hidden after a loot")

    print("PASS" if not failures else f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
