# Data Model: Table Joins

## Joined select

A wave 002 select plus an ordered list of join attachments. The list may be empty. Empty means the wave 002 statement.

| Field | Required | Notes |
|-------|----------|-------|
| from | yes | The starting table |
| joins | no, default empty | Order is the order the caller attached them |
| columns, filters, order, limit, offset, group, having | no | Wave 002 fields. Unchanged |

## Join attachment

| Field | Required | Notes |
|-------|----------|-------|
| kind | yes | `inner` or `left` |
| table | yes | A declared table not already in the statement |
| pairs | yes | One or more equalities. Each side is a declared column |

A pair’s attached-side column belongs to the attached table. The other side belongs to a table already in the statement. Both are identifiers. Neither is a bound value.

## Qualification

When `joins` is empty, column text is `"column"`. When `joins` is not empty, column text is `"table"."column"`.

## Relationships

- Filters still append to `Rendered.params` in visit order. Join attachments append nothing.
- A membership condition from wave 005, if that wave has landed, is only a filter.
- Insert, update, and delete have no join list.
