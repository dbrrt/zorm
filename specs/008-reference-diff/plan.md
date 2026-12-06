# Implementation Plan: Reference Diff

**Branch**: `008-reference-diff` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/008-reference-diff/spec.md`

## Summary

Compare a column snapshot’s reference when diffing. A difference emits the existing review warning and no alter. Added columns still render their reference. Create statements and query text stay byte-identical. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0.

**Primary Dependencies**: Wave 003 `src/diff.zig` and `ColumnSnap.references`. No package dependencies.

**Storage**: N/A. Snapshot JSON already stores `references`.

**Testing**: `zig build test` and `zig build check-wasm`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host tests. Freestanding wasm32 must still compile.

**Project Type**: Library.

**Performance Goals**: No speed claim.

**Constraints**: Reuse the wave 003 warning sentence. No `ALTER` of a changed reference. No table rebuild. No snapshot version bump. No cooking-schema edit.

**Scale/Scope**: One comparison added to `columnChanged`. New tests for a delete-action change, a target change, a gained reference, an added column, and an identical reference.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | The diff emits schema text and a comment. No row data. | Pass |
| II. One dialect, named | The warning is a SQLite comment. Adds still use the SQLite column clause. | Pass |
| III. Columns are the names | References already name declared tables and columns. | Pass |
| IV. Migrations are idempotent and honest | A reference edit is no longer silent. It warns instead of rebuilding. | Pass |
| V. The library does not own a connection | Diff still returns text. | Pass |
| VI. Extraction preserves caller SQL | Create statements do not change. The behavior change is the diff of a reference, and this specification is that amendment. | Pass |
| Platform and extraction | No driver. No new operating-system import. | Pass |
| Development workflow | After wave 003. After wave 007 when both are in progress, because both edit `src/diff.zig`. | Pass |

**Post-design re-check**: Passed. No new root name. `columnChanged` grows a reference comparison.

## Project Structure

### Documentation (this feature)

```text
specs/008-reference-diff/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── reference-diff.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code (repository root)

```text
src/
└── diff.zig             # compare RefSnap; tests
```

**Structure Decision**: `RefSnap` already has `table`, `column`, and `on_delete`. The gap is that `columnChanged` ignores it. No snapshot-writer change.

## Public API

No new exports. The diff contract is [contracts/reference-diff.md](./contracts/reference-diff.md).

## Complexity Tracking

No constitution violations.
