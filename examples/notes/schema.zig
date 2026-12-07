//! The notes schema, declared twice: how it started (v1) and how it grew (v2).
//! zorm diffs the two snapshots into migration 0002.

const zorm = @import("zorm");

const Column = zorm.Column;

pub const notes_v1 = zorm.table("notes", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    title: Column = zorm.text().notNull(),
    body: Column = zorm.text(),
});

pub const notes = zorm.table("notes", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    title: Column = zorm.text().notNull(),
    body: Column = zorm.text(),
    pinned: Column = zorm.boolean().notNull().default(.{ .int = 0 }),
});

pub const notes_by_title = zorm.index("notes_by_title", notes, &.{notes.title});

/// zorm tracks applied migrations in this table. Declaring it lets the
/// driver read and write the journal with the same query builders.
pub const journal = zorm.table(zorm.migrate.journal_table, struct {
    tag: Column = zorm.text().primaryKey(),
    applied_at: Column = zorm.integer().notNull(),
});
