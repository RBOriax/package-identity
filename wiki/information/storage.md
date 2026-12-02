# Storage -- DataStore Schema & Isolated Backpacks

How the Identity package persists data and keeps every identity's backpack
isolated from all the others.

## DataStore schema

DataStore: `IdentityData_v1` (see `src/shared/Constants.shared.lua`), one key per
player: `tostring(player.UserId)`.

```lua
{
	-- UUID of the currently equipped identity, or nil when the base
	-- "player" profession is active. Used to resume the session on join.
	ActiveIdentityUUID = "9d2f6c1e-...", -- or nil

	-- The base profession. It CANNOT be traded and has no UUID item of
	-- its own. Its Inventory owns the UUIDs of every identity item.
	BaseProfession = {
		Level = 1,
		Exp = 0,
		Inventory = { "9d2f6c1e-...", "41b8a0d7-..." }, -- owned identity UUIDs
		Backpack = { "Sword", "Torch" },                -- isolated backpack (tool names)
	},

	-- One record per owned identity, keyed by UUID.
	IdentityData = {
		["9d2f6c1e-..."] = {
			ClassType = "Walker",
			Level = 1,
			Exp = 0,
			Backpack = { "WalkingStick" }, -- this identity's isolated backpack
		},
	},
}
```

### Loading (join flow)

1. `PlayerSession.server.lua` loads the key with retries
   (3 attempts, exponential backoff starting at 2 s).
2. The raw value is **reconciled**: missing fields get defaults, corrupt or
   foreign values are dropped, `Inventory` is resynchronized with
   `IdentityData` (dangling UUIDs removed, missing ones restored), and
   `ActiveIdentityUUID` is cleared unless it points at an owned identity.
3. `IdentityProvider:InitSession(player, data)` seeds the in-memory session
   and restores the base profession's backpack.
4. If `ActiveIdentityUUID` is not `nil`, the script automatically calls
   `IdentityProvider:Equip(player, ActiveIdentityUUID)` -- the player
   resumes exactly where they left off.

New players simply receive the default schema.

### Failure handling (zero-trust data safety)

- **Live servers:** if every load attempt fails the player is kicked. A
  session that never loaded real data is never allowed to overwrite it.
- **Studio without DataStore access:** the player runs on volatile default
  data and the session is flagged so it never writes back.

### Saving

| Trigger | Path |
| --- | --- |
| Autosave every 120 s | `GetSaveData` → `DataStoreManager.save` |
| Player leaves / teleports | `EndSession` → save |
| Server shutdown (`BindToClose`) | `EndSession` → save for every player, waits for completion |

Every save snapshot first runs the registered **save hooks** (the passive
EXP bulk update flushes here) and refreshes the live backpack name list, then
deep-copies the session data so nothing mutates it mid-save.

## Isolated backpack mechanics

Each identity -- including the base profession -- has its own backpack that
never leaks into another identity's backpack.

### The three layers

1. **Persisted names** -- `Backpack = { "Sword", ... }` in the schema. Tools
   are identified **by name**; duplicates collapse into one entry.
2. **Live tools** -- the physical Roblox `Backpack` plus any tool the
   character is holding. These always belong to exactly one identity: the
   *live* one.
3. **Holding folders** -- inactive identities' tool instances are parked in
   `ServerStorage/IdentityBackpacks/<UserId>/<uuid or __base>` for the
   duration of the session, so tool state survives identity switches without
   a respawn.

### The swap (`Equip`/`Unequip`)

```text
storeLiveBackpack   -- unequip, record names into the active identity's data,
                    -- move the instances into its holding folder
update pointer      -- ActiveIdentityUUID = new uuid (nil for base)
clearLiveTools      -- physical Backpack is now empty
restoreBackpack     -- move the target's held instances back, clone anything
                    -- that only exists as a saved name from the template cache
applyHumanoidStats  -- WalkSpeed / JumpPower / MaxHealth from the profession config
```

### Template cache

Tools that only exist as saved names (first join of a session, or after
death) are rehydrated by cloning from
`ServerStorage/IdentityTools/<ToolName>`. Put a template there for every
tool the package should be able to restore; missing templates produce a
warning and the tool is skipped.

### StarterPack & death

- Tools granted by `StarterPack` are treated as **base profession** items:
  when an identity is equipped on spawn, they are moved into the base
  holding folder instead of polluting the identity's backpack.
- Backpack names are snapshotted when the humanoid dies (while the tools
  still exist), and the spawn handler restores the live identity's backpack
  from names + templates after every respawn.

### Cleanup

`EndSession` destroys the player's whole holding tree
(`IdentityBackpacks/<UserId>`); only the name lists persist to the
DataStore.
