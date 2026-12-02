# Index, wiki, and code structure

**Status:** done

## Goal

Bring this repository in line with the owner's index-creator, information-creator, and code-optimization
rules, so every package is mapped, documented, and structured the same way.

## Objective

- Every index lives in `.agents/index/` as `{scope}-index.md`, reachable from `root-index.md`, and no `INDEX.md` remains.
- Human wiki pages live under `wiki/{folder}/`, with an installation page that uses this repository's real commands.
- `src/` has one central API module, `IdentityAPI`, that every consumer goes through, and the code follows the code-optimization standing rules (one responsibility per unit, effects at the edge, one-way dependencies).
- Release `0.2.1` is logged and indexed.

## Detail

- No behaviour change is intended anywhere. The refactor keeps every existing public module working as a thin forwarder where a name moves.
- Version `0.2.1` is a patch: documentation, structure, and a non-breaking API addition.
- `wiki/logs/` keeps its version folders; only its index moves.

## Tasks

| # | Title | Scope | Branch | PR |
|---|---|---|---|---|
| 1 | Task record | Write this record before any work | `plan/index-wiki` | #6 |
| 2 | Wiki pages | Move wiki pages into `wiki/information/` and add an installation page | `docs/wiki-pages` | #7 |
| 3 | Code optimization | Audit the code, add the central `IdentityAPI` server module, apply behaviour-preserving refactors | `refactor/code-structure` | #8 |
| 4 | Agent guide | Create or rewrite `AGENTS.md` with only this package's own content | `docs/agents-guide` | #9 |
| 5 | Index tree | Move every index into `.agents/index/` and delete `INDEX.md` files | `docs/index-tree` | #10 |
| 6 | Release 0.2.1 | Version bump, changelog, log index row, and closing this record | `release/0.2.1` | this pull request |

## Progress

### Task 1 — plan/index-wiki

- Landed: this record, before any of the work.
- Left: every other task.

### Task 2 — docs/wiki-pages

- Landed: `wiki/API.md` → `wiki/information/api.md`, `wiki/FEATURE.md` → `wiki/information/feature.md`, `wiki/SECURITY.md` → `wiki/information/security.md`, `wiki/STORAGE.md` → `wiki/information/storage.md`, `wiki/information/installation.md`; links updated.
- Left: the refactor, the index tree, and the release.
- Next task depends on: the `wiki/information/` paths, which the index lists.

### Task 3 — refactor/code-structure

- Landed:
  - Audit: `.agents/memory/decisions/code-audit.md` (summary, current and target structure, steps, examples, not changing).
  - Central API: `src/server/IdentityAPI.shared.lua` holds the public facade with typed signatures and exported types; `src/server/IdentityProvider.shared.lua` is now a thin forwarder that returns it.
  - Internal server callers (`PlayerSession.server.lua`, `profession/Player.server.lua`, `profession/Walker.server.lua`) require `IdentityAPI.shared`.
  - `AwardItem`: candidate normalization and awardable filtering extracted into pure functions.
  - `AddIdentityData`: schema sanitizing extracted into a pure function.
  - `IsProfessionAllowed`: whitelist/blacklist rule extracted into a pure function.
  - `DataStoreManager.reconcile`: level and EXP clamp given one home.
  - `Loadout.applyStats`: stat merging extracted; `Loadout.onCharacterSpawned`: StarterPack absorption extracted.
  - `PlayerSession`: the save-lock wait given one home.
  - Docs: `wiki/information/api.md` and `README.md` name `IdentityAPI` as the entry point.
- Left: audit steps 10 to 14 (split `Loadout`, split `Util`, move the `RequestStats` handler out of `ClientSync`, one home for the shared-root require path, one tool-name de-duplication helper); `[IdentityProvider]` log prefixes kept; other wiki pages still use `IdentityProvider` in examples, which stays correct through the forwarder.
- Next task depends on: the new file `src/server/IdentityAPI.shared.lua`, the forwarder `src/server/IdentityProvider.shared.lua`, and the audit `.agents/memory/decisions/code-audit.md`, which the index lists.

### Task 4 — docs/agents-guide

- Added at the owner's request after this record was written; the task list above is updated at release.
- Landed: `AGENTS.md` created to describe only this package: what it is, its layout, its central API, and its own coding standards. Generic Git, commit, and indexing rules that come from outside this repository are gone.
- Next task depends on: `AGENTS.md` pointing at `.agents/index/root-index.md`, which the index task creates.

### Task 5 — docs/index-tree

- Landed: `root-index.md`, `project-index.md`, `project-src-index.md`, `project-src-server-index.md`, `project-wiki-index.md`, `memory-index.md` under `.agents/index/`; every `INDEX.md` deleted.
- Next task depends on: `project-wiki-logs-index.md`, which the release adds its row to.

### Task 6 — release/0.2.1

- Landed: `wally.toml` version `0.2.1`, `wiki/logs/0/2/1/CHANGELOG.md`, its row in `project-wiki-logs-index.md`,
  the PR column above, and this closing entry.
- Left: nothing. No git tag was created.
- Record closed.
