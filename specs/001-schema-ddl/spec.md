# Feature Specification: Schema and DDL

**Feature Branch**: `001-schema-ddl`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "Extract the Zig ORM from cuichette into this library. First wave: a standalone package whose callers declare tables, columns, and indexes, and receive SQLite create-table and create-index text that matches the in-tree ORM."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Declare a table by its columns (Priority: P1)

A caller declares a table as a set of columns. Each column has a storage class and a name taken from the declaration. Afterwards the caller refers to a column as a field of that table, and that reference carries the table name and the column name.

**Why this priority**: Every later wave, and the cooking schema, starts from a declaration. Without it there is no library.

**Independent Test**: Declare a two-column table and read back the table name and each column name.

**Acceptance Scenarios**:

1. **Given** a table named `users` with an integer `id` and a text `email`, **When** the caller reads the names, **Then** the table name is `users`, the first column is `id`, and the second is `email`.
2. **Given** a declaration that includes a field which is not a column, **When** the caller declares the table, **Then** the declaration is rejected before the program runs, and the rejection names the table and the field.
3. **Given** a table with no columns, **When** the caller asks for its name, **Then** the declaration is rejected before the program runs.

---

### User Story 2 - Describe column constraints (Priority: P1)

A caller marks a column as a primary key, auto-increment, required, or unique, and may attach one default and one foreign key. A primary key is required. A boolean column is stored as an integer. These choices are part of the column the caller later quotes in queries.

**Why this priority**: The cooking schema uses primary keys, required text, defaults, and foreign keys with delete actions. A declaration that drops any of those cannot replace the in-tree ORM.

**Independent Test**: Build one column with each constraint and confirm the constraint is stored on that column.

**Acceptance Scenarios**:

1. **Given** an integer column marked primary key and auto-increment, **When** the caller inspects it, **Then** it is a primary key, it is required, and it is auto-increment.
2. **Given** a text column with a text default and a unique mark, **When** the caller inspects it, **Then** both the default and the unique mark are present.
3. **Given** a column that references `accounts.id` and deletes with cascade, **When** the caller inspects it, **Then** the reference names that table, that column, and cascade.
4. **Given** a boolean column, **When** the caller inspects its storage, **Then** the storage class is integer.

---

### User Story 3 - Emit a create-table statement (Priority: P1)

A caller turns one declared table into a single create-table statement. Identifiers are quoted. Constraints appear in a fixed order. The caller can ask for "create only if missing" or for an unconditional create. The statement matches what the in-tree ORM emits for the same declaration.

**Why this priority**: The cooking migration generator prints these statements. A different spelling is a broken extraction.

**Independent Test**: Render the fixture table from the contract and compare the statement byte for byte.

**Acceptance Scenarios**:

1. **Given** the fixture table in the create-table contract, **When** the caller asks for a create-if-missing statement, **Then** the text equals the contract statement.
2. **Given** the same table, **When** the caller asks for an unconditional create, **Then** the text has no "if not exists" and is otherwise the same statement.
3. **Given** a text default that contains an apostrophe, **When** the default is rendered, **Then** the apostrophe is doubled and the literal is single-quoted.
4. **Given** a primary-key column that was also marked unique, **When** the statement is rendered, **Then** the column shows the primary key and does not also show a separate unique constraint.

---

### User Story 4 - Declare and emit indexes (Priority: P2)

A caller declares an index by pointing at columns of a table, optionally marking it unique, and receives a create-index statement. The index is not a column of the table.

**Why this priority**: The cooking schema declares indexes beside tables. Create-table still has value without them, so this story follows the table statement.

**Independent Test**: Render one unique single-column index and one two-column index and compare both to the contract.

**Acceptance Scenarios**:

