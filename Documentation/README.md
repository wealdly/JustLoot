# Documentation index

Use this as a router, not a reading list. Read the one section that answers the question;
inspect [JustLoot.lua](../JustLoot.lua) when implementation facts are needed. Version,
interfaces and load order live in [JustLoot.toc](../JustLoot.toc).

## Working references

| Question | Read |
|---|---|
| Contributor rules | [AGENTS.md](../AGENTS.md) |
| Player features and slash commands | [Project README](../README.md) (player copy; `/jl help` in code is authoritative) |
| What other addons may call or expect from JustLoot, and what it calls in JustJunk | [API.md](API.md) |
| How a loot session runs: ordering, hold, retries, stall and leftovers | [API.md](API.md#loot-session-lifecycle) |
| When and how JustLoot hides Blizzard's loot window | [API.md](API.md#blizzards-loot-window) |
| Offline tests (load test here, behavior tests in JustJunk) | [DEV_TOOLING.md](DEV_TOOLING.md#tests) |
| Lua static checks | [DEV_TOOLING.md](DEV_TOOLING.md#lint) |
| Deploying to the runtime both clients load | [DEV_TOOLING.md](DEV_TOOLING.md#deploy) |
| Local zip and CurseForge release | [DEV_TOOLING.md](DEV_TOOLING.md#build-and-release) |
| Player release history | [CHANGELOG.md](../CHANGELOG.md) |

## Maintenance

- Keep durable rules in AGENTS.md and operational detail in the page that owns it. Link
  instead of duplicating tables.
- Do not copy version numbers, file counts or warning totals into pages; read the source.
- Mark anything not yet confirmed in game as unverified, with the client it applies to.
- Documentation and contributor files are excluded from the CurseForge package by
  [.pkgmeta](../.pkgmeta). Package exclusion does not mean Git exclusion.
