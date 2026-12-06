# Implementation Plan: Schema and DDL

**Branch**: `001-schema-ddl` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/001-schema-ddl/spec.md`

## Summary

Stand up this repository as the `zorm` package and move table, column, index, and create-statement behavior from the in-tree ORM without changing bytes. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0, pinned in `build.zig.zon`.

**Primary Dependencies**: None.

**Storage**: N/A. Declarations are in-memory values. Create statements are caller-owned text.

**Testing**: `zig build test` on the host. `zig build check-wasm` compiles freestanding wasm32. See [quickstart.md](./quickstart.md).

**Target Platform**: Host (macOS and Linux) and freestanding wasm32. No operating-system calls.

**Project Type**: Library.

**Performance Goals**: No speed claim. Rendering is allocation of the statement text the caller asked for.

**Constraints**: SQLite / D1 spelling. Byte match with `cuichette/platform/lib/zorm` for the contracted statements. Root exports only schema and DDL. Fingerprint `0x48471568053c64fb`.

**Scale/Scope**: The declaration surface the cooking schema uses, plus indexes. One primary-key column. No query builder and no migrations in this wave.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

Gates are taken from `.specify/memory/constitution.md` v1.0.0.

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | Create statements contain schema literals only. No caller data values are rendered. | Pass |
| II. One dialect, named | Contract spells INTEGER, REAL, TEXT, BLOB, quoted identifiers, and boolean as INTEGER. | Pass |
| III. Columns are the names | `table` stamps field names. A non-column field is a compile error. Indexes take column values. | Pass |
| IV. Migrations are idempotent and honest | This wave does not diff or apply. It does not emit a table rebuild. | Pass |
| V. The library does not own a connection | No driver. Tests compare text. | Pass |
| VI. Extraction preserves caller SQL | Golden strings are copied from the in-tree tests. Source is copied, not redesigned. | Pass |
| Platform and extraction | Zig only. Host tests plus a wasm32 compile check. Joins and composite primary keys stay out. | Pass |
| Development workflow | Spec, then this plan. Tasks and implementation follow. Later waves are not started here. | Pass |

**Post-design re-check**: Passed. New public surface is the root list in [contracts/schema.md](./contracts/schema.md). `check-wasm` does not add a second module name.

## Project Structure

### Documentation (this feature)

```text
specs/001-schema-ddl/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── schema.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
├── zorm.zig             # root; imports schema and ddl only
├── schema.zig           # copied from cuichette/platform/lib/zorm/src/schema.zig
├── ddl.zig              # copied from the same tree
└── link_check.zig       # one export, used by check-wasm
build.zig
build.zig.zon
README.md                # package purpose, dialect, and the two commands
```

**Structure Decision**: Two source files own the behavior and keep the tests that already state the contract. The root re-exports the contracted names. `link_check.zig` exists so the wasm step has an object to compile; it is not a public example.

## Public API

Names and golden statements: [contracts/schema.md](./contracts/schema.md).

`build.zig` provides `test` and `check-wasm`. `check-wasm` builds `link_check.zig` with `cpu_arch = .wasm32`, `os_tag = .freestanding`, `optimize = .ReleaseSmall`, entry disabled, importing the `zorm` module. It does not run tests.

## Complexity Tracking

No constitution violations.
