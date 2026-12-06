---
description: "Task list for the parameterized query builder"
---

# Tasks: Query Builder

**Input**: Design documents from `/specs/002-query-builder/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/queries.md, quickstart.md. Wave 001 is implemented.

**Tests**: Included. Success criterion SC-204 and quickstart.md require the query tests that already live in the in-tree `query.zig`. Copy those tests with the source. Do not invent a second test suite.

**Organization**: Tasks are grouped by user story. Source is copied from `cuichette/platform/lib/zorm/src/query.zig`, not rewritten.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`, `build.zig`, `build.zig.zon`
- Tests stay inside `src/query.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: This wave adds one source file to the wave 001 package. It does not add a dependency or a build step.

- [X] T001 Leave `build.zig` and `build.zig.zon` as wave 001 left them. The `zorm` module stays rooted at `src/zorm.zig`. The `test` and `check-wasm` steps stay the only steps. `build.zig.zon` keeps no dependencies

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Bound values, conditions, assignments, and the rendered statement. No user story can render until these exist.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 Copy `Value`, `Op`, `Predicate`, `Condition`, `Assignment`, `Rendered`, the comparison helpers, and the condition clone / free / render helpers into `src/query.zig`. `data-model.md` Bound value is `nul`, `int` (`i64`), `real` (`f64`), `text`, `blob`, or `boolean`, and appears only in the parameter list. `data-model.md` Condition is a comparison (column name, operator, one bound value), a null test (column name, is-null or is-not-null), an and / or list, or a not of one condition. Operators are `=`, `<>`, `<`, `<=`, `>`, `>=`, `LIKE`. `data-model.md` Assignment is a column name and one bound value. `data-model.md` `Rendered.sql` is caller-owned text and `data-model.md` `Rendered.params` is the caller-owned list in the same order as `?`. An allocation failure during a chain is stored and returned from `toSql`

**Checkpoint**: Shared statement types exist. User stories can fill in the four builders.

---

## Phase 3: User Story 1 - Read rows with a filter (Priority: P1) 🎯 MVP

**Goal**: A caller selects from one declared table, with columns, filters, order, limit, and offset. Data values are bound parameters.

**Independent Test**: Render the filtered, ordered, paged select from `contracts/queries.md` and compare the text and the bound integer.

### Implementation for User Story 1

- [X] T003 [US1] Port `select`, `SelectBuilder.pick`, `where`, `orderBy`, `limit`, `offset`, and `toSql` into `src/query.zig`. `data-model.md` Select requires a table. The column list, filters, order, limit, and offset are optional. An empty column list renders `*`. A list of top-level conditions is joined with AND. Ascending order names the column and omits a direction word. Descending appends ` DESC`. `data-model.md` limit and offset, when set, are integer literals in `Rendered.sql` and are not `Rendered.params`
- [X] T004 [US1] Keep the in-tree test `select with where, order and limit` in `src/query.zig`

**Checkpoint**: The select fixture matches `contracts/queries.md`, including the single bound integer `18`.

---

## Phase 4: User Story 2 - Insert one row or many (Priority: P1)

**Goal**: A caller inserts one row or several rows that share columns, and may ask for columns back. A different row shape and an empty insert fail.

**Independent Test**: Render the returning insert and the two-row insert from `contracts/queries.md`, and reject a shorter second row.

### Implementation for User Story 2

- [X] T005 [US2] Port `insert`, `InsertBuilder.values`, `valuesMany`, `returning`, and `toSql` into `src/query.zig`. `data-model.md` Insert requires at least one row of at least one `Assignment`. Further rows of the same column names in the same order, and returning columns, are optional. A different length or column order is `error.RowShapeMismatch`. No rows, or a row with no assignments, is `error.NoValues`. Each `Assignment` value is appended to `data-model.md` `Rendered.params` and rendered as `?`
- [X] T006 [US2] Keep the in-tree tests `insert with returning`, `multi-row insert`, and `insert rejects mismatched row shapes` in `src/query.zig`

**Checkpoint**: Both insert fixtures match `contracts/queries.md`. A mismatched second row returns `RowShapeMismatch` and no statement.

---

## Phase 5: User Story 3 - Update and delete by condition (Priority: P1)

**Goal**: A caller updates named columns or deletes rows. No assignments fail. No condition omits WHERE.

**Independent Test**: Render the update and the delete from `contracts/queries.md`.

### Implementation for User Story 3

- [X] T007 [US3] Port `update`, `UpdateBuilder.set`, `UpdateBuilder.where`, `delete`, `DeleteBuilder.where`, and both `toSql` functions into `src/query.zig`. `data-model.md` Update requires at least one `Assignment`; filters are optional. No assignments is `error.NoValues`. `data-model.md` Delete requires a table; filters are optional. With no condition, omit the WHERE clause. Assignment values are bound before condition values in `data-model.md` `Rendered.params`
- [X] T008 [US3] Keep the in-tree tests `update with where` and `delete with where` in `src/query.zig`

**Checkpoint**: The update and delete fixtures match `contracts/queries.md`. Bound order for the update is the new name, then `7`.

---

## Phase 6: User Story 4 - Compose conditions (Priority: P2)

**Goal**: And, or, and not compose. Repeated filters on one builder combine with and. A group keeps its parentheses.

**Independent Test**: Render the nested condition and the repeated-filter select from `contracts/queries.md`.

### Implementation for User Story 4

- [X] T009 [US4] Keep `and_`, `or_`, and `not_` in `src/query.zig`, and render groups with parentheses. `data-model.md` Condition and / or holds a list of conditions. `data-model.md` Condition not holds one condition. A list of top-level conditions on one builder is joined with AND. Groups add parentheses
- [X] T010 [US4] Keep the in-tree tests `where with nested AND/OR/NOT groups` and `multiple where() calls are ANDed at the top level` in `src/query.zig`

**Checkpoint**: Both condition fixtures match `contracts/queries.md`, including parenthesized groups and bound order.

---

## Phase 7: User Story 5 - Aggregate and group (Priority: P2)

**Goal**: Count, sum, average, min, and max, with group-by and having. A having name is the caller's alias.

**Independent Test**: Render the grouped count and the two-function select from `contracts/queries.md`.

### Implementation for User Story 5

- [X] T011 [US5] Port `AggFn`, `Projection`, `SelectBuilder.count`, `aggregate`, `groupBy`, and `having` into `src/query.zig`. `data-model.md` Select group-by, having, count, and aggregates are optional. `AggFn` is `count`, `sum`, `avg`, `min`, or `max`. `count` with an alias renders `COUNT(*) AS "alias"`. Other aggregates render `SUM` / `AVG` / `MIN` / `MAX` of a quoted column. A having condition names a column or an alias by the name the caller supplies. That alias is the documented exception to taking the name from a wave 001 column
- [X] T012 [US5] Keep the in-tree tests `aggregate select with group by and having` and `aggregate functions over a column` in `src/query.zig`

**Checkpoint**: Both aggregate fixtures match `contracts/queries.md`. The having alias `n` is quoted.

---

## Phase 8: Polish & Cross-Cutting Concerns

**Purpose**: Root surface matches the contract, and both quickstart commands pass

- [X] T013 Re-export `query`, `Value`, `Predicate`, `Condition`, `AggFn`, `Assignment`, `Rendered`, `select`, `insert`, `update`, `delete`, `set`, `eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `like`, `isNull`, `isNotNull`, `and_`, `or_`, and `not_` from `src/zorm.zig`, and reference `query` from the root test block. Keep every wave 001 export. Export nothing else. Do not import snapshot, diff, or migrate
- [X] T014 [P] Update `README.md` for this wave: parameterized select, insert, update, and delete on one table, one query example, and the commands `zig build test` and `zig build check-wasm`. Do not describe snapshots or migrations
- [X] T015 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies. The wave 001 package already exists
- **Foundational (Phase 2)**: Depends on Setup. Blocks all user stories
- **User Story 1 (Phase 3)**: Depends on Foundational
- **User Story 2 (Phase 4)**: Depends on Foundational (`Assignment`, `Rendered`). Same file as User Story 1, so it follows that story
- **User Story 3 (Phase 5)**: Depends on Foundational. Same file, so it follows User Story 2
- **User Story 4 (Phase 6)**: Depends on User Story 1 (`where` renders the condition tree)
- **User Story 5 (Phase 7)**: Depends on User Story 1 (`SelectBuilder` projections and `having`)
- **Polish (Phase 8)**: Depends on User Stories 1–5

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational. MVP
- **User Story 2 (P1)**: Starts after Foundational. Independently testable, but `src/query.zig` is shared
- **User Story 3 (P1)**: Starts after Foundational. Independently testable, but `src/query.zig` is shared
- **User Story 4 (P2)**: Starts after User Story 1
- **User Story 5 (P2)**: Starts after User Story 1

### Parallel Opportunities

- T014 touches `README.md` and can be written while `src/query.zig` is still being filled, after the contract text is known
- User Stories 2 and 3 do not depend on each other's behavior. They still edit `src/query.zig`, so they run one after the other

---

## Parallel Example: Polish

```bash
# Different files, after the builders exist:
Task: "T013 Re-export query names from src/zorm.zig"
Task: "T014 Update README.md"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The filtered select matches the contract

### Incremental Delivery

1. Setup + Foundational → bound values and conditions exist
2. User Story 1 → select text and params match the contract
3. User Story 2 → insert text, multi-row params, and shape rejection
4. User Story 3 → update and delete text, including an absent WHERE
5. User Story 4 → nested and repeated filters
6. User Story 5 → aggregates, group-by, and having
7. Polish → root exports and both quickstart commands

### Scope

Copy `query.zig`. Do not port `snapshot.zig`, `diff.zig`, `migrate.zig`, or `examples/demo.zig` in this wave. Do not add joins or an `IN` list.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
