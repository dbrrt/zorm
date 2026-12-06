# Implementation Plan: Membership Filter

**Branch**: `005-membership-filter` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/005-membership-filter/spec.md`

## Summary

Add a membership test and its negation to the condition tree. Each listed value is a bound parameter. An empty list fails the render. One-table statements that do not use the test stay byte-identical. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 002 `src/query.zig`. No package dependencies. Waves 003 and 004 are not imported for this work.

**Storage**: N/A. The builder allocates statement text and the parameter list with the caller allocator.

**Testing**: `zig build test` and `zig build check-wasm`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. Freestanding wasm32 must still compile.

**Project Type**: Library.

**Performance Goals**: No speed claim.

**Constraints**: One table. Values stay parameters. Empty list is `error.EmptyInList`. No joins, no subqueries, no execution. Existing query fixtures stay byte-identical.

**Scale/Scope**: `IN` and `NOT IN` on one declared column, composing with the existing condition tree.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | Each list entry is a `?` in list order. The column name is an identifier, not a value. | Pass |
| II. One dialect, named | SQLite `IN` and `NOT IN` with `?` placeholders. | Pass |
| III. Columns are the names | The test takes a wave 001 `Column`. | Pass |
| IV. Migrations are idempotent and honest | Not this wave. | Pass |
| V. The library does not own a connection | `toSql` returns text and values. | Pass |
| VI. Extraction preserves caller SQL | Statements that do not use the new test keep the wave 002 fixtures. | Pass |
| Platform and extraction | No driver, no operating-system import, no cooking-schema edit. | Pass |
| Development workflow | After wave 002. Does not implement 006, 007, or 008. | Pass |

**Post-design re-check**: Passed. The new condition kinds live in `src/query.zig`. Root re-exports are the two helpers in [contracts/membership.md](./contracts/membership.md).

## Project Structure

### Documentation (this feature)

```text
specs/005-membership-filter/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── membership.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── query.zig            # Condition gains a membership list; render and tests
└── zorm.zig             # re-export inList and notIn
```

**Structure Decision**: The condition tree already lives in `query.zig`. A new leaf kind is rendered with the other predicates. No new module.

## Public API

[contracts/membership.md](./contracts/membership.md).

## Complexity Tracking

No constitution violations.
