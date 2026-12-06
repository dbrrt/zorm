# Feature Specification: Query Builder

**Feature Branch**: `002-query-builder`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "Second wave of the ORM extraction: parameterized select, insert, update, and delete that match the statements the cooking API already builds. No joins and no query execution."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Read rows with a filter (Priority: P1)

A caller builds a select against one declared table. They can choose columns, add conditions, sort, and limit the page. Every data value becomes a bound parameter. The statement text contains placeholders, never the value itself.

**Why this priority**: The cooking API's reads are selects with equality or comparison filters. A library that cannot render one is not the ORM they import.

**Independent Test**: Render the filtered, ordered, paged select from the contract and compare the text and the bound values.

**Acceptance Scenarios**:

1. **Given** a select of `id` and `email` where `age` is at least 18 and `name` is present, ordered by `email`, limited to 10 rows from offset 20, **When** the caller renders it, **Then** the text and the single bound integer match the select contract.
2. **Given** a select with no column list, **When** the caller renders it, **Then** the statement selects every column.
3. **Given** a text value used in a comparison, **When** the caller renders it, **Then** the statement contains `?` and the text is only in the bound values, in the order the conditions were written.

---

### User Story 2 - Insert one row or many (Priority: P1)

A caller inserts one row, or several rows that share the same columns, and may ask for chosen columns back. A row with a different shape than the first row is rejected. An insert with no values is rejected.

**Why this priority**: The cooking API inserts accounts, recipes, pantry rows, and plans. Several of those inserts are single-row; the library also already promises multi-row inserts.

**Independent Test**: Render a two-column insert with a returning clause, a two-row insert, and a mismatched second row.

**Acceptance Scenarios**:

1. **Given** an insert of `email` and `name` that asks to return `id`, **When** the caller renders it, **Then** the text and the two bound strings match the insert contract.
2. **Given** two rows with the same columns in the same order, **When** the caller renders one insert, **Then** the statement has two value groups and four bound values.
3. **Given** a second row with fewer columns than the first, **When** the caller renders the insert, **Then** the render fails and no statement is returned.
4. **Given** an insert with no rows, **When** the caller renders it, **Then** the render fails.

---

### User Story 3 - Update and delete by condition (Priority: P1)

A caller updates named columns or deletes rows from one table. Conditions are bound the same way as selects. An update with no assignments is rejected. With no condition, the statement has no where clause.

**Why this priority**: The cooking API updates plan slots and deletes pantry rows, recipes, and tasks. Those calls are already written against this shape.

**Independent Test**: Render the update and the delete from the contract.

**Acceptance Scenarios**:

1. **Given** an update that sets `name` where `id` is 7, **When** the caller renders it, **Then** the text matches the update contract and the bound values are the new name, then 7.
2. **Given** a delete where `age` is less than 13, **When** the caller renders it, **Then** the text matches the delete contract and the only bound value is 13.
3. **Given** an update with no assignments, **When** the caller renders it, **Then** the render fails.
4. **Given** a delete with no condition, **When** the caller renders it, **Then** the statement names the table and has no where clause.

---

### User Story 4 - Compose conditions (Priority: P2)

A caller combines conditions with and, or, and not. Calling the filter more than once on the same read combines those filters with and. A grouped condition keeps its parentheses.

**Why this priority**: Nested conditions are part of the current builder. The cooking API can ship on single comparisons, so this story is second.

**Independent Test**: Render the nested condition and the repeated-filter select from the contract.

**Acceptance Scenarios**:

1. **Given** an age comparison and a group that is either an email pattern or a name that is not null, **When** the caller renders one filter, **Then** the text and bound values match the nested-condition contract.
2. **Given** two filters on one select, the second being an or-group, **When** the caller renders it, **Then** the two filters are joined with and and the or-group stays parenthesized.

---

### User Story 5 - Aggregate and group (Priority: P2)

A caller counts rows or applies sum, average, min, or max, groups by a column, and filters the groups. A having condition names a column or an alias by the name the caller supplies.

