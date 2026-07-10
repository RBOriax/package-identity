# Security -- Player Action Threat Model

Audit of every path a player can influence, what the package guarantees, and
which residual risks remain for the host game to consider. The scope is
player actions: remotes, movement, kills, tools, and session timing.

## Principles

- **Server authority:** all identity state lives on the server. The client
  never holds anything the server reads back.
- **Default deny:** missing data means no access (`IsProfessionAllowed`
  returns `false` without a loaded session; failed loads kick).
- **Validate at the boundary:** every public `IdentityProvider` method
  type-checks its arguments; everything loaded or injected is forced into
  the schema.

## Audited surfaces and guarantees

### Remotes (direct client input)

| Surface | Guarantee |
| --- | --- |
| `RequestStats` (RemoteFunction) | Read-only, returns only the caller's own stats, rate-limited to one call per second; cheap rejection below the cooldown |
| `StatsChanged` (RemoteEvent) | Server to client only; a client cannot feed anything back through it |

There is intentionally **no remote that mutates identity state**. Equipping,
awarding, trading, and EXP are exclusively server-side API calls.

### Movement (`exp/Walk.shared.lua`)

Roblox clients own their character physics, so position reports cannot be
fully trusted. The monitor therefore:

- counts only grounded (`FloorMaterial ~= Air`), unseated
  (`SeatPart == nil`), deliberate (`MoveDirection > 0`) movement -- vehicles
  and falling never count as walking;
- discards any step larger than `WalkSpeed * dt * 3` outright (teleports,
  CFrame exploits, physics glitches);
- **credits** each accepted step at no more than `WalkSpeed * dt * 1.1`, so
  a speed exploiter moving below the teleport threshold still earns EXP no
  faster than a legitimate walker.

### Kills (`exp/Kill.shared.lua`)

- Attribution comes from the `creator` ObjectValue, which only server-side
  weapon code (via `Kill.Tag`) can plant -- clients cannot create
  server-visible instances inside a Humanoid.
- Tags expire after 2 seconds, so stale attribution cannot be cashed in.
- Self-kills are explicitly ignored.

### Tools and isolated backpacks

- Backpack swaps happen entirely on the server; the client cannot choose
  what is stored or restored.
- Restoration only clones from the server-owned
  `ServerStorage/IdentityTools` template cache; a player cannot smuggle an
  arbitrary instance into a saved backpack -- only tool **names** persist.
- Duplicate tool names collapse into one entry, keeping the name-keyed
  model consistent.

### Session timing (join/leave races)

- **Fast rejoin (anti-dupe):** all DataStore writes for one player go
  through a per-user lock, and a joining player's load waits until any
  in-flight save from their previous visit has landed. Without this, a
  player could trade an identity away, leave, and rejoin before the final
  save landed to roll their inventory back -- duplicating the item.
- **Failed loads:** the player is kicked (live servers) or flagged
  never-save (Studio without DataStore access), so a session that never
  loaded real data can never overwrite it.
- **Save ordering:** the lock also serializes autosaves against the final
  quit save, so an older snapshot can never land after a newer one.

### EXP integrity

- `grantExp` rejects non-numbers, NaN, infinities, and non-positive
  amounts, and floors fractional EXP.
- Flat-requirement level-ups are computed arithmetically (constant time),
  and dynamic-requirement loops are bounded, so hostile EXP values from
  corrupt saves or buggy external packages cannot stall the server.
- `AddIdentityData` clamps injected levels to the profession's `MaxLevel`
  and injected EXP below the current level's requirement, preserving the
  schema invariant `Exp < requirement`.
- `MaxLevel` is a hard cap; overflow EXP is discarded, never banked.

## Residual risks (host game responsibilities)

- **Cross-server trade atomicity:** `RemoveIdentityData` and
  `AddIdentityData` touch two DataStore keys. A crash between the two can
  lose (never duplicate, if remove-then-add order is kept) an item. A trade
  package that needs stronger guarantees should add its own ledger.
- **Same-account multi-server play:** the per-user save lock protects one
  server; playing the same account on two servers concurrently still races
  at the DataStore level. Session-locking via MemoryStore is the standard
  hardening if the game allows quick server hopping.
- **Kill attribution quality:** `Kill.Tag` is only as trustworthy as the
  weapon code calling it. Weapons must tag on server-validated damage, not
  on client claims.
- **Tool identity is name-based:** two different tools sharing a name are
  the same tool to the backpack system. Keep template names unique.
