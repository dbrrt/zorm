---
description: "Task list for pointing the cooking API at this repository"
---

# Tasks: Caller Cutover

**Input**: Design documents from `/specs/004-caller-cutover/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/dependency.md, quickstart.md. Waves 001, 002, and 003 are implemented.

**Tests**: Included. Success criteria SC-401, SC-402, and SC-403 are the cooking API builds, the generator byte compare, and `zig build test` in `cuichette/platform/apps/api`. Do not add a test suite in this repository. Do not weaken an API assertion.

**Organization**: Tasks are grouped by user story. The only planned edit is the dependency path. Library code changes only if the byte compare or the wasm link fails.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- This library stays at the repository root
- The caller is `cuichette/platform/apps/api`
- The in-tree ORM stays at `cuichette/platform/lib/zorm` and is not deleted

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Confirm this package is the same package the API already links. This wave adds no module and no cooking schema.

- [X] T001 Confirm `build.zig.zon` in this repository keeps `.name = .zorm` and fingerprint `0x48471568053c64fb`, matching `cuichette/platform/lib/zorm/build.zig.zon`. `data-model.md` Package dependency `Name` stays `zorm`. Do not add a source file, a cooking table, or a second module name

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Record the generator oracle before the manifest changes. No user story can claim a match without that recording.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

- [X] T002 From `cuichette/platform/apps/api`, before editing the manifest, run `zig build gen-migration` and save the printed SQL. `data-model.md` Generator recording is that byte string, taken against the in-tree path, and it is not committed in this repository. Do not edit `cuichette/platform/apps/api/src/schema.zig` or `cuichette/platform/apps/api/src/gen_migration.zig`

**Checkpoint**: The before-recording exists. The manifest still points at `../../lib/zorm`.

---

## Phase 3: User Story 1 - Build the host server against this library (Priority: P1) 🎯 MVP

**Goal**: The cooking API's native server builds and links this repository. API sources keep importing the module name `zorm`.

**Independent Test**: Build the cooking API server with the dependency pointed at this repository and confirm the build finishes.

### Implementation for User Story 1

- [X] T003 [US1] In `cuichette/platform/apps/api/build.zig.zon`, set `data-model.md` Package dependency `Path` from `../../lib/zorm` to `../../../../zorm`. Leave `cuichette/platform/apps/api/build.zig` unchanged. `data-model.md` Package dependency `Module import` stays `zorm` on both `b.dependency("zorm", ...)` calls. Do not edit cooking schema sources to force a later match. Do not delete `cuichette/platform/lib/zorm`
- [X] T004 [US1] From `cuichette/platform/apps/api`, run `zig build` and confirm it produces the `data-model.md` Host build binary `cuichette-api`

**Checkpoint**: The native server build finishes against this repository.

---

## Phase 4: User Story 2 - Build the worker against this library (Priority: P1)

**Goal**: The freestanding worker links this same repository. The worker target does not gain an operating-system dependency.

**Independent Test**: Build the worker with the dependency pointed at this repository and confirm `src/router.wasm` is produced.

### Implementation for User Story 2

- [X] T005 [US2] From `cuichette/platform/apps/api`, run `zig build wasm`. `data-model.md` Worker build stays `wasm32` / freestanding / `ReleaseSmall` with entry disabled, and the artifact is `src/router.wasm`. The wasm `b.dependency("zorm", ...)` call imports the module `"zorm"` from this repository. If the link fails because this library called the operating system, remove that call here. Do not add a stub driver and do not fork the module per target

**Checkpoint**: `src/router.wasm` is produced from this repository's module.

---

## Phase 5: User Story 3 - Keep generated schema text (Priority: P1)

**Goal**: The migration generator prints the same bytes it printed against the in-tree ORM. Cooking schema sources are not edited.

**Independent Test**: Compare the generator output after the switch with the recording from T002. The two outputs are identical.

### Implementation for User Story 3

- [X] T006 [US3] From `cuichette/platform/apps/api`, run `zig build gen-migration` again and compare those bytes with the `data-model.md` Generator recording from T002. Require zero bytes different. If they differ, fix the renderer in this repository and compare again. Do not edit `cuichette/platform/apps/api/src/schema.zig`, `cuichette/platform/apps/api/src/gen_migration.zig`, or an API test to chase the new bytes

**Checkpoint**: The generator compare exits 0.

---

## Phase 6: User Story 4 - Keep the API tests (Priority: P2)

**Goal**: The cooking API tests pass against this library. A statement mismatch is fixed by restoring the previous text here.

**Independent Test**: Run `zig build test` in `cuichette/platform/apps/api`.

### Implementation for User Story 4

- [X] T007 [US4] From `cuichette/platform/apps/api`, run `zig build test`. If a failure is caused by statement text that changed, restore the previous text in this repository and run the test again. Do not edit the API test to accept new text. Do not add a query or schema feature the API does not already use

**Checkpoint**: `zig build test` in the cooking API exits 0.

---

## Phase 7: User Story 5 - Retire the in-tree import (Priority: P2)

**Goal**: The API package manifest names this repository. The API build does not name the in-tree directory. That directory may remain on disk.

**Independent Test**: Read `build.zig.zon` and `build.zig` and confirm the ORM dependency path is this repository.

### Implementation for User Story 5

- [X] T008 [US5] Read `cuichette/platform/apps/api/build.zig.zon` and `cuichette/platform/apps/api/build.zig`. `data-model.md` Package dependency `Path` is `../../../../zorm` and the file does not contain `lib/zorm`. `data-model.md` In-tree copy `cuichette/platform/lib/zorm` is not named by either build file. Leave that directory on disk. `data-model.md` Package dependency `Name` is still the one dependency `zorm`

**Checkpoint**: The API build path does not include the in-tree ORM. This repository is the behavior reference.

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies. Waves 001–003 are already implemented
- **Foundational (Phase 2)**: Depends on Setup. The recording must be taken while the manifest still points at `../../lib/zorm`
- **User Story 1 (Phase 3)**: Depends on Foundational. T003 is the only manifest edit. T004 depends on T003
- **User Story 2 (Phase 4)**: Depends on T003. Same manifest entry, different target
- **User Story 3 (Phase 5)**: Depends on T002 and T003. Run the compare immediately after T003, before the longer builds
- **User Story 4 (Phase 6)**: Depends on T003. Run after the compare is clean
- **User Story 5 (Phase 7)**: Depends on T003. It checks the manifest; it does not edit it again

### User Story Dependencies

- **User Story 1 (P1)**: Starts after the recording. MVP is the path change plus the host build
- **User Story 2 (P1)**: Starts after the path change. Independently testable via `zig build wasm`
- **User Story 3 (P1)**: Starts after the recording and the path change. Independently testable via `cmp`
- **User Story 4 (P2)**: Starts after the path change
- **User Story 5 (P2)**: Starts after the path change. A read of the two build files

### Parallel Opportunities

- T005 and T004 both compile the API and do not edit files. Run T006 first, then T004 and T005
- T008 reads the manifest and can be checked as soon as T003 is saved

---

## Parallel Example: After the Compare

```bash
# Different build steps, after the path change and a clean cmp:
Task: "T004 zig build in cuichette/platform/apps/api"
Task: "T005 zig build wasm in cuichette/platform/apps/api"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Record generator bytes
3. Complete Phase 3: Point the path at this repository and build the host server
4. **STOP and VALIDATE**: `cuichette-api` is produced

### Incremental Delivery

1. Setup + recording → the in-tree generator output is saved
2. User Story 1 → the manifest path changes and the host server links
3. User Story 3 → generator bytes match, before spending time on the other builds
4. User Story 2 → the worker artifact is produced
5. User Story 4 → API tests pass
6. User Story 5 → the manifest no longer names `lib/zorm`

### Scope

One path in `cuichette/platform/apps/api/build.zig.zon`. Do not delete `cuichette/platform/lib/zorm`. Do not move cooking tables into this repository. Do not publish to a registry.

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps the task to its user story
- Constrained fields are cited from `data-model.md` on the task that sets or checks them
- Run the byte compare before treating a green build as success
- Do not edit a cooking schema source to force the compare
