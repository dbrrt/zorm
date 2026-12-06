# Research: Reference Diff

## Decision: Compare the three reference fields

**Decision**: `columnChanged` returns true when one side has a reference and the other does not, or when `table`, `column`, or `on_delete` differ as strings. Both absent is not a change. The warning sentence stays the wave 003 line. No second comment is emitted when a storage or nullability change is already a change.

**Rationale**: Wave 003 wrote down that references were unchecked, and called a later specification the way to notice them. SQLite cannot retarget a foreign key in place. The honest output is the warning the reviewer already knows.

**Alternatives considered**: A distinct warning sentence for references. Two sentences for one column teach the reviewer nothing the shared sentence does not. Rejected. Emit `ALTER TABLE` to change the key. SQLite has no such alter. Rejected.

## Decision: An added column is still an add

**Decision**: `columnChanged` runs only when both snapshots have the column. A column that exists only on the new side keeps the current add path, and `renderColumnSnap` already prints `REFERENCES` and `ON DELETE`.

**Rationale**: Adding a nullable column with a foreign key is the migration the cooking schema can apply. Warning on it would block a legal change.

**Alternatives considered**: Warn on every new reference. That treats a new column like an in-place edit. Rejected.

## Decision: No snapshot or create change

**Decision**: Do not bump format version 1. Do not change `renderColumn` or `createTable`. The cooking generator’s bytes stay the oracle from wave 004.

**Rationale**: The reference is already in the snapshot JSON. This wave only reads it during diff. Principle VI allows the diff change because the specification says so, and it does not allow a create-text change.

**Alternatives considered**: Rewrite references that differ into the 12-step rebuild. Principle IV rejects that unless a later specification asks for a caller-requested rebuild. Not this wave.
