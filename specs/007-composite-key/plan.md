# Implementation Plan: Composite Primary Key

**Branch**: `007-composite-key` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/007-composite-key/spec.md`

## Summary

Declare a primary key of two or more columns beside a table, render it on create, round-trip it in snapshot format version 1, and warn when an existing table’s key changes. `createTable` without a key stays byte-identical. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 001 schema and DDL. Wave 003 snapshot and diff for the round trip and the warning. No package dependencies.

**Storage**: Snapshots stay JSON the caller writes. Format version stays 1.

**Testing**: `zig build test` and `zig build check-wasm`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. Freestanding wasm32 must still compile.

**Project Type**: Library.

**Performance Goals**: No speed claim.

**Constraints**: At least two columns, all of that table. No auto-increment on that table. No single-column `primaryKey` on that table. No table rebuild. No query changes. No cooking-schema edit.

**Scale/Scope**: One new declaration, one create path, one optional snapshot field, one diff warning.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | The key names identifiers. No caller data is interpolated. | Pass |
| II. One dialect, named | A SQLite table-level `PRIMARY KEY ("a", "b")` constraint. | Pass |
| III. Columns are the names | The key is a list of `Column` values of that table. A foreign column is a compile error. | Pass |
| IV. Migrations are idempotent and honest | A key change on an existing table warns. It does not emit a 12-step rebuild. | Pass |
| V. The library does not own a connection | Create, snapshot, and diff still return text. | Pass |
| VI. Extraction preserves caller SQL | `createTable` without a key keeps the wave 001 fixture. | Pass |
| Platform and extraction | No driver. Wasm check gains no operating-system import. | Pass |
| Development workflow | After waves 001 and 003. Does not implement 005, 006, or 008. | Pass |

**Post-design re-check**: Passed. The new declaration follows the index pattern: beside the table, not a field of it.

## Project Structure

### Documentation (this feature)

```text
specs/007-composite-key/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── composite-key.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── schema.zig           # PrimaryKey declaration
├── ddl.zig              # createTableWithKey; createTable unchanged
├── snapshot.zig         # optional key list, default empty
├── diff.zig             # create renders the key; a key change warns
└── zorm.zig             # re-export primaryKey and createTableWithKey
```

**Structure Decision**: `createTable` keeps its three parameters so every current caller still compiles and still gets the same bytes. The key is a separate value, like `Index`.

## Public API

[contracts/composite-key.md](./contracts/composite-key.md).

## Complexity Tracking

No constitution violations.
