# Feature Specification: Snapshots and Migrations

**Feature Branch**: `003-snapshot-migrate`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "Third wave of the ORM extraction: JSON schema snapshots, a diff that emits migration SQL, and tag-idempotent apply through a caller-supplied executor. Column changes SQLite cannot do in place stay warnings."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Capture a schema snapshot (Priority: P1)

A caller captures the current tables and indexes into a snapshot and stores it as JSON. Reading that JSON back yields the same names, storage classes, constraints, defaults, references, and indexes. A snapshot written before indexes existed still loads, with an empty index list.

**Why this priority**: The diff compares two snapshots. Without a stable snapshot there is no migration text.

**Independent Test**: Build a snapshot of one table and one index, write JSON, read it back, and compare the fields. Separately, read a JSON object that has tables and no indexes field.

**Acceptance Scenarios**:

1. **Given** a table with a primary key, a unique text column, and an expression default, **When** the caller captures a snapshot and reads it back from JSON, **Then** the table name, column names, unique mark, and rendered default match.
2. **Given** an index declared beside that table, **When** the caller captures tables and indexes together, **Then** the index name, table, columns, and unique flag survive the JSON round trip.
3. **Given** JSON that has tables and no indexes field, **When** the caller reads it, **Then** the read succeeds and the index list is empty.
4. **Given** the first migration, **When** the caller needs a "before" snapshot, **Then** an empty snapshot is available without reading a file.

---

### User Story 2 - Diff two snapshots into migration text (Priority: P1)

A caller diffs an older snapshot against a newer one and receives the statements that move a database from the old shape to the new one: new tables, dropped tables, added columns, dropped columns, and created, dropped, or rebuilt indexes. Two identical snapshots produce no text.

**Why this priority**: This is the migration generator. The apply step has nothing to run without it.

**Independent Test**: Diff the fixture pairs in the migration contract and compare the text.

**Acceptance Scenarios**:

1. **Given** an empty snapshot and a new `users` table, **When** the caller diffs them, **Then** the text is the create-table statement in the contract, with no "if not exists".
2. **Given** a dropped table, a dropped column, and an added column, **When** the caller diffs them, **Then** the text drops the table, adds the column, and drops the old column, in the contract's arrangement.
3. **Given** an index that becomes unique and an index that disappears, **When** the caller diffs them, **Then** the changed index is dropped and recreated, and the removed index is dropped.
4. **Given** two identical snapshots, **When** the caller diffs them, **Then** the text is empty.

---

### User Story 3 - Refuse an unsafe column change (Priority: P1)

When a column keeps its name but its storage class, required mark, primary key, auto-increment, uniqueness, or default changes, the diff does not emit an alter that SQLite cannot do. It emits a review warning that names the situation, and it emits no rebuild of the table.

**Why this priority**: Generating a 12-step table rebuild automatically can destroy data. The current ORM flags the change instead. The extraction must not "helpfully" start rewriting tables.

**Independent Test**: Diff a column whose required mark flips and confirm the text contains a warning and does not contain an alter of that column.

**Acceptance Scenarios**:

1. **Given** a column that changes from required to optional, **When** the caller diffs the snapshots, **Then** the text contains a warning and does not contain an alter-table statement for that column.
2. **Given** a column whose storage class changes, **When** the caller diffs the snapshots, **Then** the same warning behavior applies.
3. **Given** only an added column beside a warned column, **When** the caller diffs the snapshots, **Then** the added column is still a normal add, and the warned column is still only a warning.

---

### User Story 4 - Apply migrations once (Priority: P1)

A caller hands an ordered list of migrations to an executor. Each migration has a tag and statement text. The first apply runs the text and records the tag. A second apply of the same list runs nothing. A newly appended migration runs on the next apply. The caller supplies the timestamp that is recorded.

**Why this priority**: Idempotent apply is the other half of the migration system. A generator that cannot be applied safely is not the system the walkthrough shows.

**Independent Test**: Apply two migrations, apply them again, then add a third and apply once more. Count executions and skips.

**Acceptance Scenarios**:

1. **Given** two unseen migrations, **When** the caller applies them, **Then** each statement runs once, each tag is recorded with the caller-supplied time, and the result counts two applied and zero skipped.
2. **Given** those same two tags already recorded, **When** the caller applies the list again, **Then** no statement runs and the result counts zero applied and two skipped.
3. **Given** a third migration appended after the first apply, **When** the caller applies the longer list, **Then** only the third statement runs.
4. **Given** a migration whose text is empty, **When** the caller applies it, **Then** no statement runs and the tag is still recorded.
5. **Given** the first apply, **When** it starts, **Then** the journal table is created if it is missing. The journal's name and columns match the contract.

