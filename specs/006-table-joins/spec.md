# Feature Specification: Table Joins

**Feature Branch**: `006-table-joins`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "A caller can read across declared tables with an inner join or a left join on equal columns. Using the same table twice is out of scope. One-table statements stay as they are."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Inner join on equal columns (Priority: P1)

A caller reads columns from two declared tables. The second table is attached by naming one column from each that must be equal. Only rows that match are returned. Chosen columns and filter values still come from the declaration and the bound list.

**Why this priority**: The cooking API's meal, grocery, and profile reads are inner joins written by hand. A library that only reads one table cannot take those statements.

**Independent Test**: Render a select of two columns from two tables joined on one equality, with one bound filter, and compare the text and the bound value.

**Acceptance Scenarios**:

1. **Given** two tables joined on one pair of columns, **When** the caller renders a select of one column from each, **Then** the text names both tables, the join, and both columns qualified by their table.
2. **Given** a bound filter on the first table, **When** the caller renders the join, **Then** the filter value is bound and is not written into the statement text.
3. **Given** a select of one table and no join, **When** the caller renders it, **Then** the text is unchanged from the query wave, including unqualified column names.

---

### User Story 2 - Left join (Priority: P1)

A caller keeps every row of the first table and attaches a match from the second when one exists. The attachment is still an equality of two declared columns.

**Why this priority**: The cooking API left-joins recipes onto meal slots and profiles onto shared rows. An inner join would drop the rows those screens must show.

**Independent Test**: Render a left join and confirm the text keeps the unmatched rows of the first table.

**Acceptance Scenarios**:

1. **Given** a left join on one pair of columns, **When** the caller renders it, **Then** the text is a left join and qualifies every chosen column.
2. **Given** an inner join and a left join in that order, **When** the caller renders them, **Then** the text lists the joins in the order the caller wrote.

---

### User Story 3 - Reject a join the declaration does not support (Priority: P2)

A caller cannot join a table to itself, cannot attach a column from a table that is not part of the statement, and cannot invent a join kind this wave does not offer.

**Why this priority**: A silent alias, or a column from the wrong table, would render statement text the declaration does not mean.

**Independent Test**: Attempt a second use of the same table and confirm the statement is refused before it runs.

**Acceptance Scenarios**:

1. **Given** a join that uses a table already in the statement, **When** the caller builds it, **Then** the program fails before it runs.
2. **Given** a chosen column from a table that was not joined, **When** the caller builds it, **Then** the program fails before it runs.
3. **Given** a request for a right, full, or cross join, **When** the caller looks for that operation, **Then** this wave does not offer it.

---

### Edge Cases

- The join condition is equality of two declared columns. A bound value stays in the filter, not in the join attachment.
- More than one equality may attach the same join, combined with and. Other join conditions are out of scope.
- Filters, order, and limit from the query wave still apply to the whole statement.
- Membership tests compose with a join when that wave has landed. This wave does not require them.
- This wave does not execute the statement and does not write a migration.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-601**: A caller MUST be able to attach one declared table to a select with an inner join on equality of declared columns, and MUST be able to choose columns from each joined table.
- **FR-602**: A caller MUST be able to attach a table with a left join on the same kind of equality.
- **FR-603**: Joins MUST appear in the statement in the order the caller wrote them.
- **FR-604**: When more than one table is in the statement, every column reference MUST be qualified by its table. A select of one table MUST stay unqualified and MUST match the query wave.
- **FR-605**: Filter values MUST remain bound parameters. A join attachment MUST name columns, not bound values.
- **FR-606**: Using one table more than once, choosing a column from a table that is not in the statement, and a right, full, or cross join MUST NOT be offered. The repeated-table and unknown-column cases MUST fail before the program runs.
- **FR-607**: This wave MUST NOT execute statements and MUST NOT change create-table text.

### Key Entities

- **Joined select**: A starting table, zero or more join attachments, chosen columns, and the existing filters, order, and limit.
- **Join attachment**: Inner or left, the attached table, and one or more column equalities that name a column of the attached table and a column of a table already in the statement.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-601**: The inner-join fixture and the left-join fixture match the join contract, including qualified names and the single bound filter value.
- **SC-602**: A one-table select from the query wave still matches that wave's contract, with zero bytes different.
- **SC-603**: A second use of the same table, and a column from a table that was not joined, each fail before the program runs.

## Assumptions

- Wave 002 is implemented. Wave 005 is not required. If it has landed, a membership test may appear in the filter.
- Table names are the qualifiers. Aliases and self-joins wait for their own specification.
- The cooking API's handwritten joins are the motivation. This wave does not edit those sources.
