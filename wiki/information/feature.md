# Features

The specific gameplay features the Identity package ships with, and how to
build on them.

## Passive EXP (base profession)

`src/server/profession/Player.server.lua` handles passive EXP for the base
`"player"` profession:

- **1 EXP per second, real-time.** Levelling requires **exactly 86,400 EXP**
  -- one full day of accumulated play time per level.
- **No cap:** the registered config exports `MaxLevel = math.huge`.
- **Bulk update system:** instead of writing every second, the script tracks
  a `LastSyncTime` timestamp per player, computes the elapsed time, and calls
  `IdentityProvider:AddBaseExp(player, amount)`:
  - every **5 minutes** (`BASE_EXP_SYNC_INTERVAL`),
  - on **quit or teleport** (`PlayerRemoving`),
  - and before **every save snapshot** (via `RegisterSaveHook`), so an
    autosave or shutdown can never miss pending time.
- Whole seconds are flushed and the fractional remainder is carried forward,
  so no play time is ever lost between flushes. If the flush hits before the
  player's data finished loading, the timestamp stays put and the full amount
  is retried on the next flush.

## Shared EXP event modules (`src/server/exp/`)

Reusable building blocks for profession files. They monitor gameplay and
fire callbacks -- **they never add EXP themselves**; each profession decides
what a trigger is worth.

### `Walk.shared.lua`

```lua
local handle = Walk.Track(player, studsPerTrigger, callback)
handle:Stop()
```

Monitors server-side movement via position tracking each `Heartbeat` and
fires `callback()` every time the distance threshold is covered. Zero-trust
gating: only grounded, deliberate movement counts, and any single-step
distance beyond `WalkSpeed * dt * 3` (teleports, physics glitches, CFrame
exploits) is discarded.

### `Kill.shared.lua`

```lua
Kill.Tag(victimHumanoid, killerPlayer) -- call from weapon code on damage
local handle = Kill.Track(player, function(victimModel, victimHumanoid) end)
handle:Stop()
```

Detects when a tracked player kills an entity (player or NPC). Attribution
uses the classic `creator` ObjectValue tag, refreshed by `Kill.Tag` from
server-side weapon code; tags expire after 2 seconds and self-kills never
count.

## `AwardItem` overloading

One method, three call shapes:

```lua
IdentityProvider:AwardItem(player)                          -- random across ALL registered professions
IdentityProvider:AwardItem(player, nil, "Walker")           -- that specific profession
IdentityProvider:AwardItem(player, nil, {"Walker", "Miner"})-- random, strictly from the list
```

The awarded UUID lands in the base profession's `Inventory`, and the new
identity starts at `Level = 1, Exp = 0` with an empty isolated backpack.
Pass your own UUID as the second argument when an external system (e.g. a
gacha with predetermined rolls) already generated one.

## Dynamic max levels

Every profession file registers its own configuration, and
`IdentityProvider:AddExp` enforces **that profession's** cap -- there is no
global max level:

| Profession | MaxLevel | Requirement per level | Source |
| --- | --- | --- | --- |
| `player` (base) | `math.huge` | 86,400 EXP | passive time |
| `Walker` | 30 | 10 EXP | 1 EXP / 25 studs walked |

Requirements are either a flat `ExpPerLevel` or a dynamic
`GetExpRequirement(level)` function. EXP past the cap is discarded.

## Session resume

`ActiveIdentityUUID` persists in the schema. On join, the session script
automatically calls `IdentityProvider:Equip(player, ActiveIdentityUUID)`
when it is not `nil`, so players come back as exactly the identity -- with
exactly the backpack -- they logged out with.

## Zero-trust security model

- **Client** (`src/client/`): draws the HUD from server-pushed stats. It has
  no remote that can mutate state; its only request is a rate-limited,
  read-only fetch of *its own* stats.
- **Shared** (`src/shared/`): constants only, replicated for display.
- **Server** (`src/server/`): owns all data, validates every argument of
  every API method, deep-copies everything it hands out, measures EXP
  sources itself (movement caps, kill attribution), reconciles everything
  that comes back from the DataStore, and denies access by default
  (`IsProfessionAllowed` fails closed when no data is loaded).
