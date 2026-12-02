# Code structure audit

Audit of `src/` against the owner's code-optimization rules. Written before any
refactor; each step below is shippable alone and changes no behaviour.

## 1. Summary

- There is no module named for the owner's central API: the public facade is
  `IdentityProvider.shared.lua` (472 lines), so the required single entry
  point `IdentityAPI` does not exist yet.
- Several public API methods validate, decide, and write state in one body
  (`AwardItem`, `AddIdentityData`, `IsProfessionAllowed`), so the pure rules
  cannot be read or reused on their own.
- `internal/Loadout.shared.lua` holds four concepts (holding folders, live
  tools, humanoid stats, spawn handling), and `onCharacterSpawned` does four
  steps in one function.
- The same facts are written more than once: the level/EXP clamp in
  `DataStoreManager.reconcile`, the save-lock wait in `PlayerSession`, the
  tool-name de-duplication in three places, and the shared-root require path in
  seven files.
- `internal/Util.shared.lua` is a generic helpers module, and `ClientSync`
  wires a remote handler as a side effect of being required.

## 2. Current structure

```text
src/
  client/
    IdentityUI.client.lua            HUD (entry point)
  shared/
    Constants.shared.lua             configuration constants (leaf)
    Remotes.shared.lua               creates/resolves remotes
  server/
    IdentityProvider.shared.lua      public facade, 472 lines            [!size, !mixed steps]
    DataStoreManager.shared.lua      schema defaults, reconcile, retries [!duplicated clamp]
    PlayerSession.server.lua         join/leave/autosave/shutdown        [!duplicated lock wait]
    internal/
      Professions.shared.lua         registry and level-up math
      Sessions.shared.lua            per-player session state, save hooks
      Loadout.shared.lua             backpack, holding, stats, spawns    [!four concepts]
      ClientSync.shared.lua          stat snapshot + remote handler      [!effect on require]
      Util.shared.lua                deepCopy, isPlayer, sanitizeNameList [!generic name]
    exp/
      Walk.shared.lua                movement monitor (leaf)
      Kill.shared.lua                kill attribution (leaf)
    profession/
      Player.server.lua              base profession, passive EXP
      Walker.server.lua              Walker profession
```

Dependency graph (arrow = requires):

```text
IdentityUI.client ---------------------------> Remotes -> Constants
PlayerSession.server --> IdentityProvider
                     --> DataStoreManager --> internal/Util        [!top-level module reaches into internal/]
                     --> Constants
profession/Player    --> IdentityProvider, Constants
profession/Walker    --> IdentityProvider, exp/Walk
IdentityProvider     --> ClientSync, Loadout, Professions, Sessions, Util, Constants
ClientSync           --> Professions, Sessions, Util, Constants, Remotes
Loadout              --> Professions, Sessions, Constants
Sessions             --> Util, Constants
Professions          --> Constants
exp/Walk, exp/Kill   --> (Roblox services only)
```

- No cycles. No upward edges inside `internal/`.
- Highest fan-out: `IdentityProvider` (6). Highest fan-in: `Constants` (8).
- Test coverage: none. There are no spec files and no test runner; behaviour
  is proven by reading each change.

## 3. Target structure

```text
src/
  client/                 client UI entry point only
  shared/                 constants and remote definitions replicated to clients
  server/
    IdentityAPI.shared.lua        the single central API every server consumer requires
    IdentityProvider.shared.lua   thin forwarder returning IdentityAPI (old require path)
    PlayerSession.server.lua      session lifecycle entry point
    DataStoreManager.shared.lua   persistence edge (DataStore I/O and reconciliation)
    internal/             implementation modules behind IdentityAPI, one concept each
    exp/                  reusable EXP trigger monitors that never award EXP
    profession/           one script per profession that registers its config
```

## 4. Steps

0. **Safety net.** No Luau runtime or linter is available, so each step is a
   pure extraction proven equivalent by reading: same statements, same order,
   same warnings, same return values. A later task should add TestEZ specs for
   `Professions.grantExp` and `DataStoreManager.reconcile`.
1. **Add `IdentityAPI`.** Files: new `src/server/IdentityAPI.shared.lua`,
   `src/server/IdentityProvider.shared.lua`. Move the facade body into
   `IdentityAPI` with typed signatures and exported types; `IdentityProvider`
   becomes `return require(IdentityAPI)`. Risk: low. Proof: the forwarder
   returns the same table, so the methods, signals and `self` are identical for
   every existing require; type annotations have no runtime effect.
2. **Route internal callers.** Files: `PlayerSession.server.lua`,
   `profession/Player.server.lua`, `profession/Walker.server.lua`, header
   comments in `internal/*` and `DataStoreManager`. Require `IdentityAPI.shared`
   instead of `IdentityProvider.shared`. Risk: low. Proof: both requires yield
   the same table.
3. **`AwardItem`: extract candidate selection.** File: `IdentityAPI.shared.lua`.
   Move the overload normalization and the awardable filter into pure local
   functions. Risk: low. Proof: same branches, same warnings in the same order.
