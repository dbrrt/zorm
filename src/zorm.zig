//! zorm — schema declarations, SQLite create statements, parameterized queries,
//! JSON snapshots, and tag-idempotent migrations.
//!
//! This wave adds snapshot, diff, and migrate. The library still does not
//! open a database.

pub const dialect = @import("dialect.zig");
pub const schema = @import("schema.zig");
pub const ddl = @import("ddl.zig");
pub const query = @import("query.zig");
pub const snapshot = @import("snapshot.zig");
pub const diff = @import("diff.zig");
pub const migrate = @import("migrate.zig");

pub const version = "0.1.0";

pub const Dialect = dialect.Dialect;

pub const Column = schema.Column;
pub const SqlType = schema.SqlType;
pub const Default = schema.Default;
pub const ForeignKeyAction = schema.ForeignKeyAction;
pub const Index = schema.Index;
pub const PrimaryKey = schema.PrimaryKey;

pub const table = schema.table;
pub const integer = schema.integer;
pub const real = schema.real;
pub const text = schema.text;
pub const blob = schema.blob;
pub const boolean = schema.boolean;
pub const index = schema.index;
pub const primaryKey = schema.primaryKey;

pub const createTable = ddl.createTable;
pub const createTableWithKey = ddl.createTableWithKey;
pub const createIndex = ddl.createIndex;

pub const Value = query.Value;
pub const Op = query.Op;
pub const Expr = query.Expr;
pub const Predicate = query.Predicate;
pub const Condition = query.Condition;
pub const AggFn = query.AggFn;
pub const Assignment = query.Assignment;
pub const Rendered = query.Rendered;

pub const select = query.select;
pub const insert = query.insert;
pub const update = query.update;
pub const delete = query.delete;

pub const set = query.set;
pub const eq = query.eq;
pub const ne = query.ne;
pub const lt = query.lt;
pub const lte = query.lte;
pub const gt = query.gt;
pub const gte = query.gte;
pub const like = query.like;
pub const isNull = query.isNull;
pub const isNotNull = query.isNotNull;
pub const and_ = query.and_;
pub const or_ = query.or_;
pub const not_ = query.not_;
pub const inList = query.inList;
pub const notIn = query.notIn;
pub const columnOf = query.columnOf;
pub const bound = query.bound;
pub const call = query.call;
pub const cmp = query.cmp;
pub const cmpNull = query.cmpNull;

pub const Snapshot = snapshot.Snapshot;
pub const buildSnapshot = snapshot.build;
pub const buildSnapshotWith = snapshot.buildWith;
pub const generateMigration = diff.generate;
pub const Migration = migrate.Migration;
pub const Executor = migrate.Executor;
pub const applyMigrations = migrate.apply;

test {
    _ = dialect;
    _ = schema;
    _ = ddl;
    _ = query;
    _ = snapshot;
    _ = diff;
    _ = migrate;
    _ = @import("budget.zig");
}
