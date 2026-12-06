---
description: "Task list for IN and NOT IN membership filters"
---

# Tasks: Membership Filter

**Input**: Design documents from `/specs/005-membership-filter/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/membership.md, quickstart.md. Wave 002 is implemented.

**Tests**: Included. Success criteria SC-501, SC-502, and SC-503 require the membership fixtures in `contracts/membership.md` and the unchanged wave 002 fixtures. Add the membership tests in `src/query.zig`. Do not edit the expected text of an existing query test.

**Organization**: Tasks are grouped by user story. The condition tree in `src/query.zig` gains one leaf.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`, `build.zig`, `build.zig.zon`
- Tests stay inside `src/query.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: This wave adds no package dependency and no build step.

- [X] T001 Leave `build.zig` and `build.zig.zon` as they are. The `zorm` module stays rooted at `src/zorm.zig`. `dependencies` stays empty

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: The membership leaf, its copy, and its free. No user story can render until the condition union accepts the leaf.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 Add `Membership` and a `membership` variant to `Condition` in `src/query.zig`. `data-model.md` Membership condition `column` is the wave 001 column name. `data-model.md` Membership condition `negated` chooses `IN` or `NOT IN`. `data-model.md` Membership condition `values` is the ordered `Value` list. Clone the value slice in `cloneCondition`. Free that slice in `freeCondition`. Do not copy the bytes inside a `Value`

**Checkpoint**: The condition union can hold a membership list. Rendering comes next.

---

## Phase 3: User Story 1 - Match any of a list (Priority: P1) 🎯 MVP

**Goal**: A caller filters one declared column by an ordered list of bound values. A one-value list stays a membership test.

**Independent Test**: Render the two-value match and the composed match from `contracts/membership.md`.

### Implementation for User Story 1

- [X] T003 [US1] Add `inList` in `src/query.zig` and render `data-model.md` Membership condition `negated` false as `"column" IN (?, ?)`. Append each `data-model.md` Membership condition `values` entry to `data-model.md` `Rendered.params` in list order. A one-value list renders `IN (?)` and is not rewritten as `=`
- [X] T004 [US1] Add tests in `src/query.zig` for the two-text match, an integer list whose digits do not appear in the statement, a one-value `IN (?)`, and the composed match whose bound order is the two texts then `18`

**Checkpoint**: The match fixtures in `contracts/membership.md` match, including bound order.

---

## Phase 4: User Story 2 - Exclude a list (Priority: P1)

**Goal**: A caller excludes an ordered list. The negation applies only to that list.

**Independent Test**: Render the two-value exclusion from `contracts/membership.md`, and a negated list beside a comparison.

### Implementation for User Story 2

- [X] T005 [US2] Add `notIn` in `src/query.zig` and render `data-model.md` Membership condition `negated` true as `"column" NOT IN (?, ?)`. Bound order matches `inList`
- [X] T006 [US2] Add tests in `src/query.zig` for the two-text exclusion and for `notIn` inside `and_` beside a comparison, so the negation does not cover the comparison

**Checkpoint**: The exclusion fixture matches `contracts/membership.md`.

---

## Phase 5: User Story 3 - Reject an empty list (Priority: P2)

**Goal**: A membership test with no values fails the render and returns no statement.

**Independent Test**: Render an empty `inList` and an empty `notIn`. Both fail.

### Implementation for User Story 3

- [X] T007 [US3] When `data-model.md` Membership condition `values` is empty, return `error.EmptyInList` from `toSql` in `src/query.zig` and do not return `data-model.md` `Rendered.sql`. Both helpers fail the same way
- [X] T008 [US3] Add tests in `src/query.zig` that an empty `inList` and an empty `notIn` each return `error.EmptyInList`

**Checkpoint**: Neither empty list returns a statement.

---

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: Root surface matches the contract, and both quickstart commands pass

- [X] T009 Re-export `inList` and `notIn` from `src/zorm.zig`. Keep every wave 001–004 export. Export nothing else in this wave
- [X] T010 [P] Update `README.md` for this wave: `IN` and `NOT IN` of bound values, an empty list fails, and one query example. Keep the statement that there are no joins
- [X] T011 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes. Existing wave 002 tests must still pass without edited expectations

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies
- **Foundational (Phase 2)**: Depends on Setup. Blocks every story
- **User Story 1 (Phase 3)**: Depends on Foundational. MVP
- **User Story 2 (Phase 4)**: Depends on Foundational. Same file as User Story 1, so it follows that story
- **User Story 3 (Phase 5)**: Depends on the render path from User Stories 1 and 2
- **Polish (Phase 6)**: Depends on User Stories 1–3

### User Story Dependencies

- **User Story 1 (P1)**: Starts after Foundational
- **User Story 2 (P1)**: Starts after Foundational. Shares `src/query.zig` with User Story 1
- **User Story 3 (P2)**: Starts after the membership render exists

### Parallel Opportunities

- T010 touches `README.md` and can be written while `src/query.zig` is still being filled, after the contract text is known

---

## Parallel Example: Polish

```bash
# Different files, after the helpers exist:
Task: "T009 Re-export inList and notIn from src/zorm.zig"
Task: "T010 Update README.md"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: The two-value match matches the contract

### Incremental Delivery

1. Setup + Foundational → the condition union can hold a list
2. User Story 1 → `IN` text and bound order match
3. User Story 2 → `NOT IN` matches, and the negation stays on that list
4. User Story 3 → an empty list returns `EmptyInList`
5. Polish → root exports and both quickstart commands

### Scope

One leaf on the existing condition tree. Do not join. Do not qualify one-table names. Do not edit a wave 002 expected string.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
