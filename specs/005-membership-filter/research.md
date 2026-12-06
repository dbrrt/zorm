# Research: Membership Filter

## Decision: One condition kind, two helpers

**Decision**: Add a membership condition: a column name, a negated flag, and an ordered list of `Value`. `inList` sets negated false. `notIn` sets negated true. Render `IN` or `NOT IN` with one `?` per value. Append those values to `Rendered.params` when the condition is visited, before later conditions.

**Rationale**: The cooking API writes `id IN (?, ?)` and `slug NOT IN (?, ?)`. One kind keeps composition with `and_`, `or_`, and `not_` free. A single-value list stays `IN (?)` and is not rewritten as `=`.

**Alternatives considered**: Rewrite a one-value list as equality. That would hide the call. A subquery form of `IN`. The cooking calls bind values, not statements. Rejected.

## Decision: An empty list is a render error

**Decision**: Zero values returns `error.EmptyInList` from `toSql` and no statement. Both helpers fail the same way.

**Rationale**: `IN ()` is not valid SQLite. Rendering a tautology or a contradiction would pick a meaning the caller did not write.

**Alternatives considered**: Render `0` or `1` so the statement is always legal. That changes which rows match. Rejected.

## Decision: Do not touch one-table fixtures

**Decision**: Select, insert, update, delete, groups, and aggregates render as wave 002 locked them. This wave adds tests; it does not edit those expected strings.

**Rationale**: Principle VI. The cooking API already depends on those bytes.

**Alternatives considered**: Qualify columns while editing the renderer. That is wave 006’s rule, and only when a join is present. Not this wave.
