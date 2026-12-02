# RBOriax Identity — Agent Guide

This file covers this repository only. It describes this package and nothing outside it.

## What this package is

This repository is the RBOriax Identity package: a zero-trust identity and class system. Professions, EXP systems, and other packages talk to it through one central API and never to each other's data.

## Layout

| Path | What lives there |
|---|---|
| `src/server/` | Server-authoritative logic, including the central API module |
| `src/client/` | Read-only client: observes replicated state and drives the UI |
| `src/shared/` | Server/client contract: types, constants, configuration, remote names |
| `wiki/information/` | Human documentation for this package |
| `.agents/index/` | Every index of this repository, starting at `root-index.md` |
| `.agents/memory/` | Task records and decisions for this repository |

Start at [`.agents/index/root-index.md`](.agents/index/root-index.md) to find any file in this
repository. Installation is in [`wiki/information/installation.md`](wiki/information/installation.md).

## Central API

`IdentityAPI` ([`src/server/IdentityAPI.shared.lua`](src/server/IdentityAPI.shared.lua)) is the single public entry point of this package. Server-side
consumers require it and nothing else; extend it rather than reaching into the modules behind it.
Its methods are documented in [`wiki/information/api.md`](wiki/information/api.md).
