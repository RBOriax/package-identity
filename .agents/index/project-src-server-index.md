---
name: project-src-server-index
description: Index of src/server/ — the files under `src/server/`.
---

# Project Src Server Index

**Scope:** `src/server/`
**Parent:** [project-src-index](project-src-index.md)

## src/server/

| File | Purpose |
|---|---|
| [`src/server/DataStoreManager.shared.lua`](../../src/server/DataStoreManager.shared.lua) | Persistence edge: schema defaults, reconciliation of loaded data, and the retrying DataStore wrapper. |
| [`src/server/IdentityAPI.shared.lua`](../../src/server/IdentityAPI.shared.lua) | The central public API every server consumer requires; validates arguments and delegates to the internal modules. |
| [`src/server/IdentityProvider.shared.lua`](../../src/server/IdentityProvider.shared.lua) | Legacy thin forwarder that returns IdentityAPI so existing requires keep working. |
| [`src/server/PlayerSession.server.lua`](../../src/server/PlayerSession.server.lua) | Session lifecycle entry point: loads data on join, resumes the active identity, autosaves, and saves on leave and shutdown. |

## src/server/exp/

| File | Purpose |
|---|---|
| [`src/server/exp/Kill.shared.lua`](../../src/server/exp/Kill.shared.lua) | Kill detection and attribution that fires a callback when a tracked player kills an entity. |
| [`src/server/exp/Walk.shared.lua`](../../src/server/exp/Walk.shared.lua) | Server-side movement monitor that fires a callback each time a distance threshold is walked. |

## src/server/internal/

| File | Purpose |
|---|---|
| [`src/server/internal/ClientSync.shared.lua`](../../src/server/internal/ClientSync.shared.lua) | Builds read-only stat snapshots, pushes them to clients, and answers the rate-limited RequestStats remote. |
| [`src/server/internal/Loadout.shared.lua`](../../src/server/internal/Loadout.shared.lua) | Physical backpack, isolated holding folders, humanoid stats, and character spawn handling. |
| [`src/server/internal/Professions.shared.lua`](../../src/server/internal/Professions.shared.lua) | Profession registry, EXP requirements, and level-up math. |
| [`src/server/internal/Sessions.shared.lua`](../../src/server/internal/Sessions.shared.lua) | Per-player session state, record lookup by backpack key, and pre-save hooks. |
| [`src/server/internal/Util.shared.lua`](../../src/server/internal/Util.shared.lua) | Generic helpers: deep copy, player type check, and name-list sanitizing. |

## src/server/profession/

| File | Purpose |
|---|---|
| [`src/server/profession/Player.server.lua`](../../src/server/profession/Player.server.lua) | Registers the base player profession and flushes passive time-based EXP in bulk. |
| [`src/server/profession/Walker.server.lua`](../../src/server/profession/Walker.server.lua) | Registers the example Walker profession and awards EXP for distance walked while equipped. |
