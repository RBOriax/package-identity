# Index, wiki, and code structure

**Status:** in progress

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
| 1 | Task record | Write this record before any work | `plan/index-wiki` |  |
| 2 | Wiki pages | Move wiki pages into `wiki/information/` and add an installation page | `docs/wiki-pages` |  |
| 3 | Code optimization | Audit the code, add the central `IdentityAPI` module, and apply the behaviour-preserving refactors | `refactor/code-structure` |  |
| 4 | Index tree | Move every index into `.agents/index/` and delete `INDEX.md` files | `docs/index-tree` |  |
| 5 | Release 0.2.1 | Version bump, changelog, log index row, and closing this record | `release/0.2.1` |  |

## Progress

### Task 1 — plan/index-wiki

- Landed: this record, before any of the work.
- Left: every other task.

### Task 2 — docs/wiki-pages

- Landed: `wiki/API.md` → `wiki/information/api.md`, `wiki/FEATURE.md` → `wiki/information/feature.md`, `wiki/SECURITY.md` → `wiki/information/security.md`, `wiki/STORAGE.md` → `wiki/information/storage.md`, `wiki/information/installation.md`; links updated.
- Left: the refactor, the index tree, and the release.
- Next task depends on: the `wiki/information/` paths, which the index lists.
