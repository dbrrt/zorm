# Implementation Plan: Postgres Dialect

**Branch**: `009-postgres-dialect` | **Date**: 2026-12-07 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/009-postgres-dialect/spec.md`

## Summary

Add a caller-named Postgres rendering of the statements zorm already builds. Existing entry points stay on SQLite and keep their bytes. Postgres create text uses identity, BOOLEAN, DOUBLE PRECISION, and BYTEA. Postgres query text numbers parameters `$1`, `$2`, … in today’s bind order. A Postgres diff alters storage, nullability, and defaults, and warns on keys, uniqueness, and references. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: None. Waves 001–008 stay. Touches `src/schema.zig`, `src/ddl.zig`, `src/query.zig`, `src/snapshot.zig`, `src/diff.zig`, and the root re-exports in `src/zorm.zig`.

**Storage**: N/A. The library still does not open a database. Snapshot JSON gains an optional boolean mark.

**Testing**: `zig build test` and `zig build check-wasm`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. Freestanding wasm32 must still compile. No operating-system calls.

**Project Type**: Library.

**Performance Goals**: No speed claim. Numbering placeholders is one counter on the existing render.

**Constraints**: SQLite bytes stay. No driver. No runtime backend probe. No table rebuild. No snapshot format bump. No cooking-schema edit. No MySQL.

**Scale/Scope**: One `Dialect` enum. New `As` entry points beside the current functions. One boolean flag on a column and on its snapshot. One placeholder helper. Postgres diff branches next to the SQLite warning.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | `$n` replaces `?`. The value stays in the parameter list. | Pass |
| II. One dialect, named | This specification is the one Principle II required. The caller writes `.postgres`. Nothing inspects a connection. SQLite remains the dialect of the current functions. | Pass |
| III. Columns are the names | The same declared columns are rendered. No stringly query API. | Pass |
| IV. Migrations are idempotent and honest | SQLite warnings stay. Postgres emits the alter it can run, or one warning, and never a rebuild. Apply is still by tag. | Pass |
| V. The library does not own a connection | Return text and values. No driver. | Pass |
| VI. Extraction preserves caller SQL | Current entry points delegate to the SQLite dialect. Cooking declarations are not retargeted. | Pass |
| Platform and extraction | No C dependency. Host and freestanding wasm32. The second dialect now has its specification. | Pass |
| Development workflow | After wave 008. | Pass |

**Post-design re-check**: Passed. New root names are `Dialect` and the `As` functions in [contracts/postgres.md](./contracts/postgres.md). `format_version` stays 1.

## Project Structure

### Documentation (this feature)

```text
specs/009-postgres-dialect/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── postgres.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── schema.zig           # Dialect, Column.is_boolean
├── ddl.zig              # createTableAs, createTableWithKeyAs
├── query.zig            # placeholder helper, toSqlAs
├── snapshot.zig         # optional boolean mark
├── diff.zig             # generateAs
└── zorm.zig             # re-exports
```

**Structure Decision**: No new source file. `Dialect` sits beside `SqlType`. Each current function calls the `As` function with `.sqlite`, so the SQLite path has one implementation.

## Public API

`Dialect`, `createTableAs`, `createTableWithKeyAs`, and `generateMigrationAs` are new root names. `toSqlAs` is a method on the builders that already have `toSql`. Index text does not change, so there is no `createIndexAs`. The contract is [contracts/postgres.md](./contracts/postgres.md).

## Complexity Tracking

No constitution violation. Principle II already allowed a later specification, and this wave is that specification. A constitution edit is not required.