---

### User Story 5 - Walk through the whole path (Priority: P2)

A caller can run one walkthrough that declares a schema, renders create statements, captures two snapshots, diffs them, applies the result to an in-memory executor, and applies it again as a no-op. No database file is created. Query rendering stays in wave 002, so this walkthrough does not depend on it.

**Why this priority**: The walkthrough is how a new reader sees the layers fit. The unit tests already prove each layer, so this story follows them.

**Independent Test**: Run the walkthrough command and observe create text, a non-empty second migration, one apply, and a second apply that skips.

**Acceptance Scenarios**:

1. **Given** a clean checkout, **When** the caller runs the walkthrough, **Then** it finishes without a database and prints a create statement and migration text.
2. **Given** the same walkthrough, **When** migrations are applied twice, **Then** the second apply skips every tag the first apply recorded.

---

### Edge Cases

- Snapshot format is version 1. A future layout change requires a new version and a specification amendment.
- Index rebuild is drop plus create. That is safe and is not a warning.
- The warning is a SQL comment so it can sit in a migration file a reviewer reads. It is not a statement the executor is expected to treat as a schema change.
- The executor runs migration text as-is. Bound parameters are not part of apply. Query parameters stay in wave 002.
- The in-memory executor records statements and tags. It is for tests and the walkthrough. It is not a database.
- Apply does not open a connection. The caller provides the executor.
- This wave does not generate the 12-step SQLite table rebuild.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-301**: A caller MUST be able to capture a snapshot of declared tables and, separately, of tables plus indexes, and round-trip it through JSON without losing names, storage, constraints, rendered defaults, references, or indexes.
- **FR-302**: JSON written before indexes existed MUST still parse. Missing indexes mean an empty index list. An empty snapshot MUST be available as the "before" side of a first migration.
- **FR-303**: The on-disk snapshot version MUST be 1. A breaking layout change MUST NOT reuse that version.
- **FR-304**: Diffing two snapshots MUST emit create-table, drop-table, add-column, and drop-column text for table and column adds and drops, and create, drop, or drop-plus-create text for index adds, drops, and changes, matching the migration contract.
- **FR-305**: Identical snapshots MUST produce empty text.
- **FR-306**: A column whose type or constraints change MUST produce a warning comment and MUST NOT produce an in-place alter or a generated table rebuild.
- **FR-307**: Applying migrations MUST create the journal if needed, run each unseen tag's text once, record the tag with the caller-supplied timestamp, and skip recorded tags. An empty text MUST still record the tag.
- **FR-308**: The journal MUST be named `__zorm_migrations` and MUST store the tag and the applied time as in the contract.
- **FR-309**: The library MUST NOT open a database. Tests and the walkthrough MUST use an in-memory executor.
- **FR-310**: The walkthrough command MUST demonstrate declaration, create text, two snapshots, a diff, a first apply, and a second apply that skips.
- **FR-311**: Diff and snapshot results that the in-tree ORM already tests MUST match that ORM.

### Key Entities

- **Snapshot**: Format version, tables, and indexes. Serializable to JSON.
- **Column snapshot**: Name, storage keyword, required, primary key, auto-increment, unique, rendered default or none, and optional reference.
- **Index snapshot**: Name, table, ordered column names, unique flag.
- **Migration**: A stable tag and the statement text to run.
- **Journal row**: A tag and the caller-supplied applied time.
- **Executor**: Runs statement text, answers whether a tag is recorded, and records a tag. Supplied by the caller.
- **Apply result**: How many migrations ran and how many were skipped.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-301**: The snapshot round trip and the legacy JSON-without-indexes read both succeed on the fixture.
- **SC-302**: Each diff fixture in the migration contract matches, including the empty diff and the warning that contains `WARNING` and no alter of the changed column.
- **SC-303**: Applying a list twice runs the statements once. Appending one migration runs only that migration. The journal name is `__zorm_migrations`.
- **SC-304**: The walkthrough finishes with no database file and reports a second apply that skips every tag.

## Assumptions

- Wave 001 is present. Snapshots are captured from those declarations, and create-table text inside a diff uses the same column rendering.
- Wave 002 is not required. Apply does not execute queries. The in-tree walkthrough also prints a query; that printing is wave 002's job and is not a gate for this wave.
- The cooking API does not call snapshot or apply today. This wave still moves that machinery, because the extracted library is the whole ORM, not only the calls the API makes this week.
- Tags are caller-chosen strings such as `0001_init`. The library does not number files on disk.
- A warning comment may be included in the text an executor runs. Executors that accept SQL comments, including the in-memory one, keep the current behavior. This wave does not strip warnings out of the applied text.