**Why this priority**: Aggregates are in the current builder and the walkthrough. The cooking API does not require them for the first switch.

**Independent Test**: Render the grouped count and the two-function select from the contract.

**Acceptance Scenarios**:

1. **Given** a count aliased as `n`, grouped by `age`, keeping groups where `n` is greater than 1, **When** the caller renders it, **Then** the text matches the aggregate contract and the bound value is 1.
2. **Given** an average of `age` aliased as `avg_age` and a max of `age` with no alias, **When** the caller renders it, **Then** the text matches the function contract.
3. **Given** a having condition that names an alias, **When** the caller renders it, **Then** the alias is quoted as a name. This wave does not invent a separate aggregate expression type.

---

### Edge Cases

- Comparisons are equality, inequality, less, less-or-equal, greater, greater-or-equal, and pattern match. Null tests take no value.
- Bound values are null, integer, real, text, blob, and boolean. None of them appear as literals in the statement.
- Ascending order names the column and does not append a direction word. Descending order appends descending.
- Limit and offset are integers written as literals, not bound parameters. They are omitted when the caller does not set them.
- A select with no filter, no grouping, and no order is `select` of the columns `from` the table only.
- This wave queries one table. It does not join, and it does not offer an `IN` list.
- This wave does not execute the statement and does not fetch rows.
- An allocation failure while building is reported when the caller renders, not as a partial statement.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-201**: A caller MUST be able to render a select, an insert, an update, and a delete against one table declared in wave 001.
- **FR-202**: Every data value MUST be a bound parameter. The statement MUST contain `?` in that value's place. Bound values MUST come back in the order they appear in the statement.
- **FR-203**: A select MUST default to every column. The caller MUST be able to name columns, add filters, group, filter groups, order, limit, and offset, with text matching the query contract.
- **FR-204**: Repeated filters, and repeated group-filters, MUST be combined with and. And, or, and not MUST be composable, and a group MUST keep parentheses as in the contract.
- **FR-205**: An insert MUST accept one row or many rows that share column names in the same order, MUST reject a different shape, MUST reject no values, and MUST be able to return named columns.
- **FR-206**: An update MUST reject no assignments. An update or delete with no condition MUST omit the where clause. With a condition, the text MUST match the contract.
- **FR-207**: The caller MUST be able to count rows and to apply sum, average, min, and max to a column, with an optional alias.
- **FR-208**: Ascending order MUST omit a direction word. Descending order MUST append it. Limit and offset MUST be integer literals and MUST be omitted when unset.
- **FR-209**: This wave MUST NOT join tables, MUST NOT execute statements, and MUST NOT add an `IN` list.
- **FR-210**: For every statement the in-tree builder already renders in its tests, the text and bound values MUST match byte for byte and value for value.

### Key Entities

- **Statement**: Text plus an ordered list of bound values. The caller owns both after rendering.
- **Bound value**: Null, integer, real, text, blob, or boolean. Never written into the text.
- **Condition**: A comparison, a null test, or an and / or / not group of conditions.
- **Assignment**: One column and the bound value to store.
- **Page**: An optional limit and an optional offset, both integers written into the text.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-201**: The select, insert, update, delete, nested-condition, and aggregate statements in the query contract match, including bound-value order.
- **SC-202**: A mismatched insert row and an empty insert fail with no statement returned.
- **SC-203**: No contract statement contains a caller-supplied text or integer data value except as a bound parameter. Limit and offset literals are the exception named in FR-208.
- **SC-204**: The query tests pass with the single test command, on top of the wave 001 tests, without a database.

## Assumptions

- Wave 001 is already present. Queries refer to columns from those declarations.
- The cooking API binds the returned values itself. This wave does not grow a runner.
- "No where clause" on an unqualified delete or update is current behavior. This wave does not add a safety refusal.
- Having aliases are ordinary names, which is how SQLite resolves them. A dedicated aggregate predicate is out of scope.
- Joins and `IN` lists are a later specification, not a silent addition during extraction.
