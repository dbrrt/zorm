# Research: Query Builder

## Decision: Copy the builder, including its sharp edges

**Decision**: Port `query.zig` from `cuichette/platform/lib/zorm/src/query.zig`. Keep these current behaviors:

- Repeated `where` combines with AND. Nested and / or / not keep parentheses.
- Ascending `orderBy` omits `ASC`. Descending appends ` DESC`.
- `limit` and `offset` are integer literals, not bound parameters.
- Update or delete with no condition omits WHERE.
- Insert rows must share column names in the same order (`error.RowShapeMismatch`). No rows or no assignments is `error.NoValues`.
- `count` with an alias is `COUNT(*) AS "alias"`. Other aggregates are `SUM` / `AVG` / `MIN` / `MAX` of a quoted column.
- Having names an alias by an ordinary column name. There is no aggregate-expression type.
- Allocation failure during a chain is stored and returned from `toSql`.

**Rationale**: The cooking API already calls select, insert, update, and delete. Principle VI forbids tightening unqualified deletes during the move.

**Alternatives considered**: Refuse an update or delete that has no condition. Safer, and a behavior change. Out of scope until its own specification.

## Decision: One table, no execution

**Decision**: Each builder takes one table value. The result is statement text plus ordered bound values (`nul`, `int`, `real`, `text`, `blob`, `boolean`). The library does not run the statement.

**Rationale**: That is the in-tree split. The cooking API binds and executes. Joins and `IN` are absent there and stay absent here.

**Alternatives considered**: Return rows from an executor. That would pull a driver into the library and break Principle V.

## Decision: Root grows by the query names only

**Decision**: Add `pub const query = @import("query.zig");` and the re-exports listed in the contract. Do not import snapshot, diff, or migrate in this wave.

**Rationale**: Wave 003 may land before or after this one. The root must compile with only the files that exist. Wave 001's root has schema and ddl. This wave adds query.

**Alternatives considered**: Re-export `MemoryExecutor` from the root because the README mentions it. It is not a query type, and the in-tree root does not export it. Wave 003 keeps it on `zorm.migrate`.

## Decision: Do not extend the walkthrough here

**Decision**: This wave does not create `examples/demo.zig`. If wave 003 has already added a migration walkthrough, this wave does not append query prints to it.

**Rationale**: The contracted statements are unit tests. A shared demo would make the two waves edit one file in an order-dependent way.

**Alternatives considered**: Always append the in-tree demo's query section. Rejected for that ordering problem.
