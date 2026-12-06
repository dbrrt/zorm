---
description: "Task list for inner and left joins on declared tables"
---

# Tasks: Table Joins

**Input**: Design documents from `/specs/006-table-joins/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/joins.md, quickstart.md. Waves 002 and 005 are implemented.

**Tests**: Included. Success criteria SC-601 and SC-602 require the join fixtures in `contracts/joins.md` and the unchanged one-table fixtures. Add the join tests in `src/query.zig`. Do not edit the expected text of an existing query test.

**Organization**: Tasks are grouped by user story. Join methods stay on the select builder.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`
- Tests stay inside `src/query.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: This wave adds no package dependency and no build step.

- [X] T001 Leave `build.zig` and `build.zig.zon` as they are. The `zorm` module stays rooted at `src/zorm.zig`. `dependencies` stays empty

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Column references remember their table, and select knows its table scope. No join can qualify names until that exists.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 Remember the table on each predicate, membership test, projection, group, and order in `src/query.zig`. `data-model.md` Joined select `from` is the starting table. A select with an empty `data-model.md` Joined select `joins` list renders column text as `"column"`. Insert, update, and delete keep rendering unqualified names

**Checkpoint**: One-table statements still match the query contract. Qualification can turn on when a join list is non-empty.

---

## Phase 3: User Story 1 - Inner join on equal columns (Priority: P1) 🎯 MVP

**Goal**: A caller attaches one declared table with an inner join on column equality, chooses columns from both tables, and keeps filter values bound.

**Independent Test**: Render the inner-join fixture in `contracts/joins.md` and compare the text and the one bound value.

### Implementation for User Story 1

- [X] T003 [US1] Add `join` on the select builder in `src/query.zig`. `data-model.md` Join attachment `kind` `inner` renders `INNER JOIN`. `data-model.md` Join attachment `table` is the attached table. `data-model.md` Join attachment `pairs` render as `ON` equalities in caller order, separated by ` AND `. When `data-model.md` Joined select `joins` is non-empty, qualify every column reference as `"table"."column"`. A filter value stays a bound parameter and is not written into `ON`
- [X] T004 [US1] Add a test in `src/query.zig` for the inner-join fixture in `contracts/joins.md`, including the single bound text. Keep every existing one-table expected string unchanged

**Checkpoint**: The inner-join fixture matches, and a one-table select is still unqualified.

---

## Phase 4: User Story 2 - Left join (Priority: P1)

**Goal**: A caller attaches a table with a left join. Several joins appear in the order they were written.

**Independent Test**: Render the left-join fixture in `contracts/joins.md`.

### Implementation for User Story 2

- [X] T005 [US2] Add `leftJoin` on the select builder in `src/query.zig`. `data-model.md` Join attachment `kind` `left` renders `LEFT JOIN`. Attachments stay in caller order
- [X] T006 [US2] Add a test in `src/query.zig` for the inner-then-left fixture in `contracts/joins.md`, and a test that two pairs on one attachment render `ON` equalities separated by ` AND `

**Checkpoint**: The left-join fixture matches, with the inner join first.

---

## Phase 5: User Story 3 - Reject a join the declaration does not support (Priority: P2)

**Goal**: Using a table twice, or choosing a column from a table that is not in the statement, fails before the program runs. Right, full, and cross joins are not offered.

**Independent Test**: A second use of the same table, and a column from outside the statement, each fail to compile.

### Implementation for User Story 3

- [X] T007 [US3] In `src/query.zig`, reject a `data-model.md` Join attachment `table` that is already in the statement with a compile error that names the table. Reject a `data-model.md` Join attachment `pairs` entry that does not name the attached table and a table already in the statement. Reject `pick`, `orderBy`, `groupBy`, and `aggregate` columns whose table is outside the statement with a compile error that names the column. Do not add right, full, or cross join methods. Join methods exist on select only

**Checkpoint**: Those mistakes fail at compile time. Insert, update, and delete still have no join method.

---

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: The readme matches the new select behavior, and both quickstart commands pass

- [X] T008 [P] Update `README.md`: a select may inner-join or left-join declared tables on column equality; insert, update, and delete stay on one table; one short join example. Do not add a root name
- [X] T009 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes. Existing one-table expectations must still pass

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies
- **Foundational (Phase 2)**: Depends on Setup. Blocks every story
- **User Story 1 (Phase 3)**: Depends on Foundational. MVP
- **User Story 2 (Phase 4)**: Depends on User Story 1. Same file
- **User Story 3 (Phase 5)**: Depends on User Story 1, because the checks live on `join` and on the column methods
- **Polish (Phase 6)**: Depends on User Stories 1–3

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational
- **User Story 2 (P1)**: Starts after the inner-join path exists
- **User Story 3 (P2)**: Starts after `join` exists

### Parallel Opportunities

- T008 touches `README.md` and can be written while `src/query.zig` is still being filled, after the contract text is known

---

## Parallel Example: Polish

```bash
# Different files, after the join methods exist:
Task: "T007 Compile-time scope checks in src/query.zig"
Task: "T008 Update README.md"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The inner-join fixture matches, and a one-table select does not

### Incremental Delivery

1. Setup + Foundational → column references know their table, and one-table SQL is unchanged
2. User Story 1 → inner join, qualified names, one bound filter
3. User Story 2 → left join after inner join, and two equalities on one attachment
4. User Story 3 → repeated tables and outside columns fail before the program runs
5. Polish → readme and both quickstart commands

### Scope

Select only. No aliases, no self-join, no right, full, or cross join, no join on insert, update, or delete. Do not edit a one-table expected string.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
