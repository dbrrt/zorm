# Feature Specification: Reference Diff

**Feature Branch**: `008-reference-diff`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "When a column keeps its name but its foreign key changes, the diff warns the reviewer and does not rebuild the table. Create statements and the existing column-change warning stay as they are."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Warn when a reference changes (Priority: P1)

A caller diffs two snapshots of a column that still has the same name, but the referenced table, the referenced column, or the delete action is different. The diff names that column in a review warning. It does not emit an alter of the column and it does not rebuild the table.

**Why this priority**: Today that edit disappears. A reviewer can ship a schema whose references moved and see an empty migration. The migration wave already warns for the other column edits SQLite cannot do in place. A reference is the same kind of edit.

**Independent Test**: Diff a column whose delete action changes and confirm the text contains the warning and does not alter that column.

**Acceptance Scenarios**:

1. **Given** a column whose delete action changes, **When** the caller diffs the snapshots, **Then** the text contains a warning for that column and does not contain an alter of it.
2. **Given** a column whose referenced table or referenced column changes, **When** the caller diffs the snapshots, **Then** the same warning behavior applies.
3. **Given** two snapshots with the same reference, **When** the caller diffs them, **Then** the text is empty.

---

### User Story 2 - Leave every other diff alone (Priority: P1)

A new column that includes a reference is still a normal add. A column whose storage or required mark changes still warns, once. A create statement for an unchanged declaration still matches the schema wave. Dropping a reference, or adding one to a column that had none, is a change and warns.

**Why this priority**: Teaching the diff to notice references must not rewrite the create text the cooking generator already prints, and must not turn an added column into a warning.

**Independent Test**: Diff an added column that has a reference, and diff a required-mark change, and confirm each matches the migration contract.

**Acceptance Scenarios**:

1. **Given** only an added column that references another table, **When** the caller diffs the snapshots, **Then** the text is an add of that column, including the reference, and it is not a warning.
2. **Given** a column that changes from required to optional and whose reference is unchanged, **When** the caller diffs the snapshots, **Then** the text contains one warning and no alter of that column.
3. **Given** a column that gains a reference it did not have, **When** the caller diffs the snapshots, **Then** the text warns and does not alter the column.
4. **Given** the schema wave's create statement, **When** it is rendered after this wave, **Then** the bytes are unchanged.

---

### Edge Cases

- The warning is the same review comment the migration wave already uses, so a reviewer sees one kind of line.
- A reference that is absent on both sides is not a change.
- This wave does not generate the table rebuild. A warning is the whole repair.
- Index rebuilds stay drop plus create. They are not warnings.
- Query rendering is unchanged.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-801**: A change to a column's referenced table, referenced column, or delete action MUST produce the review warning and MUST NOT produce an in-place alter or a table rebuild.
- **FR-802**: Gaining a reference or losing one MUST warn the same way. An unchanged reference MUST NOT add text.
- **FR-803**: An added column MUST still be an add, including its reference when it has one. A dropped column MUST still be a drop.
- **FR-804**: A change of storage, required mark, primary key, auto-increment, uniqueness, or default MUST still warn once, even when the reference is also unchanged.
- **FR-805**: Create statements for declarations this wave does not alter MUST match the schema wave. Query text MUST be unchanged.
- **FR-806**: This wave MUST NOT add a dialect, a driver, or a generated table rebuild.

### Key Entities

- **Reference**: The referenced table, the referenced column, and the delete action stored on a column snapshot. Absent when the column has no reference.
- **Review warning**: The comment the migration wave already emits for a column SQLite cannot change in place.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-801**: A delete-action change, a referenced-table change, and a newly added reference each contain the warning and do not alter that column.
- **SC-802**: Identical snapshots, including identical references, produce empty text. An added column with a reference is still an add.
- **SC-803**: The schema wave's create-table fixture is byte-for-byte unchanged.

## Assumptions

- Wave 003 is implemented. Its warning sentence is the sentence this wave reuses.
- Wave 007 may add a table-level key. This wave does not change that key's rules. Implement this wave after 007 if both are in progress, so the diff is edited once.
- Noticing a reference is a specified behavior change. Snapshots that differ only by a reference used to diff as empty. They now warn.
- The cooking migration generator prints create statements, not diffs. This wave does not edit the cooking schema.
