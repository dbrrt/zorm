# Feature Specification: Composite Primary Key

**Feature Branch**: `007-composite-key`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "A caller can declare a primary key of two or more columns beside a table. Create text for tables that already use a single-column primary key does not change. Changing a key on an existing table warns and does not rebuild the table."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Declare a key of several columns (Priority: P1)

A caller names two or more columns of one table as its primary key. The key is declared beside the table, the way an index is. The create statement includes that key once. None of those columns is also marked as a single-column primary key.

**Why this priority**: `calendar_completions` is a pair of required columns with no key the library can declare. The cooking schema cannot say what identifies a row.

**Independent Test**: Render the create statement for a two-column key and compare it with the contract. Render a single-column primary key from the schema wave and confirm it is unchanged.

**Acceptance Scenarios**:

1. **Given** a table of two required columns declared as one key, **When** the caller renders the create statement, **Then** the text matches the composite-key contract, including the key at the end of the column list.
2. **Given** a table that uses a single-column primary key and no composite key, **When** the caller renders it, **Then** the text matches the schema wave, with zero bytes different.
3. **Given** a column that does not belong to the table, **When** the caller includes it in the key, **Then** the program fails before it runs.

---

### User Story 2 - Reject a key that contradicts the table (Priority: P1)

A caller cannot combine a composite key with a single-column primary key, cannot build a composite key of one column, and cannot put auto-increment on a composite key.

**Why this priority**: Those combinations render statement text SQLite will reject, or they silently disagree about which columns identify the row.

**Independent Test**: Attempt each rejected combination and confirm the program fails before a statement is returned.

**Acceptance Scenarios**:

1. **Given** a column already marked as the primary key and a composite key on the same table, **When** the caller renders the create statement, **Then** the render fails.
2. **Given** a composite key of one column, **When** the caller declares it, **Then** the program fails before it runs.
3. **Given** auto-increment on a table that has a composite key, **When** the caller renders the create statement, **Then** the render fails.

---

### User Story 3 - Round-trip the key and refuse to rebuild (Priority: P2)

A snapshot of a composite key reads back with the same columns in the same order. A snapshot written before composite keys existed still loads. Changing the key of a table that already exists produces a review warning and does not rebuild the table.

**Why this priority**: The key is part of the schema the migration diff compares. Inventing a table rebuild for a key change is the same harm the migration wave refused for a column change.

**Independent Test**: Capture a snapshot, read it back, then diff a key change and confirm the text warns and does not alter the key in place.

**Acceptance Scenarios**:

1. **Given** a table with a two-column key, **When** the caller captures a snapshot and reads it back, **Then** the key columns survive in order.
2. **Given** a snapshot written before this wave, with no key field, **When** the caller reads it, **Then** the read succeeds and the key list is empty.
3. **Given** an existing table whose key columns change, **When** the caller diffs the snapshots, **Then** the text contains a warning and does not contain an alter of that key or a table rebuild.
4. **Given** a new table with a composite key, **When** the caller diffs it from an empty snapshot, **Then** the create statement includes the key.

---

### Edge Cases

- A composite key is not an index. Unique indexes stay as they are.
- The key has at least two columns. Order is the order the caller listed.
- Snapshot format stays the version the migration wave already writes. A missing key field means there is no composite key.
- This wave does not add joins, a membership test, or a driver.
- Cooking schema sources are not edited here. Declaring `calendar_completions` with the new key is a later caller change.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-701**: A caller MUST be able to declare a primary key of two or more columns of one table, beside that table, and the create statement MUST include that key in the listed order.
- **FR-702**: A create statement for a table that does not use a composite key MUST match the schema wave, with zero bytes different.
- **FR-703**: A column from another table, a one-column composite key, a composite key together with a single-column primary key, and auto-increment together with a composite key MUST fail before a statement is returned.
- **FR-704**: A snapshot MUST round-trip a composite key. A snapshot with no key field MUST still load, with an empty key list.
- **FR-705**: Diffing in a new table with a composite key MUST emit the create statement, including the key. Changing the key of an existing table MUST emit a review warning and MUST NOT emit an in-place alter of the key or a table rebuild.
- **FR-706**: This wave MUST NOT change query rendering and MUST NOT add a dialect or a driver.

### Key Entities

- **Composite key**: An ordered list of two or more columns of one table. It is not a column and not an index.
- **Key snapshot**: The ordered column names of that key, or an empty list when the table has none.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-701**: The two-column create statement matches the contract, and the schema wave's single-column create statement is byte-for-byte unchanged.
- **SC-702**: Each rejected combination fails before a statement is returned.
- **SC-703**: The snapshot round trip keeps key order. A missing key field loads as an empty list. A key change warns and does not rebuild the table.

## Assumptions

- Wave 001 is implemented. Wave 003's snapshot and diff are implemented, because the key has to round-trip and diff. Query rendering is untouched.
- The on-disk snapshot version stays 1. The key list is optional, as the index list was.
- A single-column primary key remains the column flag from wave 001. This wave does not re-express those keys as a one-column list.
