# Development tooling

All commands run from the checkout root unless stated.

## Tests

`python tools/run_lua_tests.py` (needs `pip install lupa`):

1. Load test: every Lua file the `.toc` lists is compiled and run at file scope under Lua
   5.1, once per client in the `## Interface:` line (Retail 12.x, Forever 1.x). Missing WoW
   globals are permissive stubs, so this catches syntax and file-scope errors, not behavior.
2. Any `test_*.py` in the root or `tests/`, each in its own process. These load
   `JustLoot.lua` under their own minimal stubs for checks that need no loot window (for
   example `tests/test_login_cvars.py`).

Behavior tests for the loot loop live in JustJunk, because they cover the JustLoot/JustJunk
handoff: `cd ..\JustJunk; python tools/run_lua_tests.py` loads `..\JustLoot\JustLoot.lua`
into a mock environment (`Tests/JunkDisposal.lua`, `LoadJustLoot`). It reads this checkout,
not the runtime copy.

On 2026-12-11 three of those tests failed against this checkout ("hands off full bags after
stopping and restoring the loot UI", "stalled timeout hands off even without a bags-full error
event", "handoff stays optional and does not offer deletion with free bag space"). Each
asserts that the Blizzard loot frame is shown after a stall, which JustLoot no longer does on
purpose (`StopLooting`); the tests predate that change.

## Lint

`.\tools\check.ps1` (whole addon) or `.\tools\check.ps1 JustLoot.lua`. Exit 0 clean,
1 problems, 2 no checker.

- luacheck with [.luacheckrc](../.luacheckrc): undefined and accidental globals, unused
  locals. `read_globals` is the list of WoW APIs the code uses; add a name only after
  confirming the API in both clients' UI source.
- Lua 5.1 compile limits (60 upvalues, 200 locals per function) via `luasyntax.py`, which
  needs `pip install luaparser`.
- `luacheck.exe` and `luasyntax.py` are not committed. The script takes them from `tools/`
  when present, otherwise from the sibling `..\JustAC\tools`.

The local editor hook in `.claude/` (local, gitignored) runs the same check after each edit to
a `.lua` file.

## Deploy

Both clients load `D:\.src\WOW\runtime\JustLoot\JustLoot` through junctions. From the checkout:

- `python ..\..\tools\deploy.py JustLoot` shows the plan.
- `python ..\..\tools\deploy.py --apply JustLoot` copies the `.toc`, the files it
  loads and any other file already in the runtime (today `LICENSE`), refuses Lua that does not
  compile, re-hashes everything and checks the Retail and Forever junctions. It never deletes.

Documentation, tools and contributor files are not deployed.

## Build and release

- `.\build.ps1` makes a local test zip in `dist/` from `JustLoot.toc`, `JustLoot.lua` and
  `LICENSE`. It is not part of publishing.
- Publishing: tag `vX.Y.Z` and push the tag. [release.yml](../.github/workflows/release.yml)
  trims [CHANGELOG.md](../CHANGELOG.md) to its newest `## [X.Y.Z] - date` entry and runs the
  BigWigs packager with `-g retail`, uploading to the CurseForge project in the `.toc`
  (`X-Curse-Project-ID`) with the `CF_API_KEY` repository secret. [.pkgmeta](../.pkgmeta)
  lists what the package leaves out.
- Before tagging: move `UNRELEASED.md` notes into a new CHANGELOG entry and set the version in
  the `.toc` `Version` and `Title` lines and `ADDON_VERSION` in `JustLoot.lua`. There is no
  release script; all of this needs the owner's authorization.
