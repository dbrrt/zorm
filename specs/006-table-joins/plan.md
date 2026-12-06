# Implementation Plan: Table Joins

**Branch**: `006-table-joins` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/006-table-joins/spec.md`

## Summary

Extend select so a caller can attach declared tables with `INNER JOIN` or `LEFT JOIN` on column equality. More than one table qualifies every column. A one-table select stays unqualified and byte-identical. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 001 columns and wave 002 `SelectBuilder`. No package dependencies.

**Storage**: N/A.

**Testing**: `zig build test` and `zig build check-wasm`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. Freestanding wasm32 must still compile.

**Project Type**: Library.

**Performance Goals**: No speed claim.

**Constraints**: Inner and left only. Join attachment is column equality, not a bound value. No self-join, no alias, no right, full, or cross join. No execution. One-table SQL stays on the wave 002 contract.

**Scale/Scope**: Selects that name two or three declared tables. Insert, update, and delete stay single-table.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | Filters stay `?`. Join attachments quote column names. | Pass |
| II. One dialect, named | SQLite `INNER JOIN` and `LEFT JOIN` with `ON` equality. | Pass |
| III. Columns are the names | Joined tables and both sides of each equality are wave 001 columns. A column from a table not in the statement is a compile error. | Pass |
| IV. Migrations are idempotent and honest | Not this wave. | Pass |
| V. The library does not own a connection | The builder still returns text and values. | Pass |
| VI. Extraction preserves caller SQL | The one-table path does not qualify names. Wave 002 fixtures stay. | Pass |
| Platform and extraction | No driver and no operating-system import. Cooking SQL files are not edited. | Pass |
| Development workflow | After wave 002. Wave 005 is optional. Do not implement 007 or 008 here. | Pass |

**Post-design re-check**: Passed. Join methods stay on `SelectBuilder` in `src/query.zig`.

## Project Structure

### Documentation (this feature)

```text
specs/006-table-joins/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── joins.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── query.zig            # SelectBuilder join list, qualified render, tests
└── zorm.zig             # no new root name unless research adds one
```

`join` and `leftJoin` are methods on the select builder, like `where` and `orderBy`. They are not new root functions.

**Structure Decision**: One file already owns select rendering. Qualification is a render rule that turns on only when the join list is non-empty, so the one-table path is untouched.

## Public API

[contracts/joins.md](./contracts/joins.md).

## Complexity Tracking

No constitution violations.
