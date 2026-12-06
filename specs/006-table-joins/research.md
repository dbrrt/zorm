# Research: Table Joins

## Decision: Qualify names only when a join is present

**Decision**: A select with no join renders column names as wave 002 does: `"email"`. A select with one or more joins renders every column reference as `"table"."column"`, including filters, order, group, and the join attachment.

**Rationale**: Joined tables collide on `id`. Qualifying the one-table path would change the cooking API’s statements. Principle VI forbids that.

**Alternatives considered**: Always qualify, and update the cooking API in the same wave. That is a second cutover. Rejected.

## Decision: Inner and left, equality only, no aliases

**Decision**: `join` renders `INNER JOIN`. `leftJoin` renders `LEFT JOIN`. Each takes the attached table and one or more column pairs. A pair is two `Column` values. Several pairs on one attachment render `ON` equalities joined by `AND`. The same table value twice is a compile error. There is no alias parameter.

**Rationale**: The cooking reads that motivate this wave are `INNER JOIN` and `LEFT JOIN` on `table.column = other.column`. Self-joins need aliases, and aliases would reopen qualification. They wait.

**Alternatives considered**: A free-form `ON` condition that can bind values. Bound filters already have `where`. Putting values in `ON` blurs the rule that the attachment names columns. Rejected for this wave. Right, full, and cross joins are not used by the cooking reads this wave is for.

## Decision: Unknown columns fail at compile time

**Decision**: The builder stores the set of tables in the statement. `pick`, `where`, `orderBy`, `groupBy`, and a join pair accept columns whose table is in that set. A column of another table is a compile error that names the column. Methods stay chainable.

**Rationale**: Principle III. A runtime string check would accept a typo until `toSql`.

**Alternatives considered**: Check only at `toSql`. Later, and easier to skip. Rejected.

## Decision: Insert, update, and delete do not join

**Decision**: Join methods exist on select only.

**Rationale**: The handwritten cooking statements this wave replaces are selects. Updating through a join is a different statement shape.

**Alternatives considered**: Join on update. Not required by the spec. Rejected.
