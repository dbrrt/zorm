# Feature Specification: Caller Cutover

**Feature Branch**: `004-caller-cutover`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "Last extraction wave: the cooking API depends on this library for the host server, the freestanding worker, and migration generation. Statement text for the cooking schema does not change. The in-tree ORM is no longer imported."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Build the host server against this library (Priority: P1)

The cooking API's native server builds and links this library instead of the in-tree copy. Accounts, pantry, recipes, plans, ingredients, and cuisines still compile the same declarations and the same queries.

**Why this priority**: The host server is the local path developers run. If it does not link, the extraction has not happened.

**Independent Test**: Build the cooking API server with the dependency pointed at this repository and confirm the build finishes.

**Acceptance Scenarios**:

1. **Given** the cooking API depending on this repository, **When** the native server is built, **Then** the build finishes and the server binary is produced.
2. **Given** that build, **When** the API sources are compiled, **Then** they resolve the library by its public module name and do not compile the in-tree copy.

---

### User Story 2 - Build the worker against this library (Priority: P1)

The cooking API's freestanding worker builds against this same repository. The worker target does not gain an operating-system dependency from the library.

**Why this priority**: The published API is the worker. A host-only extraction would leave the in-tree copy in place for the target that ships.

**Independent Test**: Build the worker with the dependency pointed at this repository and confirm the worker artifact is produced.

**Acceptance Scenarios**:

1. **Given** the cooking API depending on this repository for the freestanding worker target, **When** the worker is built, **Then** the build finishes and the worker artifact is produced.
2. **Given** that build, **When** the link is inspected, **Then** it uses this library's module, built for freestanding wasm32, and does not use the in-tree copy.

---

### User Story 3 - Keep generated schema text (Priority: P1)

The cooking migration generator, pointed at this library, prints the same create statements it printed against the in-tree ORM. Tables, indexes, defaults, and foreign keys in the cooking schema are unchanged.

**Why this priority**: A spelling change in generated SQL is a migration the cooking database did not ask for. Principle VI treats that as a break.

**Independent Test**: Record the generator's output before the switch and compare it after. The two outputs are identical.

**Acceptance Scenarios**:

1. **Given** a recording of the generator output taken against the in-tree ORM, **When** the generator runs against this library, **Then** the output is byte-for-byte the same.
2. **Given** the cooking schema sources, **When** they are compiled against this library, **Then** no declaration is edited to make the output match.

---

### User Story 4 - Keep the API tests (Priority: P2)

The cooking API's own tests pass against this library. Failures are fixed in the library only when they are extraction mistakes. The tests are not weakened to go green.

**Why this priority**: The build can succeed while a query renders differently. The API tests are the caller-level check. They follow the three stories that prove the switch itself.

**Independent Test**: Run the cooking API test command after the dependency change.

**Acceptance Scenarios**:

1. **Given** the dependency change, **When** the cooking API tests run, **Then** they pass.
2. **Given** a test that failed because statement text changed, **When** it is fixed, **Then** the fix restores the previous text in this library. The test assertion is not relaxed.

---

### User Story 5 - Retire the in-tree import (Priority: P2)

After the host, the worker, and the generator all use this repository, the cooking API's package manifest does not point at the in-tree ORM. Nothing in the API build imports that directory.

**Why this priority**: Leaving both copies imported means the next edit will land in the wrong one. Retirement follows a green build, not the other way around.

**Independent Test**: Read the API package manifest and confirm the ORM dependency path is this repository. Confirm the API build no longer names the in-tree directory.

**Acceptance Scenarios**:

1. **Given** a finished cutover, **When** the API package manifest is read, **Then** the ORM dependency is this repository and is not the in-tree path.
2. **Given** a finished cutover, **When** the API build description is read, **Then** every place that used to import the ORM imports this library's module.
3. **Given** a finished cutover, **When** a reader looks for the behavior reference, **Then** this repository's tests are that reference. The in-tree tree is not required to build the API.

---

### Edge Cases

- The host and the worker are two dependency builds of one package, with different targets. They must not be two forks of the source.
- A fingerprint or package name change that makes the package a different package is a failed cutover. The name stays `zorm`.
- The cooking schema files stay in the cooking API. This wave does not move application tables into this library.
- This wave does not add joins, a driver, or a dialect, even if an API call would be shorter with one.
- If the worker build fails because the library called the operating system, the fix removes that call. It does not stub a database.
- The in-tree directory may remain on disk during the wave as a diff reference. It must not remain on the API's build path when the wave ends.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-401**: The cooking API host build MUST depend on this repository and MUST produce the server binary.
- **FR-402**: The cooking API worker build MUST depend on this repository, target freestanding wasm32, and MUST produce the worker artifact.
- **FR-403**: Both builds MUST import the public module named `zorm`. Neither build MUST compile the in-tree ORM.
- **FR-404**: The cooking migration generator, run against this library, MUST print the same bytes it printed against the in-tree ORM. Cooking schema sources MUST NOT be edited to force that match.
- **FR-405**: The cooking API test command MUST pass after the switch. A statement mismatch MUST be fixed by restoring the previous text, not by weakening the test.
- **FR-406**: When the wave ends, the API package manifest MUST NOT point at the in-tree ORM path.
- **FR-407**: This wave MUST NOT add query or schema features the API does not already use. Waves 001 through 003 are the library it links.
- **FR-408**: Application tables MUST stay in the cooking API. This library MUST NOT gain a cooking-specific schema.

### Key Entities

- **Package dependency**: The cooking API's declared ORM dependency. After this wave it names this repository.
- **Host build**: The native server target.
- **Worker build**: The freestanding wasm32 target.
- **Generator output**: The create statements printed for the cooking schema. A before-and-after pair of byte strings.
- **In-tree copy**: The ORM directory inside the cooking platform. Not on the API build path when this wave ends.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-401**: The native server build and the worker build both finish against this repository.
- **SC-402**: The generator output after the switch equals the recording taken before it, with zero bytes different.
- **SC-403**: The cooking API tests pass.
- **SC-404**: The API package manifest contains one ORM dependency and its path is this repository. The in-tree relative path is absent.

## Assumptions

- Waves 001, 002, and 003 are implemented. This wave does not re-specify them and does not start until they are in this repository.
- The cooking API is `cuichette/platform/apps/api`. Its current ORM dependency is the relative path `../../lib/zorm`.
- "This repository" may be consumed as a path dependency. Publishing to a registry is out of scope.
- The before-recording of generator output is taken in the cutover itself, from the in-tree ORM, immediately before the manifest change. There is no checked-in golden file in this repository today.
- Removing the in-tree directory from the cooking platform tree is optional once nothing imports it. The requirement is that the API build does not use it.
