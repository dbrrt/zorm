---
description: "Task list for schema declarations and create-statement rendering"
---

# Tasks: Schema and DDL

**Input**: Design documents from `/specs/001-schema-ddl/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/schema.md, quickstart.md

**Tests**: Included. Success criterion SC-104 and quickstart.md require the declaration tests that already live in the in-tree `schema.zig` and `ddl.zig`. Copy those tests with the source. Do not invent a second test suite.

**Organization**: Tasks are grouped by user story. Source is copied from `cuichette/platform/lib/zorm/src`, not rewritten.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`, `build.zig`, `build.zig.zon`
- Tests stay inside `src/schema.zig` and `src/ddl.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Package identity and the two build steps

- [X] T001 Create `build.zig.zon` with name `.zorm`, version `0.1.0`, `minimum_zig_version` `0.16.0`, fingerprint `0x48471568053c64fb`, and no dependencies
- [X] T002 Create `build.zig` with the `zorm` module rooted at `src/zorm.zig`, a `test` step, and a `check-wasm` step that compiles `src/link_check.zig` for `wasm32` / `freestanding` / `ReleaseSmall` with entry disabled
- [X] T003 [P] Create `.gitignore` with `.zig-cache/`, `zig-out/`, and editor scratch files
- [X] T004 [P] Write `README.md` for this wave: package purpose, SQLite / D1 dialect, one declaration example, and the commands `zig build test` and `zig build check-wasm`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Column storage types and the wasm link target. No user story is testable until the schema types exist.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T005 Copy `SqlType`, `Default`, `ForeignKeyAction`, `ForeignKey`, and the `Column` struct into `src/schema.zig` from the in-tree schema. `data-model.md` `Column.sql_type` is `integer`, `real`, `text`, or `blob`
- [X] T006 [P] Create `src/link_check.zig` with one exported function that references the `zorm` module, so `check-wasm` has an object to compile
- [X] T007 Create `src/zorm.zig` with `version` = `"0.1.0"` and re-exports of the schema names from `contracts/schema.md`. Import `ddl` in T017, once that file exists

**Checkpoint**: Storage types exist. User stories can fill in declaration and rendering.

---

## Phase 3: User Story 1 - Declare a table by its columns (Priority: P1) 🎯 MVP

**Goal**: A caller declares a table as a struct of columns and reads back the table name and each column name.

**Independent Test**: Declare a two-column `users` table and read `users`, `id`, and `email`.

### Implementation for User Story 1

- [X] T008 [US1] Port `table`, `nameOf`, `integer`, `real`, `text`, and `blob` into `src/schema.zig`. `table` stamps `data-model.md` `Column.name` and `Column.table` from the struct field. A field whose type is not `Column` is a compile error that names the table and the field. `nameOf` on a table with zero columns is a compile error (`data-model.md` `Column` validation)
- [X] T009 [US1] Keep the in-tree test `table populates column and table names` in `src/schema.zig`

**Checkpoint**: A declared table exposes its name and column names. A non-column field and an empty table fail at compile time.

---

## Phase 4: User Story 2 - Describe column constraints (Priority: P1)

**Goal**: Primary key, auto-increment, required, unique, one default, and one foreign key are stored on the column. Boolean storage is integer.

**Independent Test**: Build one column with each constraint and read the constraint back, including a cascade foreign key.

### Implementation for User Story 2

- [X] T010 [US2] Port `Column.primaryKey`, `autoIncrement`, `notNull`, `unique`, `default`, `references`, and `onDelete` in `src/schema.zig`. `primaryKey` sets `data-model.md` `Column.primary_key` and `Column.not_null`. `autoIncrement` sets `Column.auto_increment`. `notNull` sets `Column.not_null`. `unique` sets `Column.is_unique`. `default` sets `Column.default_value` (`none`, `int`, `real`, `text`, or `expr`). `references` sets `Column.foreign_key` from `data-model.md` `ForeignKey.table` and `ForeignKey.column`. `onDelete` sets `ForeignKey.on_delete` (`no_action`, `cascade`, `set_null`, `restrict`) and does nothing when `Column.foreign_key` is absent
- [X] T011 [US2] Port `boolean` in `src/schema.zig` so the column's `data-model.md` `Column.sql_type` is `integer`
- [X] T012 [US2] Keep the in-tree test `foreign key with on-delete action` in `src/schema.zig`

**Checkpoint**: Constraints round-trip on the column. Boolean is integer storage.

---

## Phase 5: User Story 3 - Emit a create-table statement (Priority: P1)

**Goal**: One declared table becomes one create-table statement that matches the contract byte for byte.

**Independent Test**: Render the fixture table from `contracts/schema.md` with and without `IF NOT EXISTS`, and render the text default `O'Brien` as `'O''Brien'`.

