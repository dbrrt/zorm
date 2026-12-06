# Implementation Plan: Query Builder

**Branch**: `002-query-builder` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/002-query-builder/spec.md`

## Summary

Add the parameterized select, insert, update, and delete builder by porting the in-tree query file. Statement text and bound values stay on the contract. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 001 `schema.zig` and the `zorm` module. No new package dependencies.

**Storage**: N/A. Builders allocate statement text and the parameter list with the caller allocator.

**Testing**: `zig build test`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. The module remains free of operating-system calls so wave 001's wasm check still compiles. Re-run `zig build check-wasm` after the root import change.

**Project Type**: Library.

**Performance Goals**: No speed claim.

**Constraints**: One table per statement. No joins. No `IN`. No execution. Unqualified update and delete keep an absent WHERE. Depends on wave 001. Does not depend on wave 003.

**Scale/Scope**: The statements the in-tree tests already lock, which cover the cooking API's select / insert / update / delete calls.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | Data values are `?` plus an ordered param list. Limit and offset are caller integers, matching the in-tree builder, and are named in the contract. | Pass |
| II. One dialect, named | SQLite placeholders, `LIKE`, `IS NOT NULL`, `RETURNING`, `GROUP BY`, `HAVING`. | Pass |
| III. Columns are the names | Builders take `Column` values from wave 001. Having aliases are the documented exception and match current behavior. | Pass |
| IV. Migrations are idempotent and honest | Not this wave. | Pass |
| V. The library does not own a connection | `toSql` returns text and values. No executor. | Pass |
| VI. Extraction preserves caller SQL | Golden strings are the in-tree tests, including absent WHERE and omitted `ASC`. | Pass |
| Platform and extraction | No driver, no join, no new dependency. Wasm check still has nothing to import from the OS. | Pass |
| Development workflow | After wave 001. May proceed in parallel with wave 003 once 001 exists. | Pass |

**Post-design re-check**: Passed. Root additions are only the names in [contracts/queries.md](./contracts/queries.md).

## Project Structure

### Documentation (this feature)

```text
specs/002-query-builder/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── queries.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── query.zig            # copied from cuichette/platform/lib/zorm/src/query.zig
└── zorm.zig             # add the query import and the contracted re-exports
```

**Structure Decision**: One new source file holds the builders and their tests. The root grows by re-export only. No demo file in this wave.

## Public API

[contracts/queries.md](./contracts/queries.md).

## Complexity Tracking

No constitution violations.
