# Data Model: Schema and DDL

No runtime database. These are the values a caller holds in memory.

## Column

| Field | Required | Notes |
|-------|----------|-------|
| name | yes, after `table` | Empty until `table` stamps the field name |
| table | yes, after `table` | Empty until `table` stamps it |
| sql_type | yes | `integer`, `real`, `text`, or `blob` |
| not_null | no, default false | Set true by `primaryKey` as well as `notNull` |
| primary_key | no, default false | At most one per table in this wave |
| auto_increment | no, default false | Rendered only beside a primary key |
| is_unique | no, default false | Not rendered on a primary-key column |
| default_value | no, default none | One of none, int, real, text, expr |
| foreign_key | no | At most one. See Foreign key |

Validation: a declaration field whose type is not Column fails compilation. A table with zero columns fails compilation when its name is asked for.

## Foreign key

| Field | Required | Notes |
|-------|----------|-------|
| table | yes | Target table name, not checked against a catalog |
| column | yes | Target column name |
| on_delete | no, default no action | `no_action`, `cascade`, `set_null`, `restrict` |

`onDelete` on a column with no foreign key changes nothing.

## Index

| Field | Required | Notes |
|-------|----------|-------|
| name | yes | Caller-chosen |
| table | yes | Taken from the table value, not a string the caller types beside the columns |
| columns | yes | Ordered. May be more than one |
| is_unique | no, default false | |

An index is not a field of the table struct.

## Create statement

Caller-owned text. One table or one index. Optional "if not exists". No bound parameters: defaults are schema literals.

## Relationships

- A table has one or more columns.
- A column has at most one default and at most one foreign key.
- An index belongs to one table and cites that table's columns in order.