### Implementation for User Story 3

- [X] T013 [US3] Copy `renderDefault`, `renderColumn`, and `createTable` into `src/ddl.zig` from the in-tree DDL. Quote identifiers. Omit a separate unique constraint on a primary-key column. Render auto-increment only on that primary-key clause. Omit `ON DELETE` for no action. Quote text defaults and double apostrophes. Copy expression defaults verbatim
- [X] T014 [US3] Keep the in-tree tests `createTable renders columns, keys and constraints` and `text default is quoted and escaped` in `src/ddl.zig`

**Checkpoint**: The fixture create-table statement matches `contracts/schema.md`, including `'O''Brien'`.

---

## Phase 6: User Story 4 - Declare and emit indexes (Priority: P2)

**Goal**: A named index over one or more columns of a table renders as a create-index statement.

**Independent Test**: Render the unique `users_by_email` index and the two-column `users_name_email` index from `contracts/schema.md`.

### Implementation for User Story 4

- [X] T015 [US4] Port `Index` and `index` into `src/schema.zig`. `data-model.md` `Index.name` is the caller-chosen name, `Index.table` comes from the table value, `Index.columns` is the ordered column list, and `Index.is_unique` defaults to false. An index is not a field of the table struct. Keep the in-tree test `index captures table and column names`
- [X] T016 [US4] Port `createIndex` into `src/ddl.zig` and keep the in-tree test `createIndex renders unique and composite indexes`

**Checkpoint**: Both index fixtures match `contracts/schema.md`. The index table name is the declared table's name.

---

## Phase 7: Polish & Cross-Cutting Concerns

**Purpose**: Root surface matches the contract, and both quickstart commands pass

- [X] T017 Re-export `schema`, `ddl`, `version`, `Column`, `SqlType`, `Default`, `ForeignKeyAction`, `Index`, `table`, `integer`, `real`, `text`, `blob`, `boolean`, `index`, `createTable`, and `createIndex` from `src/zorm.zig`, and reference `schema` and `ddl` from the root test block. Export nothing else
- [X] T018 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies
- **Foundational (Phase 2)**: Depends on Setup. Blocks all user stories
- **User Story 1 (Phase 3)**: Depends on Foundational. No dependency on later stories
- **User Story 2 (Phase 4)**: Depends on User Story 1 (same file, modifiers on `Column`)
- **User Story 3 (Phase 5)**: Depends on User Story 1 (`createTable` calls `table` / `nameOf`). Independent of User Story 2's tests, but `src/ddl.zig` is also edited by User Story 4
- **User Story 4 (Phase 6)**: Depends on User Story 2 (`index` takes columns) and User Story 3 (`createIndex` lands in `src/ddl.zig` after `createTable`)
- **Polish (Phase 7)**: Depends on User Stories 1–4

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational. MVP
- **User Story 2 (P1)**: Starts after User Story 1
- **User Story 3 (P1)**: Starts after User Story 1. `src/ddl.zig` does not overlap `src/schema.zig`
- **User Story 4 (P2)**: Starts after User Stories 2 and 3

### Parallel Opportunities

- T003 and T004 touch different files
- T005 and T006 touch different files
- After User Story 1, `src/ddl.zig` (User Story 3) and further `src/schema.zig` work (User Story 2) are different files until User Story 4 edits `src/ddl.zig`

---

## Parallel Example: Setup and foundation

```bash
# Setup, different files:
Task: "T003 Create .gitignore"
Task: "T004 Write README.md"

# Foundation, different files:
Task: "T005 Copy column types into src/schema.zig"
Task: "T006 Create src/link_check.zig"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The name-stamping test passes

### Incremental Delivery

1. Setup + Foundational → types exist
2. User Story 1 → names stamp and bad declarations fail at compile time
3. User Story 2 → constraints and boolean storage
4. User Story 3 → create-table bytes match the contract
5. User Story 4 → create-index bytes match the contract
6. Polish → root exports and both quickstart commands

### Scope

Copy `schema.zig` and `ddl.zig`. Do not port `query.zig`, `snapshot.zig`, `diff.zig`, `migrate.zig`, or `examples/demo.zig` in this wave.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
