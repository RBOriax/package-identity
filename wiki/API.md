# Central API -- `IdentityProvider`

`src/server/IdentityProvider.shared.lua` is the Central API of the Identity package.
**ALL systems MUST require and use this module** -- profession scripts, EXP
systems, and external packages (Trade, Admin, ...) never touch identity data
directly.

The module is **server-only**: requiring it from a client errors immediately.

```lua
local IdentityProvider = require(
	game:GetService("ServerScriptService").Packages.Identity["IdentityProvider.shared"]
)
```

Note the bracket indexing: ModuleScript files carry the `.shared.lua` role
suffix, so the instance Rojo builds is named `IdentityProvider.shared`.

Unless stated otherwise, every method validates its arguments, warns and
returns `nil`/`false` on bad input instead of throwing, and only ever hands
out **deep copies** of stored data.

---

## Core methods

### `IdentityProvider:AwardItem(player, uuid, [professionArg]) → string?`

Creates a new identity item and saves its UUID into the base `"player"`
profession's internal inventory. Returns the UUID, or `nil` on failure.

- `uuid` -- the UUID to use, or `nil` to generate one automatically.
- `professionArg` -- **overloaded**:

| Argument | Behaviour |
| --- | --- |
| *(no arg / nil)* | Random pick across **all** registered professions |
| `"Walker"` (string) | That specific profession |
| `{ "Walker", "Miner" }` (table) | Random pick **strictly** from the provided list |

The base `"player"` profession is never awardable: it cannot be traded and
has no UUID item of its own.

```lua
local anyUuid = IdentityProvider:AwardItem(player)                     -- random of all
local walker = IdentityProvider:AwardItem(player, nil, "Walker")       -- specific
local choice = IdentityProvider:AwardItem(player, nil, {"Walker", "Miner"}) -- from list
```

### `IdentityProvider:GetStats(player) → table?`

Returns a read-only snapshot of the player's **active** profession:

```lua
{
	Profession = "Walker",     -- "player" when nothing is equipped
	IsBaseProfession = false,
	UUID = "9d2f...",          -- nil for the base profession
	Level = 4,
	Exp = 7,
	ExpRequired = 10,          -- nil at MaxLevel
	MaxLevel = 30,             -- math.huge for the base profession
}
```

### `IdentityProvider:Equip(player, uuid) → boolean`

Equips an owned identity and performs the isolated backpack swap:

1. Saves the live physical `Backpack` (and equipped tools) into the
   currently active identity's `Backpack` data table.
2. Updates `ActiveIdentityUUID` to the new UUID.
3. Clears the physical Roblox `Backpack`.
4. Loads `IdentityData[uuid].Backpack` into the physical `Backpack`.
5. Applies the new class stats to the `Humanoid`.

Fires `IdentityUnequipped` for the previously active identity (if any),
then `IdentityEquipped` for the new one.

### `IdentityProvider:Unequip(player) → boolean`

The reverse of `Equip`: saves the active identity's backpack, sets
`ActiveIdentityUUID = nil`, loads `BaseProfession.Backpack`, and restores the
base humanoid stats. Fires `IdentityUnequipped`.

### `IdentityProvider:AddExp(player, uuid, amount) → boolean, number?`

Adds EXP to a specific identity. Level-ups follow the profession's
registered requirement (`ExpPerLevel` or `GetExpRequirement`), and the
profession's **`MaxLevel` is a hard cap** -- EXP past the cap is discarded.
Returns `(changed, newLevel)`.

### `IdentityProvider:AddBaseExp(player, amount) → boolean, number?`

Same as `AddExp` but targets the base `"player"` profession (used by the
passive EXP system). Returns `(changed, newLevel)`.

---

## External package integrations (Trade / Admin)

### `IdentityProvider:GetIdentityData(player, uuid) → table?`

Returns a **deep copy** of the identity's data
(`{ClassType, Level, Exp, Backpack}`), or `nil` when the player does not own
that UUID. Mutating the copy never affects stored data.

### `IdentityProvider:RemoveIdentityData(player, uuid) → table?`

