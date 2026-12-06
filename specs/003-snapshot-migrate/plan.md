# Implementation Plan: Snapshots and Migrations

**Branch**: `003-snapshot-migrate` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/003-snapshot-migrate/spec.md`

## Summary

Port snapshot JSON, the snapshot diff, and tag-idempotent apply from the in-tree ORM. Unsafe column edits stay warning comments. The walkthrough does not query. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 001 schema and DDL rendering for snapshot defaults and column text. No package dependencies. Wave 002 is not imported.

**Storage**: Snapshots are JSON the caller writes where they like. The journal is a table the executor creates. Tests use memory only.

**Testing**: `zig build test` and `zig build demo`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host for tests and the demo. Freestanding wasm32 must still compile (`zig build check-wasm`). JSON and allocators only; no filesystem and no sockets in the library.

**Project Type**: Library, plus one example executable.

**Performance Goals**: No speed claim.

**Constraints**: Format version 1. Warning text is the contract string. Apply identity is the tag. No 12-step rebuild. No query import.

**Scale/Scope**: Table and column create/drop, index create/drop/rebuild, warning on in-place column changes, journal apply.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | Diff emits schema SQL, not caller row data. Apply takes statement text from the caller. | Pass |
| II. One dialect, named | CREATE, DROP, ALTER ADD/DROP COLUMN, CREATE/DROP INDEX, SQLite comment warnings. | Pass |
| III. Columns are the names | Snapshots are built from declared columns and indexes. | Pass |
| IV. Migrations are idempotent and honest | Tag skip, empty-text still records, warning instead of rebuild. Reference edits stay undetected, which is current behavior and is written down rather than silently "fixed". | Pass |
| V. The library does not own a connection | `Executor` is supplied. `MemoryExecutor` records text. | Pass |
| VI. Extraction preserves caller SQL | Fixtures match the in-tree tests, including diff order. | Pass |
| Platform and extraction | No driver. Demo does not open a file. Wasm check has no new OS import. | Pass |
| Development workflow | Depends on 001 only. Does not implement 002 or 004. | Pass |

**Post-design re-check**: Passed. `MemoryExecutor` stays on the `migrate` module, as in the in-tree demo.

## Project Structure

### Documentation (this feature)

```text
specs/003-snapshot-migrate/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── migrations.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── snapshot.zig         # copied
├── diff.zig             # copied
├── migrate.zig          # copied
└── zorm.zig             # snapshot, diff, migrate re-exports
examples/
└── demo.zig             # declaration, DDL, two snapshots, diff, two applies
```

`build.zig` gains a `demo` step that imports the `zorm` module. `build.zig.zon` `paths` includes `examples`.

**Structure Decision**: Three source files keep their in-tree tests. The demo is new only in that it omits the query section so this wave compiles without `query.zig`.

## Public API

[contracts/migrations.md](./contracts/migrations.md).

## Complexity Tracking

No constitution violations.
