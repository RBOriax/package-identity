---
name: project-src-index
description: Index of src/ — the files under `src/`.
---

# Project Src Index

**Scope:** `src/`
**Parent:** [root-index](root-index.md)

## src/client/

| File | Purpose |
|---|---|
| [`src/client/IdentityUI.client.lua`](../../src/client/IdentityUI.client.lua) | Client HUD LocalScript that renders the stats the server pushes and never requests state changes. |

## src/shared/

| File | Purpose |
|---|---|
| [`src/shared/Constants.shared.lua`](../../src/shared/Constants.shared.lua) | Shared configuration constants for the package, replicated to clients for display only. |
| [`src/shared/Remotes.shared.lua`](../../src/shared/Remotes.shared.lua) | Single definition point for the package remotes: the server creates them and clients resolve them. |

## Child Indexes

| Index | Scope | Load when |
|---|---|---|
| [`project-src-server-index.md`](project-src-server-index.md) | `src/server/` | Working in `src/server/` |