4. **`AddIdentityData`: extract record sanitizing.** File:
   `IdentityAPI.shared.lua`. Move the schema clamp into a pure local function
   that returns the record. Risk: low. Proof: identical expressions, evaluated
   after the same validation.
5. **`IsProfessionAllowed`: extract the access rule.** File:
   `IdentityAPI.shared.lua`. Move the blacklist/whitelist decision into a pure
   function of `(active, whitelist, blacklist)`. Risk: low. Proof: same loop
   order and early returns.
6. **`reconcile`: one home for the level and EXP clamp.** File:
   `DataStoreManager.shared.lua`. Extract `sanitizeLevel` and `sanitizeExp`.
   Risk: low. Proof: the four call sites use the identical expression.
7. **`applyStats`: extract stat merging.** File: `internal/Loadout.shared.lua`.
   Pure `mergeStats(config)` returns the defaults overlaid with the
   profession's stats. Risk: low. Proof: same two loops, same table.
8. **`onCharacterSpawned`: extract StarterPack absorption.** File:
   `internal/Loadout.shared.lua`. Move the absorb loop into its own local
   function called at the same point. Risk: low. Proof: body moved verbatim.
9. **`PlayerSession`: one home for the save-lock wait.** File:
   `PlayerSession.server.lua`. Extract `waitForSaveLock(userId)`. Risk: low.
   Proof: both loops are identical.

Later steps, not done in this task:

10. Split `Loadout` into holding folders, humanoid stats, and spawn handling,
    keeping `Loadout` as a forwarder until callers move. Risk: medium (many
    cross-calls, shared local `getHoldingFolder`).
11. Split `Util` into named modules (copy, player check, name list) and give
    `DataStoreManager` its own dependency instead of reaching into
    `internal/`. Risk: medium (touches every require path).
12. Move the `RequestStats` handler out of `ClientSync` into an edge script so
    requiring the module has no effect. Risk: medium (load order of remotes).
13. One home for the shared-root require path. Risk: low, but touches seven
    files and is best done with the `Util` split.
14. One tool-name de-duplication helper for `Loadout.store`,
    `collectLiveToolNames`, and `Util.sanitizeNameList`. Risk: medium: the
    three differ (`store` destroys duplicates, `sanitizeNameList` drops empty
    names), so they are not the same fact yet.

## 5. Examples

Central API with a forwarder (step 1):

```lua
-- Before: src/server/IdentityProvider.shared.lua held the whole facade.
local IdentityProvider = {}
function IdentityProvider:Equip(player, uuid) ... end
return IdentityProvider

-- After: src/server/IdentityAPI.shared.lua
local IdentityAPI = {}
function IdentityAPI:Equip(player: Player, uuid: string): boolean ... end
return IdentityAPI

-- After: src/server/IdentityProvider.shared.lua
return require(script.Parent:WaitForChild("IdentityAPI.shared"))
```

Pure rule out of an effectful method (step 5):

```lua
-- Before
function IdentityProvider:IsProfessionAllowed(player, whitelist, blacklist)
	local session = Sessions.getOrWarn(player, "IsProfessionAllowed")
	if not session then return false end
	local active = Sessions.getActiveProfessionName(session)
	if type(blacklist) == "table" then ... end
	if type(whitelist) == "table" then ... end
	return true
end

-- After
local function isProfessionAllowed(active: string, whitelist: { string }?, blacklist: { string }?): boolean
	if type(blacklist) == "table" and listContains(blacklist, active) then
		return false
	end
	if type(whitelist) == "table" then
		return listContains(whitelist, active)
	end
	return true
end
```

One home for a repeated fact (step 6):

```lua
-- Before
clean.BaseProfession.Level = math.max(math.floor(tonumber(base.Level) or 1), 1)
Level = math.max(math.floor(tonumber(identity.Level) or 1), 1),

-- After
local function sanitizeLevel(value: any): number
	return math.max(math.floor(tonumber(value) or 1), 1)
end
clean.BaseProfession.Level = sanitizeLevel(base.Level)
Level = sanitizeLevel(identity.Level),
```

## 6. Not changing

- **Log and error text** (`[IdentityProvider]` warn prefixes, the server-only
  assert message): consumers may filter logs by them; renaming is a visible
  change, not a refactor.
- **`--!strict`**: the files carry no type mode today and no checker is
  available to prove a strict pass; the new API gets annotations only.
- **`Professions.grantExp`**: the flat and dynamic branches are separate on
  purpose (constant-time vs bounded loop); merging them would change cost.
- **`exp/Walk`, `exp/Kill`**: each is one concept with a small surface.
- **`client/IdentityUI.client.lua`**: one file, one job (render pushed stats).
- **`shared/Constants`, `shared/Remotes`**: leaves with one job each.
- **`Sessions`**: one concept (session state and save hooks that run on it).
- **Wiki pages other than `api.md`** (`feature.md`, `storage.md`,
  `security.md`) still name `IdentityProvider` in examples; they stay correct
  through the forwarder and are left for a later docs pass. `INDEX.md` is left
  for the index task.
- **Performance**: nothing was measured, so nothing is optimized.
