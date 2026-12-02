# Identity Package

**Version:** 0.2.0

A highly secure Identity/Class system package for Roblox, built on a strict
**Zero-Trust architecture**. Players collect identities (classes) as UUID
items, equip one at a time, and level each one independently. Every identity
carries its own **isolated backpack**, all progress persists across sessions,
and every decision is made and validated on the server -- the client only
draws the UI.

Everything in the package flows through one Central API: the
`IdentityAPI` ModuleScript (`IdentityProvider` is kept as a forwarder to it).
Professions, EXP systems, and external packages (Trade, Admin, ...) all talk
to it and never to each other's data.

## Documentation

| Document | Contents |
| --- | --- |
| [.agents/index/root-index.md](.agents/index/root-index.md) | Entry point to every index of the package |
| [wiki/information/api.md](wiki/information/api.md) | The Central API: every `IdentityAPI` method, with examples |
| [wiki/information/storage.md](wiki/information/storage.md) | DataStore schema and the isolated backpack mechanics |
| [wiki/information/feature.md](wiki/information/feature.md) | Features: passive EXP, shared EXP events, and overloading |
| [wiki/information/security.md](wiki/information/security.md) | Player-action threat model, guarantees, and residual risks |

## Layout at a glance

- `src/client/` -- zero-trust; only handles visual UI
- `src/shared/` -- shared constants
- `src/server/` -- core logic, DataStores, and security checks
- `src/server/exp/` -- shared EXP gain event modules (Walk, Kill)
- `src/server/IdentityAPI.shared.lua` -- the Central API ModuleScript
- `src/server/IdentityProvider.shared.lua` -- legacy name; forwards to `IdentityAPI`
- `src/server/profession/` -- logic and configuration for each profession

## Getting started

1. Install [Aftman](https://github.com/LPGhatguy/aftman) and run
   `aftman install` to get the pinned toolchain.
2. Serve or build the place with Rojo:
   `rojo serve` (live sync) or `rojo build -o rbidentity.rbxlx`.
3. The package maps into `ServerScriptService/Packages/Identity`,
   `ReplicatedStorage/Packages/Identity`, and
   `StarterPlayer/StarterPlayerScripts/Packages/Identity`.

## Requirements

- **Platform:** this repository is a package/extension for the Roblox
  engine; it runs inside a Roblox place and has no standalone runtime.
- **Language:** Luau (Roblox's Lua dialect).
- **Tools** (pinned in `aftman.toml`, installed via Aftman):
  - Rojo `7.7.0-rc.1` -- project sync/build
  - Wally `0.3.2` -- package metadata
  - Selene `0.27.1` -- linting
  - StyLua `2.0.2` -- formatting
- **Roblox APIs:** DataStoreService must be enabled (published place with
  Studio API access, or a live server) for persistence; without it the
  package runs on volatile default data in Studio.
