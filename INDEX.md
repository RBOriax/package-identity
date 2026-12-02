# Identity Package Index

Structured index of every file and directory in this repository.
Read this file first to understand the structure, then read `README.md` for
the project goals, context, and setup instructions.

## File naming convention

Every Luau source file carries a role suffix that tells Rojo (and the reader)
what it becomes in the DataModel:

| Suffix | Instance class | Meaning |
| --- | --- | --- |
| `{name}.server.lua` | `Script` | Server runtime entry point |
| `{name}.client.lua` | `LocalScript` | Client runtime entry point |
| `{name}.shared.lua` | `ModuleScript` | Requireable library code |

`.shared.lua` is used for ModuleScripts because a `.server.lua` suffix would
make Rojo build a `Script`, which cannot be required. Rojo keeps the suffix in
the instance name, so a module file `Constants.shared.lua` is required as
`WaitForChild("Constants.shared")`.

## Root

| Path | Description |
| --- | --- |
| `README.md` | High-level overview, documentation links, and requirements |
| `INDEX.md` | This file: the structural index of the repository |
| `aftman.toml` | Toolchain pins (Rojo, Wally, Selene, StyLua) installed via Aftman |
| `default.project.json` | Rojo project mapping the package into the Roblox DataModel |
| `wally.toml` | Package metadata and the package version |
| `selene.toml` | Selene linter configuration |
| `.gitignore` | Ignored build artifacts and installed dependencies |

## Documentation (`wiki/`)

| Path | Description |
| --- | --- |
| `wiki/information/api.md` | Reference for the Central API (`IdentityProvider`) |
| `wiki/information/storage.md` | DataStore schema and isolated backpack mechanics |
| `wiki/information/feature.md` | Feature guide: passive EXP, shared EXP events, overloading |
| `wiki/information/security.md` | Player-action threat model, guarantees, and residual risks |

## Source (`src/`)

### `src/shared/` → `ReplicatedStorage/Packages/Identity`

Shared constants. Replicated to clients for display purposes only; the server
never trusts a client with any of these values.

| Path | Description |
| --- | --- |
| `src/shared/Constants.shared.lua` | All shared configuration constants for the package |
| `src/shared/Remotes.shared.lua` | Creates (server) / resolves (client) the package remotes |

### `src/server/` → `ServerScriptService/Packages/Identity`

Core logic, DataStores, and security checks. Everything here is authoritative;
none of it replicates to clients.

| Path | Description |
| --- | --- |
| `src/server/IdentityProvider.shared.lua` | The Central API ModuleScript (public facade). ALL systems must require and use this |
| `src/server/DataStoreManager.shared.lua` | Schema defaults, data reconciliation, and retrying DataStore wrapper |
| `src/server/PlayerSession.server.lua` | `PlayerAdded`/`PlayerRemoving` lifecycle, session resume, autosave, shutdown saves |

#### `src/server/internal/` — implementation modules behind the facade

Focused single-concern modules. Internal: only the Identity package itself
may require them; external systems always go through `IdentityProvider`.

| Path | Description |
| --- | --- |
| `src/server/internal/Professions.shared.lua` | Profession registry, EXP requirements, and level-up math |
| `src/server/internal/Sessions.shared.lua` | Per-player session state, record lookup, and pre-save hooks |
| `src/server/internal/Loadout.shared.lua` | Physical backpack, isolated holding folders, humanoid stats, spawn handling |
| `src/server/internal/ClientSync.shared.lua` | Read-only stat snapshots and the client remote surface |
| `src/server/internal/Util.shared.lua` | Generic helpers (deep copy, player type check) |

#### `src/server/exp/` — shared EXP gain building blocks

Reusable monitors that fire callbacks; they never award EXP themselves.

| Path | Description |
| --- | --- |
| `src/server/exp/Walk.shared.lua` | Server-side movement monitor: callback per distance threshold covered |
| `src/server/exp/Kill.shared.lua` | Kill detection and attribution: callback when a tracked player kills an entity |

#### `src/server/profession/` — one file per profession

Every profession file registers a configuration (including its own `MaxLevel`)
with `IdentityProvider:RegisterProfession`.

| Path | Description |
| --- | --- |
| `src/server/profession/Player.server.lua` | The base `"player"` profession: passive EXP via bulk updates |
| `src/server/profession/Walker.server.lua` | Example `"Walker"` profession: levels up by walking |

### `src/client/` → `StarterPlayer/StarterPlayerScripts/Packages/Identity`

Zero-trust client layer. Only handles visual UI; renders server-pushed stats
and never requests state changes.

| Path | Description |
| --- | --- |
| `src/client/IdentityUI.client.lua` | HUD that renders the stats the server pushes |