Safely removes the identity from the player's inventory and data table:

- Unequips it first when it is currently active.
- Removes the UUID from `BaseProfession.Inventory` and `IdentityData`.
- Destroys the identity's isolated holding folder.
- Returns a deep copy of the removed data (or `nil` if nothing was removed).

### `IdentityProvider:AddIdentityData(player, uuid, data) → boolean`

Injects existing identity data into the player. The data is sanitized
against the schema first (level clamped to the profession's `MaxLevel`,
backpack reduced to a unique list of tool-name strings). Fails when the UUID
is already owned or when `data.ClassType` is missing or `"player"`.

A complete trade looks like:

```lua
local moved = IdentityProvider:RemoveIdentityData(seller, uuid)
if moved then
	if not IdentityProvider:AddIdentityData(buyer, uuid, moved) then
		IdentityProvider:AddIdentityData(seller, uuid, moved) -- roll back
	end
end
```

---

## Security & access control

### `IdentityProvider:IsProfessionAllowed(player, whitelist, blacklist) → boolean`

Checks the player's **active** profession (`"player"` when nothing is
equipped) against an optional whitelist and blacklist (Lua tables of
profession names). Rules:

- No loaded session → `false` (zero-trust default-deny).
- The **blacklist always wins**: an active profession on it → `false`.
- When a whitelist is given, the active profession must be on it.
- Both `nil` → `true`.

```lua
-- A door only Walkers and Miners may open, never the base profession:
if IdentityProvider:IsProfessionAllowed(player, {"Walker", "Miner"}, {"player"}) then
	openDoor()
end
```

---

## Profession registration

### `IdentityProvider:RegisterProfession(name, config) → table`

Every file in `src/server/profession/` MUST register its configuration.
`MaxLevel` is required; `AddExp`/`AddBaseExp` respect it.

```lua
IdentityProvider:RegisterProfession("Walker", {
	MaxLevel = 30,             -- required, hard cap
	ExpPerLevel = 10,          -- flat requirement per level
	-- GetExpRequirement = function(level) return level * 10 end, -- dynamic alternative
	Stats = { WalkSpeed = 20 }, -- Humanoid properties applied on equip
})
```

### `IdentityProvider:GetProfessionConfig(name) → table?`

Deep copy of a registered config, or `nil`.

### `IdentityProvider:GetRegisteredProfessions() → {string}`

Sorted list of every registered profession name (including `"player"`).

---

## Signals

| Signal | Fired with | When |
| --- | --- | --- |
| `IdentityProvider.IdentityEquipped` | `(player, uuid, classType)` | After an identity becomes active |
| `IdentityProvider.IdentityUnequipped` | `(player, uuid, classType)` | After an identity stops being active (unequip, switch, removal) |

Profession scripts use these to start/stop their monitors:

```lua
IdentityProvider.IdentityEquipped:Connect(function(player, uuid, classType)
	if classType == "Walker" then
		-- start tracking...
	end
end)
```

---

## Session lifecycle & persistence hooks

Used by `src/server/PlayerSession.server.lua`; external systems normally
never call these, with the exception of `RegisterSaveHook`.

| Method | Purpose |
| --- | --- |
| `InitSession(player, data)` | Seeds the in-memory session from loaded DataStore data |
| `GetSaveData(player) → table?` | Runs save hooks, snapshots the live backpack, returns a deep copy for saving |
| `EndSession(player) → table?` | Final flush + snapshot, tears the session down, returns the data to save |
| `RegisterSaveHook(fn)` | Registers `fn(player)` to run synchronously before every save snapshot |

`RegisterSaveHook` is how the passive EXP system guarantees its bulk update
is flushed before any data leaves the server.

---

## Client remote surface (zero-trust)

The client can only **read**; there is no remote that mutates state.

| Remote | Direction | Purpose |
| --- | --- | --- |
| `StatsChanged` (RemoteEvent) | server → client | Pushed after every stat-changing action |
| `RequestStats` (RemoteFunction) | client → server | Read-only fetch of the caller's own stats, rate-limited to one call per second |
