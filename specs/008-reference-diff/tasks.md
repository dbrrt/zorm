---
description: "Task list for warning when a column reference changes"
---

# Tasks: Reference Diff

**Input**: Design documents from `/specs/008-reference-diff/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/reference-diff.md, quickstart.md. Wave 003 is implemented. Wave 007 is implemented, so this wave edits `src/diff.zig` after the composite-key warning.

**Tests**: Included. Success criteria SC-801, SC-802, and SC-803 require the warning fixtures in `contracts/reference-diff.md`, an empty diff for an identical reference, an add for a new referenced column, and the unchanged wave 001 create statement. Add the new tests in `src/diff.zig`. Do not edit the expected text of an existing diff, create, or query test.

**Organization**: Tasks are grouped by user story. The comparison lives in the existing column check.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- Library at the repository root: `src/`
- Tests stay in `src/diff.zig`

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: This wave adds no package dependency, no build step, and no root name.

- [X] T001 Leave `build.zig` and `build.zig.zon` as they are. The `zorm` module stays rooted at `src/zorm.zig`. `dependencies` stays empty. Add no root name in `src/zorm.zig`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: The column comparison can see a reference. No story can warn until that comparison exists.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 Compare `data-model.md` Reference `table`, Reference `column`, and Reference `on_delete` inside `columnChanged` in `src/diff.zig`. Absent on both sides is equal. Present on one side only is a change. A difference in any of the three fields is a change. Keep a single warning for a column that already differs for another reason

**Checkpoint**: A reference edit is visible to the diff. Added columns still take the add path.

---

## Phase 3: User Story 1 - Warn when a reference changes (Priority: P1) 🎯 MVP

**Goal**: A column that keeps its name but changes its reference produces the existing review warning and no alter.

**Independent Test**: Diff a delete-action change and confirm the warning text with no alter of that column.

### Implementation for User Story 1

- [X] T003 [US1] Add tests in `src/diff.zig` for the warning in `contracts/reference-diff.md`: a changed `data-model.md` Reference `on_delete`, a changed Reference `table` or Reference `column`, and a reference gained or lost on a column that exists on both sides. Each result is that one warning and contains no `ALTER` of the column and no table rebuild

**Checkpoint**: Those edits warn. An unchanged pair of snapshots does not.

---

## Phase 4: User Story 2 - Leave every other diff alone (Priority: P1)

**Goal**: An added column with a reference stays an add. A required-mark change still warns once. Create text stays the schema-wave fixture.

**Independent Test**: Diff an added referenced column and confirm the add line. Diff a required-mark change and confirm one warning.

### Implementation for User Story 2

- [X] T004 [US2] Add tests in `src/diff.zig` for the added-column line in `contracts/reference-diff.md` and for two snapshots with the same reference producing an empty string. Leave the existing required-mark warning test unchanged. Do not edit `src/ddl.zig` or `src/query.zig`

**Checkpoint**: Adds stay adds, identical references stay silent, and the wave 001 create fixture still matches.

---

## Phase 5: Polish & Cross-Cutting Concerns

**Purpose**: The readme names a foreign-key change as a warning, and both quickstart commands pass

- [X] T005 [P] Update `README.md` so a foreign-key change is named with the other column changes that become a `-- WARNING` comment. Do not add a root name
- [X] T006 Run `zig build test` and `zig build check-wasm` from the repository root, as `quickstart.md` describes. Existing warning, create, and query expectations must still pass

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies
- **Foundational (Phase 2)**: Depends on Setup. Blocks every story
- **User Story 1 (Phase 3)**: Depends on Foundational. MVP
- **User Story 2 (Phase 4)**: Depends on Foundational. Same file as User Story 1, so it follows that story
- **Polish (Phase 5)**: Depends on User Stories 1 and 2

### User Story Dependencies

- **User Story 1 (P1)**: Starts after the comparison exists
- **User Story 2 (P1)**: Starts after the comparison exists. It checks the paths the comparison must not take

### Parallel Opportunities

- T005 touches `README.md` and can be written once the warning sentence is known

---

## Parallel Example: Polish

```bash
# Different files, after the comparison exists:
Task: "T004 Added-column and identical-reference tests in src/diff.zig"
Task: "T005 Update README.md"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational
3. Complete Phase 3: User Story 1
4. **STOP and VALIDATE**: A delete-action change warns and does not alter the column

### Incremental Delivery

1. Setup + Foundational → `columnChanged` sees the reference
2. User Story 1 → a changed, gained, or lost reference warns once
3. User Story 2 → an added reference stays an add, and an identical reference stays empty
4. Polish → readme and both quickstart commands

### Scope

No new type, no snapshot version bump, no create-text change, no query change, no dialect, no driver, no table rebuild, no cooking-schema edit. Do not edit an existing expected string.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets them
- Do not edit a contract fixture to match new statement text