1. **Given** a unique index on `users.email` named `users_by_email`, **When** the caller asks for a create-if-missing index, **Then** the text equals the unique-index contract statement.
2. **Given** an index on `users.name` then `users.email`, **When** the caller asks for an unconditional create, **Then** the column list is in that order and the statement is not unique.
3. **Given** an index built from columns of a table, **When** the caller reads the index, **Then** its table name is that table's name.

---

### Edge Cases

- A foreign-key delete action of "no action" does not add an `ON DELETE` clause. Cascade, set null, and restrict do.
- Setting a delete action on a column that has no reference changes nothing and does not invent a reference.
- An expression default is copied verbatim, including parentheses the caller wrote. It is not quoted.
- A numeric default is rendered as a number, not a bound parameter.
- Real columns use the real storage class. Blob columns use blob.
- Table and column names are quoted even when they are ordinary words.
- This wave does not accept a composite primary key. A table has at most one primary-key column.
- This wave does not open a database and does not check that the statement executes.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-101**: A caller MUST be able to declare a table whose fields are columns, and then read each column's name and the table's name from that declaration.
- **FR-102**: A field that is not a column, and a table with no columns, MUST be rejected before the program runs.
- **FR-103**: The storage classes MUST be integer, real, text, and blob. A boolean column MUST use integer storage.
- **FR-104**: A caller MUST be able to mark a column primary key, auto-increment, required, or unique, and MUST be able to set one default and one foreign key with a delete action of no action, cascade, set null, or restrict.
- **FR-105**: Marking a column as a primary key MUST also mark it required.
- **FR-106**: Rendering a table MUST produce one create-table statement whose text matches the create-table contract for the fixture, including quoted identifiers, constraint order, and the optional "if not exists".
- **FR-107**: A text default MUST be single-quoted, and each apostrophe inside it MUST be doubled. An expression default MUST be copied verbatim. Numeric defaults MUST be rendered as numbers.
- **FR-108**: A primary-key column MUST be rendered as a primary key. Auto-increment MUST appear only on that primary-key clause. A separate unique constraint MUST NOT be added to a primary-key column.
- **FR-109**: A foreign key MUST name the target table and column. The no-action delete behavior MUST omit `ON DELETE`. The other three actions MUST render their spelled-out action.
- **FR-110**: A caller MUST be able to declare a named index over one or more columns of a declared table, optionally unique, and render it as a create-index statement matching the index contract.
- **FR-111**: The package MUST build as a module with no dependencies for the host and for freestanding wasm32, and MUST NOT require an operating-system call to declare a table or render a statement.
- **FR-112**: Statement text for a declaration that the in-tree ORM already renders MUST match that ORM byte for byte.

### Key Entities

- **Table**: A named set of columns, declared together. The name is shared by every column.
- **Column**: A name, a storage class, and optional primary-key, auto-increment, required, unique, default, and foreign-key marks.
- **Default**: Absent, an integer, a real, a text literal, or a verbatim expression.
- **Foreign key**: A target table, a target column, and a delete action.
- **Index**: A name, a table, an ordered list of columns, and a unique flag. Declared beside the table, not inside it.
- **Create statement**: The text for one table or one index. Owned by the caller after rendering.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-101**: The fixture create-table statement matches the contract, including the apostrophe-escaped text default case `'O''Brien'`.
- **SC-102**: The unique index and the two-column index match the index contract.
- **SC-103**: A non-column field and an empty table are both rejected before the program runs.
- **SC-104**: The module builds for the host and for freestanding wasm32, and the declaration tests pass with the single test command.

## Assumptions

- The behavior reference is the in-tree ORM at v0.1.0 in the cooking platform. This wave copies that behavior; it does not redesign the declaration form.
- A table is declared as a struct of columns with defaults, which is the form the cooking schema already uses.
- One primary-key column per table is enough. Composite primary keys are a later specification.
- "Before the program runs" means a compile-time rejection, which is how callers learn about a bad declaration today.
- The cooking API's switch to this package is wave 004. This wave only makes the package exist and the statements match.
