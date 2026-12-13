# JustLoot contributor instructions

Single-file Lua auto-loot addon for Retail and WoW Forever: frame-batched loot requests,
auto-confirm of bind/roll popups, and an optional handoff to JustJunk. Read
[JustLoot.toc](JustLoot.toc) for supported interfaces, version and load order; do not
duplicate them here.

## Workflow

- State a short plan (goal, files, verification) before building. Player-visible behavior
  changes and new defaults wait for approval.
- Preserve unrelated work. Do not build, commit, push, tag or publish without authorization.
  Never bump the version unless explicitly requested (it lives in three places: the `.toc`
  `Version` and `Title` lines and `ADDON_VERSION` in [JustLoot.lua](JustLoot.lua)).
- Edit and test in this development checkout, never in `D:\.src\WOW\runtime\JustLoot\JustLoot` or
  through a client addon junction. After every validated change to files the game loads,
  deploy from the checkout with `python ..\..\tools\deploy.py --apply JustLoot`.
  It copies what differs, refuses Lua that will not compile, verifies the runtime against the
  checkout and checks both client junctions. This local deployment has standing
  authorization; it is not a build or a release. Preserve SavedVariables and unrelated files.
- Keep release notes player-facing in `UNRELEASED.md` (create it if absent; it is promoted
  into [CHANGELOG.md](CHANGELOG.md) at release). Tooling, tests and research do not belong
  in player release notes.
- No AI or tooling attribution anywhere in project files or commits (no `Co-Authored-By`,
  "generated with", model names).
- Never name a third-party addon as the cause of a bug. Official integrations and exact
  identifiers (TOC `OptionalDeps`, API names) are fine; elsewhere write the generic kind,
  such as "a loot-window replacement".
- Preserve each file's line endings (`.gitignore`, `.pkgmeta`, `README.md`, `CHANGELOG.md`
  are CRLF; use Python with `newline=''` for those). Comments explain why, not what.
- Cross-addon contracts (`JustLoot_LootState`, the JustJunk calls) are described in
  [Documentation/API.md](Documentation/API.md). Change them only together with their
  consumers, which live in other repos.

## Cross-client correctness

- One file serves both clients. Never guess WoW API behavior: check the matching client UI
  source (`..\..\reference\wow-ui-source` for Retail, `..\..\reference\wow-ui-source-forever`
  for Forever), including
  `Blizzard_APIDocumentationGenerated`.
- Guard APIs one client may lack with an existence check, as the file already does for
  `GetLootSlotLink`, `GetNetStats`, `C_AddOnProfiler`, `Settings.RegisterAddOnSetting` and
  the `C_Container` sort functions.

## Lua safety

- Lua 5.1. Four spaces, camelCase locals, UPPER_SNAKE constants, early returns. Keep
  everything local except the globals listed in [.luacheckrc](.luacheckrc).
- Every exit from a loot session goes through `StopLooting`, which restores error text and
  sound mutes. Never add a path that leaves `UIErrorsFrame` unregistered or sounds muted.
- Never open, fill or call Blizzard's loot window from addon code (`StopLooting` explains why:
  refused in combat and taints the window). The one thing JustLoot changes on `LootFrame` is
  its `LOOT_OPENED` registration, to hide the window for a loot it will empty; a hidden loot
  must never be left open (see "Blizzard's loot window" in
  [Documentation/API.md](Documentation/API.md)).
- Never use `a and b or c` when `b` can be nil or false.

## Validation

- `python tools/run_lua_tests.py` (needs `pip install lupa`): loads every TOC file under
  stubbed Retail and Forever globals. JustLoot's loot-loop behavior is tested from JustJunk:
  `cd ..\JustJunk; python tools/run_lua_tests.py` loads `..\JustLoot\JustLoot.lua`. For a
  logic bug those tests can reach, add the failing test first (in JustJunk's suite only when
  that repo is in scope).
- `.\tools\check.ps1 <changed .lua files>` (or no arguments for the whole addon): luacheck
  plus Lua 5.1 compile limits. Add no errors or warnings.
- Agents cannot drive the game client, so in-game behavior stays unverified until the player
  checks it. After deploying, say so and name what would confirm it: `/jl status` for
  settings, `/jl probe` for loot and bag-sort timing, `/jl debugsounds` for sound IDs, and a
  real loot with full bags or a rolled item for the stall and leftover paths.

## Read only what the task needs

`Documentation/` is this project's wiki and [Documentation/README.md](Documentation/README.md)
is the index; do not create `docs/wiki/`. Start a localized change from the source; open a
page only when the index routes the question there, and read the relevant section. Record a
non-obvious finding in the page that owns the topic, or add a page and an index row when none
does.
