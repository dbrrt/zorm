---
description: "Task list for JSON snapshots, diff SQL, and tag-idempotent apply"
---

# Tasks: Snapshots and Migrations

**Input**: Design documents from `/specs/003-snapshot-migrate/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/migrations.md, quickstart.md. Wave 001 is implemented. Wave 002 may already be present and must keep compiling.

**Tests**: Included. Success criteria SC-301, SC-302, and SC-303, and quickstart.md, require the snapshot, diff, and apply tests that already live in the in-tree `snapshot.zig`, `diff.zig`, and `migrate.zig`. Copy those tests with the source. Do not invent a second test suite.

**Organization**: Tasks are grouped by user story. Source is copied from `cuichette/platform/lib/zorm/src`, not rewritten. The walkthrough omits the query section.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`, `build.zig`, `build.zig.zon`
- Walkthrough at `examples/demo.zig`
- Tests stay inside `src/snapshot.zig`, `src/diff.zig`, and `src/migrate.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Add the walkthrough step. This wave adds no package dependency.

- [X] T001 Add a `demo` step to `build.zig` that builds and runs `examples/demo.zig` with the `zorm` module imported. Keep the `test` step and the `check-wasm` step. Add `examples` to `paths` in `build.zig.zon`. Leave `dependencies` empty

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Snapshot structs the capture and diff stories both read. No user story that touches a snapshot can start until these exist.

**⚠️ CRITICAL**: No snapshot or diff work can begin until this phase is complete

- [X] T002 Copy `format_version`, `RefSnap`, `ColumnSnap`, `TableSnap`, `IndexSnap`, and `Snapshot` into `src/snapshot.zig`. `data-model.md` `Snapshot.format` is required and defaults to 1. `data-model.md` `Snapshot.tables` is required and keeps declaration order. `data-model.md` `Snapshot.indexes` is optional and defaults to empty, including when the JSON field is missing. `data-model.md` Column snapshot `name`, `type`, `not_null`, `primary_key`, `auto_increment`, and `unique` are required. `data-model.md` Column snapshot `type` is the DDL keyword INTEGER, REAL, TEXT, or BLOB. `data-model.md` Column snapshot `default` is optional: a rendered literal or expression, or absent. `data-model.md` Column snapshot `references` is optional: table, column, and the spelled delete action. `data-model.md` Index snapshot `name`, `table`, `columns`, and `unique` are required. `data-model.md` Index snapshot `columns` is the ordered column-name list. Declaration strings are borrowed. Rendered defaults are allocated

**Checkpoint**: Snapshot structs exist. Capture, JSON, and diff can fill in around them.

---

## Phase 3: User Story 1 - Capture a schema snapshot (Priority: P1) 🎯 MVP

**Goal**: A caller captures tables, or tables plus indexes, and round-trips that snapshot through JSON. JSON written before indexes existed still loads. An empty snapshot is the before side of the first migration.

**Independent Test**: Build a snapshot of one table and one index, write JSON, read it back, and compare the fields. Separately, read a JSON object that has tables and no indexes field.

### Implementation for User Story 1

- [X] T003 [US1] Port `columnSnap`, `build`, `buildWith`, `toJson`, `fromJson`, and `empty` into `src/snapshot.zig`. `build` captures `data-model.md` `Snapshot.tables` from wave 001 table values. `buildWith` also captures `data-model.md` `Snapshot.indexes` from wave 001 index values. Render `data-model.md` Column snapshot `default` with `ddl.renderDefault` when the declaration default is not none. Copy `data-model.md` Column snapshot `references` from the foreign key, spelling the delete action. `toJson` writes indented JSON. `fromJson` parses with the standard parser so a missing indexes field stays the `data-model.md` `Snapshot.indexes` default. `data-model.md` empty snapshot has no tables and no indexes and is the before side of the first migration. Callers build snapshots with an arena
- [X] T004 [US1] Keep the in-tree tests `build then round-trip through JSON`, `buildWith captures indexes and round-trips`, and `snapshot JSON without an indexes field still parses` in `src/snapshot.zig`

**Checkpoint**: The round trip keeps the table name, the unique mark, and the rendered expression default. A missing indexes field loads as an empty list.

---

## Phase 4: User Story 2 - Diff two snapshots into migration text (Priority: P1)

**Goal**: A caller diffs an older snapshot against a newer one and receives create-table, drop-table, add-column, drop-column, and index create, drop, or drop-plus-create text. Identical snapshots produce no text.

**Independent Test**: Diff the create, alter, and index fixture pairs in `contracts/migrations.md` and compare the text.

### Implementation for User Story 2

- [X] T005 [US2] Port `generate` and its table, column, and index helpers into `src/diff.zig`. Emit, in order: dropped tables, then for each surviving or new table either a full create or add-column / warning / drop-column, then drop indexes that are gone or changed, then create indexes that are new or changed. New-table text matches the create fixture in `contracts/migrations.md` and does not say "if not exists". Index rebuild is drop plus create. Two identical snapshots return an empty string. Do not compare `data-model.md` Column snapshot `references`; that stays undetected
- [X] T006 [US2] Keep the in-tree tests `create a new table from empty`, `add and drop columns, drop table`, `create, drop and rebuild indexes`, and `identical snapshots produce no SQL` in `src/diff.zig`

**Checkpoint**: The three diff fixtures in `contracts/migrations.md` match, and identical snapshots return empty text.

---

## Phase 5: User Story 3 - Refuse an unsafe column change (Priority: P1)

**Goal**: A column that keeps its name but changes storage class, required mark, primary key, auto-increment, uniqueness, or default produces a review warning and no alter of that column. No table rebuild is generated.

**Independent Test**: Diff a column whose required mark flips and confirm the text contains a warning and does not contain an alter of that column.

### Implementation for User Story 3

- [X] T007 [US3] Keep `columnChanged` in `src/diff.zig` and the warning branch inside `generate`. A column counts as changed when `data-model.md` Column snapshot `type`, `not_null`, `primary_key`, `auto_increment`, `unique`, or `default` differs. The warning line is exactly `-- WARNING: column "<table>"."<column>" changed; SQLite needs a table rebuild — review manually.` Emit no `ALTER` of that column and no table rebuild. A storage-class change uses that same warning. An added column beside a warned column is still a normal `ADD COLUMN`. `data-model.md` Column snapshot `references` is still not compared
- [X] T008 [US3] Keep the in-tree test `changed column is flagged, not silently altered` in `src/diff.zig`

**Checkpoint**: The warning fixture contains `WARNING` and does not alter the changed column.

---

## Phase 6: User Story 4 - Apply migrations once (Priority: P1)

**Goal**: A caller hands tagged migrations to an executor. The first apply runs each unseen text and records the tag with the caller-supplied time. A second apply runs nothing. Empty text still records the tag.

**Independent Test**: Apply two migrations, apply them again, then add a third and apply once more. Count executions and skips.

### Implementation for User Story 4

- [X] T009 [US4] Copy `journal_table`, `create_journal_sql`, `Migration`, `Executor`, `ApplyResult`, `apply`, and `MemoryExecutor` into `src/migrate.zig`. `data-model.md` `Migration.tag` is the stable identity, not the SQL text. `data-model.md` `Migration.up_sql` may be empty and may contain warning comments. `data-model.md` Journal row `tag` is the primary key of `__zorm_migrations`. `data-model.md` Journal row `applied_at` is the caller-supplied unix seconds. `data-model.md` Apply result `applied` and `data-model.md` Apply result `skipped` are the two counts. Create the journal if it is missing. An unseen tag runs non-empty text once, then records the tag. A recorded tag increments skipped and does not run, even if the text changed. Empty text records the tag and does not call exec. `MemoryExecutor` records statements and tags in memory and does not open a database
- [X] T010 [US4] Keep the in-tree tests `apply runs pending migrations and is idempotent` and `apply picks up a newly added migration` in `src/migrate.zig`

**Checkpoint**: The first apply counts two applied and zero skipped. The second counts zero applied and two skipped. The journal statement names `__zorm_migrations`.

---

## Phase 7: User Story 5 - Walk through the whole path (Priority: P2)

**Goal**: One command declares a schema, renders create statements, captures two snapshots, diffs them, applies the result, and applies it again as a no-op. No database file is created. The walkthrough does not render a query.

**Independent Test**: Run `zig build demo` and observe create text, a non-empty second migration, one apply, and a second apply that skips.

### Implementation for User Story 5

- [X] T011 [US5] Write `examples/demo.zig` from the in-tree walkthrough, stopping after the second apply. Declare the two schema versions, print create-table and create-index text, build two snapshots, diff empty-to-v1 and v1-to-v2, and apply both tags twice through `zorm.migrate.MemoryExecutor`. Print the first and second apply counts. Do not import or call the query builder. Do not open or create a database file

**Checkpoint**: `zig build demo` exits 0, prints create and migration text, and reports a second apply that skips every tag.

---

## Phase 8: Polish & Cross-Cutting Concerns

**Purpose**: Root surface matches the contract, and the three quickstart commands pass

- [X] T012 Re-export `snapshot`, `diff`, `migrate`, `Snapshot`, `buildSnapshot`, `buildSnapshotWith`, `generateMigration`, `Migration`, `Executor`, and `applyMigrations` from `src/zorm.zig`, and reference `snapshot`, `diff`, and `migrate` from the root test block. Keep every wave 001 export and, if wave 002 has landed, every wave 002 export. Do not re-export `MemoryExecutor`. Export nothing else from this wave
- [X] T013 [P] Update `README.md` for this wave: JSON snapshots, diff SQL, tag-idempotent apply, the warning instead of a table rebuild, one snapshot example, and the commands `zig build test`, `zig build demo`, and `zig build check-wasm`. Keep the wave 002 query description if that wave has landed
- [X] T014 Run `zig build test`, `zig build demo`, and `zig build check-wasm` from the repository root, as `quickstart.md` describes. The demo must not leave a database file in the working tree

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies. The wave 001 package already exists
- **Foundational (Phase 2)**: Depends on Setup. Blocks snapshot capture and diff
- **User Story 1 (Phase 3)**: Depends on Foundational
- **User Story 2 (Phase 4)**: Depends on Foundational (`Snapshot` and column snapshots). Same conceptual input as User Story 1; `src/diff.zig` is a different file, so it can follow as soon as the structs exist
- **User Story 3 (Phase 5)**: Depends on User Story 2. The warning branch lives in `src/diff.zig`
- **User Story 4 (Phase 6)**: Depends on Setup. `src/migrate.zig` does not import snapshot or diff
- **User Story 5 (Phase 7)**: Depends on User Stories 1–4 and on the root names from Polish T012 if the demo calls them through `zorm`
- **Polish (Phase 8)**: T012 is required before the demo compiles against the root names. T014 depends on every other task

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational. MVP
- **User Story 2 (P1)**: Starts after Foundational. Independently testable against hand-built snapshots
- **User Story 3 (P1)**: Starts after User Story 2
- **User Story 4 (P1)**: Starts after Setup. Independently testable with `MemoryExecutor`
- **User Story 5 (P2)**: Starts after User Stories 1–4 and the root re-exports

### Parallel Opportunities

- T013 touches `README.md` and can be written while the source files are still being filled, after the contract text is known
- User Story 4 (`src/migrate.zig`) can proceed beside User Stories 1–3 (`src/snapshot.zig`, `src/diff.zig`)

---

## Parallel Example: Capture and Apply

```bash
# Different files, after Setup:
Task: "T003 Port snapshot capture and JSON into src/snapshot.zig"
Task: "T009 Copy apply and MemoryExecutor into src/migrate.zig"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The JSON round trip and the legacy snapshot without indexes both succeed

### Incremental Delivery

1. Setup + Foundational → snapshot structs exist
2. User Story 1 → capture and JSON match the contract
3. User Story 2 → create, drop, and index fixtures match
4. User Story 3 → a changed column is a warning, not an alter
5. User Story 4 → apply is idempotent by tag
6. User Story 5 → the walkthrough prints create text, migration text, and a skipping second apply
7. Polish → root exports and the three quickstart commands

### Scope

Copy `snapshot.zig`, `diff.zig`, and `migrate.zig`. The demo omits queries. Do not generate a 12-step table rebuild. Do not import a driver. Do not start wave 004.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
- Do not teach the diff to notice foreign-key edits
