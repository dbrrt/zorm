---
description: "Task list for a primary key of two or more columns"
---

# Tasks: Composite Primary Key

**Input**: Design documents from `/specs/007-composite-key/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/composite-key.md, quickstart.md. Waves 001 and 003 are implemented.

**Tests**: Included. Success criteria SC-701, SC-702, and SC-703 require the composite-key contract, the unchanged wave 001 create statement, the snapshot round trip, the legacy snapshot, and the key-change warning. Add tests in `src/schema.zig`, `src/ddl.zig`, `src/snapshot.zig`, and `src/diff.zig`. Do not edit the expected text of an existing create, snapshot, or diff test.

**Organization**: Tasks are grouped by user story. The key is a value beside the table, like an index.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`
- Tests stay in the source file that owns the behavior

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: This wave adds no package dependency and no build step.

- [X] T001 Leave `build.zig` and `build.zig.zon` as they are. The `zorm` module stays rooted at `src/zorm.zig`. `dependencies` stays empty

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: A composite key is a value the create, snapshot, and diff paths can share. No statement includes it until a story says so.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 Add `PrimaryKey` and `primaryKey` in `src/schema.zig`. `data-model.md` Primary key `table` is the declared table name. `data-model.md` Primary key `columns` is the ordered column list. Re-export both names from `src/zorm.zig`. Do not add any other root name

**Checkpoint**: A caller can name the key. Create text is still the wave 001 statement.

---

## Phase 3: User Story 1 - Declare a key of several columns (Priority: P1) 🎯 MVP

**Goal**: A caller names two or more columns of one table as its primary key, and the create statement includes that key once, in the caller's order.

**Independent Test**: Render the two-column fixture in `contracts/composite-key.md` and compare the text. Render the wave 001 `users` fixture with `createTable` and confirm it is unchanged.

### Implementation for User Story 1

- [X] T003 [US1] Add `createTableWithKey` in `src/ddl.zig` and re-export it from `src/zorm.zig`. Render `data-model.md` Primary key `columns` as a table-level `PRIMARY KEY` after the column list, in caller order. `createTable` stays the three-parameter function and ignores this entity
- [X] T004 [US1] Add a test in `src/ddl.zig` for the two-column fixture in `contracts/composite-key.md`. Leave the existing wave 001 `users` expected string unchanged

**Checkpoint**: The composite create matches, and a single-column create is byte-for-byte the same.

---

## Phase 4: User Story 2 - Reject a key that contradicts the table (Priority: P1)

**Goal**: A one-column list, a column from another table, a single-column primary key beside a composite key, and auto-increment beside a composite key never return a statement.

**Independent Test**: Each rejected combination fails before a statement is returned.

### Implementation for User Story 2

- [X] T005 [US2] In `src/schema.zig`, reject a `data-model.md` Primary key `columns` list shorter than two, and a column whose table is not `data-model.md` Primary key `table`, with a compile error. In `src/ddl.zig`, `createTableWithKey` returns an error and no statement when the table has a column `primary_key` or `auto_increment` flag. Add the render-error tests in `src/ddl.zig`

**Checkpoint**: Those combinations fail before SQL is returned. `createTable` still renders a single-column primary key.

---

## Phase 5: User Story 3 - Round-trip the key and refuse to rebuild (Priority: P2)

**Goal**: A snapshot keeps the key in order. An older snapshot with no key field still loads. Changing the key of an existing table warns and does not rebuild the table.

**Independent Test**: Capture a snapshot, read it back, then diff a key change and confirm the warning text with no alter and no rebuild.

### Implementation for User Story 3

- [X] T006 [US3] Add `data-model.md` Table snapshot `primary_key` to `TableSnap` in `src/snapshot.zig`, default empty, and copy an attached key's column names in order when a snapshot is captured. `data-model.md` says `Snapshot.format` stays 1. A missing JSON field stays an empty list
- [X] T007 [US3] In `src/diff.zig`, render `data-model.md` Table snapshot `primary_key` on a new table's create statement. When an existing table's `primary_key` list differs, emit the review warning from `contracts/composite-key.md` and do not emit an alter of the key or a table rebuild. Empty keys on both sides add no key text
- [X] T008 [US3] Add tests in `src/snapshot.zig` for the ordered round trip and for the legacy JSON in `contracts/composite-key.md`. Add tests in `src/diff.zig` for a new table's create text and for the key-change warning

**Checkpoint**: The key survives a snapshot, a pre-wave snapshot still loads, and a key change warns.

---

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: The readme shows the new declaration, and both quickstart commands pass

- [X] T009 [P] Update `README.md` with one composite-key declaration and `createTableWithKey`. State that a key change warns and does not rebuild the table. Do not add a root name beyond `PrimaryKey`, `primaryKey`, and `createTableWithKey`
- [X] T010 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes. Existing single-column create text must still match

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies
- **Foundational (Phase 2)**: Depends on Setup. Blocks every story
- **User Story 1 (Phase 3)**: Depends on Foundational. MVP
- **User Story 2 (Phase 4)**: Depends on Foundational. The render error depends on `createTableWithKey` from User Story 1
- **User Story 3 (Phase 5)**: Depends on Foundational. The new-table create text uses the same constraint as User Story 1
- **Polish (Phase 6)**: Depends on User Stories 1–3

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational
- **User Story 2 (P1)**: Starts after `createTableWithKey` exists
- **User Story 3 (P2)**: Starts after the key value exists. The diff warning does not require the query builder

### Parallel Opportunities

- T009 touches `README.md` and can be written once the contract text is known
- Snapshot capture and the diff warning edit different files after `TableSnap` exists, so T007 follows T006

---

## Parallel Example: Polish

```bash
# Different files, after the key declaration exists:
Task: "T008 Snapshot and diff tests"
Task: "T009 Update README.md"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The two-column fixture matches, and `createTable` for `users` does not

### Incremental Delivery

1. Setup + Foundational → the key is a value beside the table
2. User Story 1 → create text includes the key, and single-column create text stays
3. User Story 2 → contradictory keys fail before a statement is returned
4. User Story 3 → the key round-trips, and a change warns
5. Polish → readme and both quickstart commands

### Scope

No query changes, no dialect, no driver, no table rebuild, no cooking-schema edit. Do not edit a single-column expected string.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
