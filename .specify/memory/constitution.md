<!--
Sync Impact Report
- Version change: (unratified template) → 1.0.0
- Modified principles:
  - [PRINCIPLE_1_NAME] → I. Values Stay Parameters
  - [PRINCIPLE_2_NAME] → II. One Dialect, Named
  - [PRINCIPLE_3_NAME] → III. Columns Are the Names
  - [PRINCIPLE_4_NAME] → IV. Migrations Are Idempotent and Honest
  - [PRINCIPLE_5_NAME] → V. The Library Does Not Own a Connection
- Added sections:
  - Platform and Extraction
  - Development Workflow
- Added principle:
  - VI. Extraction Preserves Caller SQL
- Removed sections: none (template placeholders replaced)
- Follow-up TODOs: none
-->

# zorm Constitution

## Core Principles

### I. Values Stay Parameters

A value supplied by a caller MUST be a bound parameter. It MUST NOT be
interpolated into statement text. This includes text, numbers, blobs, booleans,
and nulls used as data. Quoting a text default that is part of a column
declaration is schema, not data, and is the one place a literal is rendered.
A change that builds a statement by concatenating a caller value is rejected.

### II. One Dialect, Named

The library speaks the SQLite dialect used by Cloudflare D1. Boolean storage
is an integer. Identifiers are quoted. A behavior that is not valid in that
dialect MUST NOT be emitted. Another dialect is out of scope until it has its
own specification. The library MUST NOT detect a backend at runtime and switch
dialects.

### III. Columns Are the Names

A table declaration names each column. A query, an index, and a foreign key
refer to those columns. A misspelled column MUST fail before the program runs.
A field that is not a column MUST fail the same way. Stringly table or column
names in the caller's query are not a second API.

### IV. Migrations Are Idempotent and Honest

A migration's identity is its tag. Applying the same tag again MUST NOT execute
its statements again. Diffing two schema snapshots is how migration text is
produced. When SQLite cannot change a column in place, the diff MUST say so
with a review warning and MUST NOT invent a table rebuild. Dropping a warning
on the floor, or emitting rebuild steps the caller did not write, is rejected.

### V. The Library Does Not Own a Connection

The library renders statements and, for migrations, asks a caller-supplied
executor to run them. It MUST NOT open a database, embed a driver, or talk to
the network. An in-memory executor exists so tests and the walkthrough can run
with no database. A production driver stays in the caller.

### VI. Extraction Preserves Caller SQL

This repository exists to hold the ORM that already lives in the cooking
platform, without changing what that platform's declarations and queries
produce. The same declaration MUST produce the same create-table text. The
same query MUST produce the same statement text and the same bound values, in
the same order. A behavior change requires a specification amendment and a
version bump. Silent cleanup during the move is a break.

## Platform and Extraction

The library is Zig. The compiler is the version pinned in `build.zig.zon`
(0.16.0). Core code is Zig with no C dependency. It MUST build as a module for
the host and for freestanding wasm32, because the cooking API links it both
ways. It MUST NOT call the operating system.

The public surface stays the one the current callers use: declare a schema,
render create statements, build parameterized queries, snapshot, diff, and
apply migrations by tag. Joins, composite primary keys, an `IN` list, a second
dialect, and a built-in database driver are not part of the extraction. Each
waits for its own specification.

The in-tree copy under the cooking platform remains the behavior reference
until the cutover wave. After that wave, this repository is the reference, and
the cooking API does not import the in-tree copy.

## Development Workflow

Work follows Spec Kit: constitution, specification, plan, tasks, then
implementation. Waves are sequential specifications. A later wave MUST NOT be
implemented before the waves it depends on.

A change is acceptable only when all of the following hold:

- It complies with Principles I–VI.
- `zig build test` passes.
- Statement text covered by a contract still matches that contract.
- Public API changes are called out. Breaking changes require a MAJOR version
  bump and a migration note.

Reviewers reject a change that interpolates a caller value, emits another
dialect, generates a silent column rebuild, or alters cooking-platform SQL
without a specification amendment.

## Governance

This constitution supersedes style preferences and informal cleanup during the
extraction. Specs, plans, and tasks MUST be checked against it before
implementation. If a proposal conflicts with a principle, the principle wins
unless this document is amended first.

Amendments are pull requests that change this file, state the version bump,
and list which principles changed. Versioning is semantic:

- MAJOR: a principle is removed or redefined so existing decisions no longer
  comply.
- MINOR: a new principle or a materially expanded rule.
- PATCH: wording that does not change what is required.

Ratification and amendment dates use ISO `YYYY-MM-DD`. Compliance is reviewed
on every change to statement rendering, the migration diff, the public API, or
the cooking-platform dependency. Guidance that restates these rules lives in
`.specify/memory/constitution.md` and is not copied into feature specs.

**Version**: 1.0.0 | **Ratified**: 2026-12-05 | **Last Amended**: 2026-12-05
