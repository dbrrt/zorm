# Feature Specification: Membership Filter

**Feature Branch**: `005-membership-filter`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "A caller can test one declared column against a list of bound values, including the negated test. An empty list is rejected. One-table statements from earlier waves stay the same."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Match any of a list (Priority: P1)

A caller filters one declared column by a list of values. Each value is bound. The statement text contains one placeholder per value and never the value itself.

**Why this priority**: Bulk reads and deletes in the cooking API already use this test in handwritten statements. Without it, those statements cannot move onto the library.

**Independent Test**: Render a select whose filter lists two text values, and compare the text and the bound order.

**Acceptance Scenarios**:

1. **Given** a select filtered by two text values of one column, **When** the caller renders it, **Then** the text lists two placeholders and the bound values are those two strings in the order given.
2. **Given** a list of integers, **When** the caller renders it, **Then** each integer is bound and none is written into the statement text.
3. **Given** a membership test combined with another comparison, **When** the caller renders it, **Then** both tests appear and the membership values are bound in list order before the later comparison's value.

---

### User Story 2 - Exclude a list (Priority: P1)

A caller asks for rows whose column is none of the listed values. The values are bound the same way as a match.

**Why this priority**: The cooking API also excludes a known set of slugs and account ids. The negated test is the same list, not a second way to pass values.

**Independent Test**: Render a filter that excludes two text values and compare the text and the bound order.

**Acceptance Scenarios**:

1. **Given** two text values to exclude, **When** the caller renders the filter, **Then** the text is the negated membership test and the bound values are those two strings in order.
2. **Given** a negated list inside a larger condition, **When** the caller renders it, **Then** the negation applies only to that list.

---

### User Story 3 - Reject an empty list (Priority: P2)

A caller who passes no values does not receive a statement. An empty membership test is not valid statement text.

**Why this priority**: An empty list cannot be rendered as a meaningful filter. Guessing a statement that matches every row, or none, would change the caller's meaning.

**Independent Test**: Render a membership test with no values and confirm the render fails and returns no statement.

**Acceptance Scenarios**:

1. **Given** a match against no values, **When** the caller renders it, **Then** the render fails and no statement is returned.
2. **Given** an exclusion of no values, **When** the caller renders it, **Then** the render fails the same way.

---

### Edge Cases

- One value is still a membership test with one placeholder. It is not rewritten as equality.
- The column is a declared column. A name that is not a column fails before the program runs.
- This wave stays on one table. It does not join.
- Null is a bound value when the caller puts it in the list. It is not a special membership syntax.
- Statements that do not use a membership test render as they did before this wave.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-501**: A caller MUST be able to filter one declared column by an ordered list of values. Each value MUST be bound, in that order, and MUST NOT be written into the statement text.
- **FR-502**: A caller MUST be able to exclude an ordered list the same way. The negation applies to that list.
- **FR-503**: A membership test with no values MUST fail the render and MUST NOT return statement text.
- **FR-504**: A membership test MUST compose with the existing and, or, and not conditions. Bound values stay in the order the statement visits them.
- **FR-505**: A statement that does not use a membership test MUST render the same text and the same bound values as it did before this wave.
- **FR-506**: This wave MUST NOT join tables, MUST NOT execute statements, and MUST NOT add a dialect.

### Key Entities

- **Membership test**: One declared column and an ordered list of at least one bound value, either matching or excluding.
- **Bound list**: The values, in caller order. They appear only in the parameter list.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-501**: The two-value match and the two-value exclusion both match the membership contract, including placeholder count and bound order.
- **SC-502**: An empty match and an empty exclusion each fail with no statement.
- **SC-503**: The select, insert, update, and delete fixtures from the query wave still match, with zero bytes different.

## Assumptions

- Waves 001 and 002 are implemented. This wave extends their condition tree. It does not require snapshots or the cooking-API cutover.
- The list is values for one column, not a nested statement and not a list of columns.
- A single-value list stays a membership test so the caller's wording is preserved.
- Cooking schema sources are not edited in this wave.
