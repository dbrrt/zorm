//! Type-safe query builder. Columns are referenced as values (`users.email`),
//! so typos are compile errors. Each builder accumulates intent and renders a
//! parameterized statement via `toSql()`: bound values become `?` placeholders
//! collected in `params`, never interpolated into the SQL text.
//!
//! Builder methods are chainable and defer error reporting: an allocation
//! failure mid-chain is stashed and surfaced by `toSql()`.

const std = @import("std");
const schema = @import("schema.zig");
const Dialect = @import("dialect.zig").Dialect;

const Column = schema.Column;

/// A bound parameter value.
pub const Value = union(enum) {
    nul,
    int: i64,
    real: f64,
    text: []const u8,
    blob: []const u8,
    boolean: bool,

    pub fn writeDebug(self: Value, buf: *std.ArrayList(u8), alloc: std.mem.Allocator) !void {
        switch (self) {
            .nul => try buf.appendSlice(alloc, "NULL"),
            .int => |n| try buf.print(alloc, "{d}", .{n}),
            .real => |f| try buf.print(alloc, "{d}", .{f}),
            .text => |t| try buf.print(alloc, "'{s}'", .{t}),
            .blob => |b| try buf.print(alloc, "<blob {d}B>", .{b.len}),
            .boolean => |b| try buf.appendSlice(alloc, if (b) "true" else "false"),
        }
    }
};

pub const Op = enum {
    eq,
    ne,
    lt,
    lte,
    gt,
    gte,
    like,
    is_null,
    is_not_null,

    fn sql(self: Op) []const u8 {
        return switch (self) {
            .eq => "=",
            .ne => "<>",
            .lt => "<",
            .lte => "<=",
            .gt => ">",
            .gte => ">=",
            .like => "LIKE",
            .is_null => "IS NULL",
            .is_not_null => "IS NOT NULL",
        };
    }

    fn takesValue(self: Op) bool {
        return self != .is_null and self != .is_not_null;
    }
};

pub const Predicate = struct {
    table: []const u8 = "",
    column: []const u8,
    op: Op,
    value: Value = .nul,
};

/// One declared column tested against an ordered list of bound values.
/// `negated` selects `NOT IN`. An empty `values` list fails at `toSql`.
pub const Membership = struct {
    table: []const u8 = "",
    column: []const u8,
    negated: bool = false,
    values: []const Value,
};

/// A boolean condition tree. Leaves are single `Predicate`s or a membership
/// list; `all`/`any` combine children with AND/OR, and `not` negates one.
/// Build leaves with the comparison helpers (`eq`, `gt`, `inList`, ...) and
/// compose them with `and_`/`or_`/`not_`. Builders deep-copy the tree they're
/// handed, so it's safe to build a condition inline from temporaries.
pub const Condition = union(enum) {
    leaf: Predicate,
    membership: Membership,
    all: []const Condition, // joined with AND
    any: []const Condition, // joined with OR
    not: *const Condition,
};

// ---- Predicate helpers -----------------------------------------------------
// Each returns a leaf `Condition` so it can be used directly in `where(...)`
// or nested inside `and_`/`or_`/`not_`.

fn leaf(col: Column, op: Op, value: Value) Condition {
    return .{ .leaf = .{ .table = col.table, .column = col.name, .op = op, .value = value } };
}

pub fn eq(col: Column, value: Value) Condition {
    return leaf(col, .eq, value);
}
pub fn ne(col: Column, value: Value) Condition {
    return leaf(col, .ne, value);
}
pub fn lt(col: Column, value: Value) Condition {
    return leaf(col, .lt, value);
}
pub fn lte(col: Column, value: Value) Condition {
    return leaf(col, .lte, value);
}
pub fn gt(col: Column, value: Value) Condition {
    return leaf(col, .gt, value);
}
pub fn gte(col: Column, value: Value) Condition {
    return leaf(col, .gte, value);
}
pub fn like(col: Column, value: Value) Condition {
    return leaf(col, .like, value);
}
pub fn isNull(col: Column) Condition {
    return leaf(col, .is_null, .nul);
}
pub fn isNotNull(col: Column) Condition {
    return leaf(col, .is_not_null, .nul);
}

/// `"column" IN (?, ...)`. Each value is bound in order. An empty slice fails at `toSql`.
pub fn inList(col: Column, values: []const Value) Condition {
    return .{ .membership = .{ .table = col.table, .column = col.name, .values = values } };
}

/// `"column" NOT IN (?, ...)`. Each value is bound in order. An empty slice fails at `toSql`.
pub fn notIn(col: Column, values: []const Value) Condition {
    return .{ .membership = .{ .table = col.table, .column = col.name, .negated = true, .values = values } };
}

/// Combine conditions with AND: `and_(&.{ eq(...), gt(...) })`.
pub fn and_(conds: []const Condition) Condition {
    return .{ .all = conds };
}
/// Combine conditions with OR: `or_(&.{ eq(...), eq(...) })`.
pub fn or_(conds: []const Condition) Condition {
    return .{ .any = conds };
}
/// Negate a condition: `not_(&eq(...))`. Takes a pointer so the tree stays a
/// plain value type; the pointee only needs to outlive the `where(...)` call
/// that copies it.
pub fn not_(cond: *const Condition) Condition {
    return .{ .not = cond };
}

pub const Assignment = struct {
    column: []const u8,
    value: Value,
};

/// A column/value pair for INSERT and UPDATE.
pub fn set(col: Column, value: Value) Assignment {
    return .{ .column = col.name, .value = value };
}

/// The result of rendering a builder. Owns both slices.
pub const Rendered = struct {
    sql: []u8,
    params: []Value,

    pub fn deinit(self: *Rendered, alloc: std.mem.Allocator) void {
        alloc.free(self.sql);
        alloc.free(self.params);
    }
};

const OrderBy = struct {
    table: []const u8 = "",
    column: []const u8,
    descending: bool,
};

// ---- Condition tree: copy / free / render ----------------------------------

/// Deep-copy a condition into `alloc`-owned memory. Leaf `Predicate`s (and the
/// strings they borrow) are copied by value, matching the builders' existing
/// "values are copied in" contract; only the tree's interior arrays/nodes are
/// heap-allocated. Freed by `freeCondition`.
fn cloneCondition(alloc: std.mem.Allocator, c: Condition) !Condition {
    switch (c) {
        .leaf => |p| return .{ .leaf = p },
        .membership => |m| return .{ .membership = .{
            .table = m.table,
            .column = m.column,
            .negated = m.negated,
            .values = try alloc.dupe(Value, m.values),
        } },
        .all, .any => |kids| {
            const out = try alloc.alloc(Condition, kids.len);
            var filled: usize = 0;
            errdefer {
                for (out[0..filled]) |k| freeCondition(alloc, k);
                alloc.free(out);
            }
            for (kids, 0..) |k, i| {
                out[i] = try cloneCondition(alloc, k);
                filled = i + 1;
            }
            return if (c == .all) .{ .all = out } else .{ .any = out };
        },
        .not => |child| {
            const node = try alloc.create(Condition);
            errdefer alloc.destroy(node);
            node.* = try cloneCondition(alloc, child.*);
            return .{ .not = node };
        },
    }
}

fn freeCondition(alloc: std.mem.Allocator, c: Condition) void {
    switch (c) {
        .leaf => {},
        .membership => |m| alloc.free(m.values),
        .all, .any => |kids| {
            for (kids) |k| freeCondition(alloc, k);
            alloc.free(kids);
        },
        .not => |child| {
            freeCondition(alloc, child.*);
            alloc.destroy(child);
        },
    }
}

fn quoteColumn(
    buf: *std.ArrayList(u8),
    alloc: std.mem.Allocator,
    qualify: bool,
    table: []const u8,
    column: []const u8,
) !void {
    if (qualify and table.len != 0) {
        try buf.print(alloc, "\"{s}\".\"{s}\"", .{ table, column });
    } else {
        try buf.print(alloc, "\"{s}\"", .{column});
    }
}

fn renderCondition(
    buf: *std.ArrayList(u8),
    params: *std.ArrayList(Value),
    alloc: std.mem.Allocator,
    dialect: Dialect,
    c: Condition,
    qualify: bool,
) !void {
    switch (c) {
        .leaf => |p| {
            try quoteColumn(buf, alloc, qualify, p.table, p.column);
            if (p.op.takesValue()) {
                try buf.print(alloc, " {s} ", .{p.op.sql()});
                try params.append(alloc, p.value);
                try dialect.writePlaceholder(buf, alloc, params.items.len);
            } else {
                try buf.print(alloc, " {s}", .{p.op.sql()});
            }
        },
        .membership => |m| {
            if (m.values.len == 0) return error.EmptyInList;
            try quoteColumn(buf, alloc, qualify, m.table, m.column);
            try buf.print(alloc, " {s}IN (", .{if (m.negated) "NOT " else ""});
            for (m.values, 0..) |value, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try params.append(alloc, value);
                try dialect.writePlaceholder(buf, alloc, params.items.len);
            }
            try buf.append(alloc, ')');
        },
        .all, .any => |kids| {
            const joiner = if (c == .all) " AND " else " OR ";
            // An empty group would be invalid SQL; render a constant instead.
            if (kids.len == 0) {
                try buf.appendSlice(alloc, dialect.constant(c == .all));
                return;
            }
            try buf.append(alloc, '(');
            for (kids, 0..) |k, i| {
                if (i > 0) try buf.appendSlice(alloc, joiner);
                try renderCondition(buf, params, alloc, dialect, k, qualify);
            }
            try buf.append(alloc, ')');
        },
        .not => |child| {
            try buf.appendSlice(alloc, "NOT (");
            try renderCondition(buf, params, alloc, dialect, child.*, qualify);
            try buf.append(alloc, ')');
        },
    }
}

/// Append a `WHERE ...` (or, with `keyword`, `HAVING ...`) clause built from a
/// list of top-level conditions joined with AND, collecting bound params.
fn renderClause(
    buf: *std.ArrayList(u8),
    params: *std.ArrayList(Value),
    alloc: std.mem.Allocator,
    dialect: Dialect,
    keyword: []const u8,
    conds: []const Condition,
    qualify: bool,
) !void {
    if (conds.len == 0) return;
    try buf.print(alloc, " {s} ", .{keyword});
    for (conds, 0..) |c, i| {
        if (i > 0) try buf.appendSlice(alloc, " AND ");
        try renderCondition(buf, params, alloc, dialect, c, qualify);
    }
}

// ---- SELECT ----------------------------------------------------------------

/// A SQL aggregate function.
pub const AggFn = enum {
    count,
    sum,
    avg,
    min,
    max,

    fn sql(self: AggFn) []const u8 {
        return switch (self) {
            .count => "COUNT",
            .sum => "SUM",
            .avg => "AVG",
            .min => "MIN",
            .max => "MAX",
        };
    }
};

/// One entry in a SELECT projection list: a bare column, or an aggregate over a
/// column (or `*`), optionally aliased.
pub const NamedColumn = struct {
    table: []const u8,
    name: []const u8,
};

pub const Projection = union(enum) {
    column: NamedColumn,
    aggregate: struct {
        func: AggFn,
        column: ?NamedColumn = null, // null => COUNT(*)
        alias: ?[]const u8 = null,
    },

    fn render(self: Projection, buf: *std.ArrayList(u8), alloc: std.mem.Allocator, qualify: bool) !void {
        switch (self) {
            .column => |c| try quoteColumn(buf, alloc, qualify, c.table, c.name),
            .aggregate => |a| {
                if (a.column) |c| {
                    try buf.print(alloc, "{s}(", .{a.func.sql()});
                    try quoteColumn(buf, alloc, qualify, c.table, c.name);
                    try buf.append(alloc, ')');
                } else {
                    try buf.print(alloc, "{s}(*)", .{a.func.sql()});
                }
                if (a.alias) |al| try buf.print(alloc, " AS \"{s}\"", .{al});
            },
        }
    }
};

const JoinKind = enum { inner, left };

const JoinPair = struct {
    left_table: []const u8,
    left_column: []const u8,
    right_table: []const u8,
    right_column: []const u8,
};

const JoinAttachment = struct {
    kind: JoinKind,
    table: []const u8,
    pairs: []JoinPair,
};

fn columnInScope(comptime tables: anytype, comptime col: Column) bool {
    for (tables) |name| {
        if (std.mem.eql(u8, name, col.table)) return true;
    }
    return false;
}

fn requireColumn(comptime tables: anytype, comptime col: Column) void {
    if (col.table.len == 0) return;
    if (!columnInScope(tables, col)) {
        @compileError("column \"" ++ col.name ++ "\" is not on a joined table");
    }
}

fn requireNewTable(comptime tables: anytype, comptime name: []const u8) void {
    for (tables) |existing| {
        if (std.mem.eql(u8, existing, name)) {
            @compileError("table \"" ++ name ++ "\" is already in the statement");
        }
    }
}

fn withTable(comptime tables: anytype, comptime name: []const u8) [tables.len + 1][]const u8 {
    var out: [tables.len + 1][]const u8 = undefined;
    for (tables, 0..) |existing, i| out[i] = existing;
    out[tables.len] = name;
    return out;
}

fn pairSide(comptime pair: anytype, comptime index: usize) Column {
    return pair[index];
}

/// A select whose comptime `tables` list is the FROM table plus each join.
/// `join` and `leftJoin` return the next scope by value, so chain them before
/// `defer deinit`.
fn Select(comptime tables: anytype) type {
    return struct {
        const Self = @This();
        const qualify = tables.len > 1;

        alloc: std.mem.Allocator,
        from: []const u8,
        projections: std.ArrayList(Projection) = .empty,
        preds: std.ArrayList(Condition) = .empty,
        groups: std.ArrayList(NamedColumn) = .empty,
        havings: std.ArrayList(Condition) = .empty,
        orders: std.ArrayList(OrderBy) = .empty,
        joins: std.ArrayList(JoinAttachment) = .empty,
        limit_val: ?i64 = null,
        offset_val: ?i64 = null,
        err: ?anyerror = null,

        pub fn deinit(self: *Self) void {
            self.projections.deinit(self.alloc);
            for (self.preds.items) |c| freeCondition(self.alloc, c);
            self.preds.deinit(self.alloc);
            self.groups.deinit(self.alloc);
            for (self.havings.items) |c| freeCondition(self.alloc, c);
            self.havings.deinit(self.alloc);
            self.orders.deinit(self.alloc);
            for (self.joins.items) |j| self.alloc.free(j.pairs);
            self.joins.deinit(self.alloc);
        }

        /// Restrict the projection to specific columns (default is `*`).
        pub fn pick(self: *Self, comptime cols: anytype) *Self {
            comptime {
                for (cols) |c| requireColumn(tables, c);
            }
            inline for (cols) |c| self.projections.append(self.alloc, .{ .column = .{ .table = c.table, .name = c.name } }) catch |e| {
                self.err = e;
            };
            return self;
        }

        /// Add a `COUNT(*)` projection, optionally aliased.
        pub fn count(self: *Self, alias: ?[]const u8) *Self {
            self.projections.append(self.alloc, .{ .aggregate = .{ .func = .count, .alias = alias } }) catch |e| {
                self.err = e;
            };
            return self;
        }

        /// Add an aggregate projection over a column, e.g. `aggregate(.sum, price, "total")`.
        pub fn aggregate(self: *Self, func: AggFn, comptime col: Column, alias: ?[]const u8) *Self {
            comptime requireColumn(tables, col);
            self.projections.append(self.alloc, .{ .aggregate = .{
                .func = func,
                .column = .{ .table = col.table, .name = col.name },
                .alias = alias,
            } }) catch |e| {
                self.err = e;
            };
            return self;
        }

        pub fn where(self: *Self, condition: Condition) *Self {
            const owned = cloneCondition(self.alloc, condition) catch |e| {
                self.err = e;
                return self;
            };
            if (!conditionInScope(tables, owned)) {
                freeCondition(self.alloc, owned);
                self.err = error.ColumnNotInScope;
                return self;
            }
            self.preds.append(self.alloc, owned) catch |e| {
                freeCondition(self.alloc, owned);
                self.err = e;
            };
            return self;
        }

        pub fn groupBy(self: *Self, comptime col: Column) *Self {
            comptime requireColumn(tables, col);
            self.groups.append(self.alloc, .{ .table = col.table, .name = col.name }) catch |e| {
                self.err = e;
            };
            return self;
        }

        /// Filter grouped rows. Conditions may reference SELECT aliases (e.g. an
        /// aggregate aliased with `count("n")`), which SQLite resolves in HAVING.
        /// An alias has an empty table name and stays unqualified.
        pub fn having(self: *Self, condition: Condition) *Self {
            const owned = cloneCondition(self.alloc, condition) catch |e| {
                self.err = e;
                return self;
            };
            if (!conditionInScope(tables, owned)) {
                freeCondition(self.alloc, owned);
                self.err = error.ColumnNotInScope;
                return self;
            }
            self.havings.append(self.alloc, owned) catch |e| {
                freeCondition(self.alloc, owned);
                self.err = e;
            };
            return self;
        }

        pub fn orderBy(self: *Self, comptime col: Column, descending: bool) *Self {
            comptime requireColumn(tables, col);
            self.orders.append(self.alloc, .{ .table = col.table, .column = col.name, .descending = descending }) catch |e| {
                self.err = e;
            };
            return self;
        }

        pub fn limit(self: *Self, n: i64) *Self {
            self.limit_val = n;
            return self;
        }

        pub fn offset(self: *Self, n: i64) *Self {
            self.offset_val = n;
            return self;
        }

        pub fn join(self: Self, comptime tbl: anytype, comptime pairs: anytype) Select(withTable(tables, schema.nameOf(tbl))) {
            return self.attach(.inner, tbl, pairs);
        }

        pub fn leftJoin(self: Self, comptime tbl: anytype, comptime pairs: anytype) Select(withTable(tables, schema.nameOf(tbl))) {
            return self.attach(.left, tbl, pairs);
        }

        fn attach(self: Self, comptime kind: JoinKind, comptime tbl: anytype, comptime pairs: anytype) Select(withTable(tables, schema.nameOf(tbl))) {
            const attached = comptime schema.nameOf(tbl);
            comptime {
                requireNewTable(tables, attached);
                if (pairs.len == 0) @compileError("join needs at least one column pair");
                for (pairs) |pair| {
                    const left = pairSide(pair, 0);
                    const right = pairSide(pair, 1);
                    const left_new = std.mem.eql(u8, left.table, attached);
                    const right_new = std.mem.eql(u8, right.table, attached);
                    const left_old = columnInScope(tables, left);
                    const right_old = columnInScope(tables, right);
                    const ok = (left_new and right_old) or (right_new and left_old);
                    if (!ok) {
                        if (left_new and !right_new and !right_old) {
                            @compileError("column \"" ++ right.name ++ "\" is not on a joined table");
                        }
                        if (right_new and !left_new and !left_old) {
                            @compileError("column \"" ++ left.name ++ "\" is not on a joined table");
                        }
                        @compileError("join pair must name \"" ++ attached ++ "\" and a table already in the statement");
                    }
                }
            }

            const New = Select(withTable(tables, attached));
            var next: New = .{
                .alloc = self.alloc,
                .from = self.from,
                .projections = self.projections,
                .preds = self.preds,
                .groups = self.groups,
                .havings = self.havings,
                .orders = self.orders,
                .joins = self.joins,
                .limit_val = self.limit_val,
                .offset_val = self.offset_val,
                .err = self.err,
            };
            const owned = self.alloc.alloc(JoinPair, pairs.len) catch |e| {
                next.err = e;
                return next;
            };
            inline for (pairs, 0..) |pair, i| {
                const left = pairSide(pair, 0);
                const right = pairSide(pair, 1);
                owned[i] = .{
                    .left_table = left.table,
                    .left_column = left.name,
                    .right_table = right.table,
                    .right_column = right.name,
                };
            }
            next.joins.append(self.alloc, .{ .kind = kind, .table = attached, .pairs = owned }) catch |e| {
                self.alloc.free(owned);
                next.err = e;
            };
            return next;
        }

        pub fn toSql(self: *Self, dialect: Dialect) !Rendered {
            if (self.err) |e| return e;

            var buf: std.ArrayList(u8) = .empty;
            errdefer buf.deinit(self.alloc);
            var params: std.ArrayList(Value) = .empty;
            errdefer params.deinit(self.alloc);

            try buf.appendSlice(self.alloc, "SELECT ");
            if (self.projections.items.len == 0) {
                try buf.append(self.alloc, '*');
            } else {
                for (self.projections.items, 0..) |p, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    try p.render(&buf, self.alloc, qualify);
                }
            }
            try buf.print(self.alloc, " FROM \"{s}\"", .{self.from});

            for (self.joins.items) |joined| {
                try buf.print(self.alloc, " {s} JOIN \"{s}\" ON ", .{
                    if (joined.kind == .inner) "INNER" else "LEFT",
                    joined.table,
                });
                for (joined.pairs, 0..) |pair, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, " AND ");
                    try buf.print(self.alloc, "\"{s}\".\"{s}\" = \"{s}\".\"{s}\"", .{
                        pair.left_table,
                        pair.left_column,
                        pair.right_table,
                        pair.right_column,
                    });
                }
            }

            try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, qualify);

            if (self.groups.items.len > 0) {
                try buf.appendSlice(self.alloc, " GROUP BY ");
                for (self.groups.items, 0..) |g, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    try quoteColumn(&buf, self.alloc, qualify, g.table, g.name);
                }
            }

            try renderClause(&buf, &params, self.alloc, dialect, "HAVING", self.havings.items, qualify);

            if (self.orders.items.len > 0) {
                try buf.appendSlice(self.alloc, " ORDER BY ");
                for (self.orders.items, 0..) |o, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    try quoteColumn(&buf, self.alloc, qualify, o.table, o.column);
                    if (o.descending) try buf.appendSlice(self.alloc, " DESC");
                }
            }

            // LIMIT/OFFSET are integers, safe to inline as literals.
            if (self.limit_val) |n| try buf.print(self.alloc, " LIMIT {d}", .{n});
            if (self.offset_val) |n| try buf.print(self.alloc, " OFFSET {d}", .{n});

            return .{
                .sql = try buf.toOwnedSlice(self.alloc),
                .params = try params.toOwnedSlice(self.alloc),
            };
        }
    };
}

fn conditionInScope(comptime tables: anytype, c: Condition) bool {
    switch (c) {
        .leaf => |p| return p.table.len == 0 or tableAllowed(tables, p.table),
        .membership => |m| return m.table.len == 0 or tableAllowed(tables, m.table),
        .all, .any => |kids| {
            for (kids) |k| if (!conditionInScope(tables, k)) return false;
            return true;
        },
        .not => |child| return conditionInScope(tables, child.*),
    }
}

fn tableAllowed(comptime tables: anytype, name: []const u8) bool {
    for (tables) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

pub fn select(alloc: std.mem.Allocator, comptime tbl: anytype) Select([1][]const u8{schema.nameOf(tbl)}) {
    return .{ .alloc = alloc, .from = schema.nameOf(tbl) };
}

// ---- INSERT ----------------------------------------------------------------

pub const InsertBuilder = struct {
    alloc: std.mem.Allocator,
    table_name: []const u8,
    /// One owned copy of the assignments per row. The first row fixes the
    /// column list; every subsequent row must supply the same columns in the
    /// same order.
    rows: std.ArrayList([]Assignment) = .empty,
    returning_cols: std.ArrayList([]const u8) = .empty,
    err: ?anyerror = null,

    pub fn deinit(self: *InsertBuilder) void {
        for (self.rows.items) |row| self.alloc.free(row);
        self.rows.deinit(self.alloc);
        self.returning_cols.deinit(self.alloc);
    }

    /// Append a single row of `column = value` assignments. Call more than once
    /// (or use `valuesMany`) to insert multiple rows in one statement.
    pub fn values(self: *InsertBuilder, assignments: []const Assignment) *InsertBuilder {
        const owned = self.alloc.dupe(Assignment, assignments) catch |e| {
            self.err = e;
            return self;
        };
        self.rows.append(self.alloc, owned) catch |e| {
            self.alloc.free(owned);
            self.err = e;
        };
        return self;
    }

    /// Append several rows at once.
    pub fn valuesMany(self: *InsertBuilder, all_rows: []const []const Assignment) *InsertBuilder {
        for (all_rows) |row| _ = self.values(row);
        return self;
    }

    pub fn returning(self: *InsertBuilder, cols: []const Column) *InsertBuilder {
        for (cols) |c| self.returning_cols.append(self.alloc, c.name) catch |e| {
            self.err = e;
        };
        return self;
    }

    pub fn toSql(self: *InsertBuilder, dialect: Dialect) !Rendered {
        if (self.err) |e| return e;
        if (self.rows.items.len == 0) return error.NoValues;

        const columns = self.rows.items[0];
        if (columns.len == 0) return error.NoValues;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.print(self.alloc, "INSERT INTO \"{s}\" (", .{self.table_name});
        for (columns, 0..) |a, i| {
            if (i > 0) try buf.appendSlice(self.alloc, ", ");
            try buf.print(self.alloc, "\"{s}\"", .{a.column});
        }
        try buf.appendSlice(self.alloc, ") VALUES ");

        for (self.rows.items, 0..) |row, ri| {
            // Every row must line up with the first row's columns.
            if (row.len != columns.len) return error.RowShapeMismatch;
            if (ri > 0) try buf.appendSlice(self.alloc, ", ");
            try buf.append(self.alloc, '(');
            for (row, 0..) |a, ci| {
                if (!std.mem.eql(u8, a.column, columns[ci].column)) return error.RowShapeMismatch;
                if (ci > 0) try buf.appendSlice(self.alloc, ", ");
                try params.append(self.alloc, a.value);
                try dialect.writePlaceholder(&buf, self.alloc, params.items.len);
            }
            try buf.append(self.alloc, ')');
        }

        if (self.returning_cols.items.len > 0) {
            try buf.appendSlice(self.alloc, " RETURNING ");
            for (self.returning_cols.items, 0..) |c, i| {
                if (i > 0) try buf.appendSlice(self.alloc, ", ");
                try buf.print(self.alloc, "\"{s}\"", .{c});
            }
        }

        return .{
            .sql = try buf.toOwnedSlice(self.alloc),
            .params = try params.toOwnedSlice(self.alloc),
        };
    }
};

pub fn insert(alloc: std.mem.Allocator, tbl: anytype) InsertBuilder {
    return .{ .alloc = alloc, .table_name = schema.nameOf(tbl) };
}

// ---- UPDATE ----------------------------------------------------------------

pub const UpdateBuilder = struct {
    alloc: std.mem.Allocator,
    table_name: []const u8,
    assignments: std.ArrayList(Assignment) = .empty,
    preds: std.ArrayList(Condition) = .empty,
    err: ?anyerror = null,

    pub fn deinit(self: *UpdateBuilder) void {
        self.assignments.deinit(self.alloc);
        for (self.preds.items) |c| freeCondition(self.alloc, c);
        self.preds.deinit(self.alloc);
    }

    pub fn set(self: *UpdateBuilder, assignments: []const Assignment) *UpdateBuilder {
        self.assignments.appendSlice(self.alloc, assignments) catch |e| {
            self.err = e;
        };
        return self;
    }

    pub fn where(self: *UpdateBuilder, condition: Condition) *UpdateBuilder {
        const owned = cloneCondition(self.alloc, condition) catch |e| {
            self.err = e;
            return self;
        };
        self.preds.append(self.alloc, owned) catch |e| {
            freeCondition(self.alloc, owned);
            self.err = e;
        };
        return self;
    }

    pub fn toSql(self: *UpdateBuilder, dialect: Dialect) !Rendered {
        if (self.err) |e| return e;
        if (self.assignments.items.len == 0) return error.NoValues;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.print(self.alloc, "UPDATE \"{s}\" SET ", .{self.table_name});
        for (self.assignments.items, 0..) |a, i| {
            if (i > 0) try buf.appendSlice(self.alloc, ", ");
            try buf.print(self.alloc, "\"{s}\" = ", .{a.column});
            try params.append(self.alloc, a.value);
            try dialect.writePlaceholder(&buf, self.alloc, params.items.len);
        }

        try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, false);

        return .{
            .sql = try buf.toOwnedSlice(self.alloc),
            .params = try params.toOwnedSlice(self.alloc),
        };
    }
};

pub fn update(alloc: std.mem.Allocator, tbl: anytype) UpdateBuilder {
    return .{ .alloc = alloc, .table_name = schema.nameOf(tbl) };
}

// ---- DELETE ----------------------------------------------------------------

pub const DeleteBuilder = struct {
    alloc: std.mem.Allocator,
    table_name: []const u8,
    preds: std.ArrayList(Condition) = .empty,
    err: ?anyerror = null,

    pub fn deinit(self: *DeleteBuilder) void {
        for (self.preds.items) |c| freeCondition(self.alloc, c);
        self.preds.deinit(self.alloc);
    }

    pub fn where(self: *DeleteBuilder, condition: Condition) *DeleteBuilder {
        const owned = cloneCondition(self.alloc, condition) catch |e| {
            self.err = e;
            return self;
        };
        self.preds.append(self.alloc, owned) catch |e| {
            freeCondition(self.alloc, owned);
            self.err = e;
        };
        return self;
    }

    pub fn toSql(self: *DeleteBuilder, dialect: Dialect) !Rendered {
        if (self.err) |e| return e;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.print(self.alloc, "DELETE FROM \"{s}\"", .{self.table_name});
        try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, false);

        return .{
            .sql = try buf.toOwnedSlice(self.alloc),
            .params = try params.toOwnedSlice(self.alloc),
        };
    }
};

pub fn delete(alloc: std.mem.Allocator, tbl: anytype) DeleteBuilder {
    return .{ .alloc = alloc, .table_name = schema.nameOf(tbl) };
}

// ---- tests -----------------------------------------------------------------

const test_users = schema.table("users", struct {
    id: Column = schema.integer().primaryKey().autoIncrement(),
    email: Column = schema.text().notNull().unique(),
    name: Column = schema.text(),
    age: Column = schema.integer(),
});

test "select with where, order and limit" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.pick(&.{ test_users.id, test_users.email })
        .where(gte(test_users.age, .{ .int = 18 }))
        .where(isNotNull(test_users.name))
        .orderBy(test_users.email, false)
        .limit(10)
        .offset(20)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\", \"email\" FROM \"users\" WHERE \"age\" >= ? AND \"name\" IS NOT NULL ORDER BY \"email\" LIMIT 10 OFFSET 20",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
    try std.testing.expectEqual(@as(i64, 18), r.params[0].int);
}

test "insert with returning" {
    const alloc = std.testing.allocator;
    var q = insert(alloc, test_users);
    defer q.deinit();

    var r = try q.values(&.{
        set(test_users.email, .{ .text = "a@b.co" }),
        set(test_users.name, .{ .text = "Ada" }),
    }).returning(&.{test_users.id}).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "INSERT INTO \"users\" (\"email\", \"name\") VALUES (?, ?) RETURNING \"id\"",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 2), r.params.len);
}

test "update with where" {
    const alloc = std.testing.allocator;
    var q = update(alloc, test_users);
    defer q.deinit();

    var r = try q.set(&.{set(test_users.name, .{ .text = "Grace" })})
        .where(eq(test_users.id, .{ .int = 7 }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "UPDATE \"users\" SET \"name\" = ? WHERE \"id\" = ?",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 2), r.params.len);
    try std.testing.expectEqualStrings("Grace", r.params[0].text);
    try std.testing.expectEqual(@as(i64, 7), r.params[1].int);
}

test "delete with where" {
    const alloc = std.testing.allocator;
    var q = delete(alloc, test_users);
    defer q.deinit();

    var r = try q.where(lt(test_users.age, .{ .int = 13 })).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings("DELETE FROM \"users\" WHERE \"age\" < ?", r.sql);
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
}

test "where with nested AND/OR/NOT groups" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    const adult = gte(test_users.age, .{ .int = 18 });
    // (age >= 18 AND (email LIKE '%@z.dev' OR NOT (name IS NULL)))
    var r = try q.where(and_(&.{
        adult,
        or_(&.{
            like(test_users.email, .{ .text = "%@z.dev" }),
            not_(&isNull(test_users.name)),
        }),
    })).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE " ++
            "(\"age\" >= ? AND (\"email\" LIKE ? OR NOT (\"name\" IS NULL)))",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 2), r.params.len);
    try std.testing.expectEqual(@as(i64, 18), r.params[0].int);
    try std.testing.expectEqualStrings("%@z.dev", r.params[1].text);
}

test "multiple where() calls are ANDed at the top level" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.where(gte(test_users.age, .{ .int = 18 }))
        .where(or_(&.{
            eq(test_users.name, .{ .text = "Ada" }),
            eq(test_users.name, .{ .text = "Grace" }),
        }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE \"age\" >= ? AND (\"name\" = ? OR \"name\" = ?)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 3), r.params.len);
}

test "aggregate select with group by and having" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    // SELECT "age", COUNT(*) AS "n" FROM "users" GROUP BY "age" HAVING "n" > ?
    var r = try q.pick(&.{test_users.age})
        .count("n")
        .groupBy(test_users.age)
        .having(gt(Column{ .name = "n", .sql_type = .integer }, .{ .int = 1 }))
        .orderBy(test_users.age, false)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"age\", COUNT(*) AS \"n\" FROM \"users\" " ++
            "GROUP BY \"age\" HAVING \"n\" > ? ORDER BY \"age\"",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
}

test "aggregate functions over a column" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.aggregate(.avg, test_users.age, "avg_age")
        .aggregate(.max, test_users.age, null)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT AVG(\"age\") AS \"avg_age\", MAX(\"age\") FROM \"users\"",
        r.sql,
    );
}

test "multi-row insert" {
    const alloc = std.testing.allocator;
    var q = insert(alloc, test_users);
    defer q.deinit();

    var r = try q.valuesMany(&.{
        &.{ set(test_users.email, .{ .text = "a@b.co" }), set(test_users.name, .{ .text = "Ada" }) },
        &.{ set(test_users.email, .{ .text = "g@h.co" }), set(test_users.name, .{ .text = "Grace" }) },
    }).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "INSERT INTO \"users\" (\"email\", \"name\") VALUES (?, ?), (?, ?)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 4), r.params.len);
    try std.testing.expectEqualStrings("Grace", r.params[3].text);
}

test "insert rejects mismatched row shapes" {
    const alloc = std.testing.allocator;
    var q = insert(alloc, test_users);
    defer q.deinit();

    _ = q.values(&.{ set(test_users.email, .{ .text = "a@b.co" }), set(test_users.name, .{ .text = "Ada" }) })
        .values(&.{set(test_users.email, .{ .text = "g@h.co" })});
    try std.testing.expectError(error.RowShapeMismatch, q.toSql(.sqlite));
}

const listed = schema.table("users", struct {
    id: Column = schema.text().primaryKey(),
    status: Column = schema.text(),
    age: Column = schema.integer(),
});

test "membership match binds values in order" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(inList(listed.id, &.{ .{ .text = "ada" }, .{ .text = "grace" } }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE \"id\" IN (?, ?)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 2), r.params.len);
    try std.testing.expectEqualStrings("ada", r.params[0].text);
    try std.testing.expectEqualStrings("grace", r.params[1].text);
}

test "membership match of integers is not interpolated" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.age})
        .where(inList(listed.age, &.{ .{ .int = 1 }, .{ .int = 2 } }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"age\" FROM \"users\" WHERE \"age\" IN (?, ?)",
        r.sql,
    );
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "1") == null);
    try std.testing.expectEqual(@as(i64, 1), r.params[0].int);
    try std.testing.expectEqual(@as(i64, 2), r.params[1].int);
}

test "one-value membership stays IN" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(inList(listed.id, &.{.{ .text = "ada" }}))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE \"id\" IN (?)",
        r.sql,
    );
    try std.testing.expectEqualStrings("ada", r.params[0].text);
}

test "membership match composed with a later comparison" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(and_(&.{
            inList(listed.id, &.{ .{ .text = "ada" }, .{ .text = "grace" } }),
            gte(listed.age, .{ .int = 18 }),
        }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE (\"id\" IN (?, ?) AND \"age\" >= ?)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 3), r.params.len);
    try std.testing.expectEqualStrings("ada", r.params[0].text);
    try std.testing.expectEqualStrings("grace", r.params[1].text);
    try std.testing.expectEqual(@as(i64, 18), r.params[2].int);
}

test "membership exclusion binds values in order" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(notIn(listed.status, &.{ .{ .text = "archived" }, .{ .text = "deleted" } }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE \"status\" NOT IN (?, ?)",
        r.sql,
    );
    try std.testing.expectEqualStrings("archived", r.params[0].text);
    try std.testing.expectEqualStrings("deleted", r.params[1].text);
}

test "negated membership stays inside the list" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(and_(&.{
            notIn(listed.status, &.{ .{ .text = "archived" }, .{ .text = "deleted" } }),
            gte(listed.age, .{ .int = 18 }),
        }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE (\"status\" NOT IN (?, ?) AND \"age\" >= ?)",
        r.sql,
    );
    try std.testing.expectEqualStrings("archived", r.params[0].text);
    try std.testing.expectEqual(@as(i64, 18), r.params[2].int);
}

test "empty membership list fails the render" {
    const alloc = std.testing.allocator;
    var match = select(alloc, listed);
    defer match.deinit();
    _ = match.where(inList(listed.id, &.{}));
    try std.testing.expectError(error.EmptyInList, match.toSql(.sqlite));

    var exclude = select(alloc, listed);
    defer exclude.deinit();
    _ = exclude.where(notIn(listed.status, &.{}));
    try std.testing.expectError(error.EmptyInList, exclude.toSql(.sqlite));
}

const meal_slots = schema.table("meal_slots", struct {
    day_index: Column = schema.integer(),
    plan_id: Column = schema.text(),
    recipe_id: Column = schema.text(),
});
const week_plans = schema.table("week_plans", struct {
    id: Column = schema.text().primaryKey(),
});
const recipes = schema.table("recipes", struct {
    id: Column = schema.text().primaryKey(),
    title: Column = schema.text(),
});

test "inner join qualifies columns and binds the filter" {
    const alloc = std.testing.allocator;
    var q = select(alloc, meal_slots).join(week_plans, &.{.{ week_plans.id, meal_slots.plan_id }});
    defer q.deinit();

    var r = try q.pick(&.{ meal_slots.day_index, week_plans.id })
        .where(eq(meal_slots.plan_id, .{ .text = "w1" }))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"meal_slots\".\"day_index\", \"week_plans\".\"id\" FROM \"meal_slots\" INNER JOIN \"week_plans\" ON \"week_plans\".\"id\" = \"meal_slots\".\"plan_id\" WHERE \"meal_slots\".\"plan_id\" = ?",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
    try std.testing.expectEqualStrings("w1", r.params[0].text);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "w1") == null);
}

test "left join follows an inner join" {
    const alloc = std.testing.allocator;
    var q = select(alloc, meal_slots)
        .join(week_plans, &.{.{ week_plans.id, meal_slots.plan_id }})
        .leftJoin(recipes, &.{.{ recipes.id, meal_slots.recipe_id }});
    defer q.deinit();

    var r = try q.pick(&.{ meal_slots.day_index, recipes.title }).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"meal_slots\".\"day_index\", \"recipes\".\"title\" FROM \"meal_slots\" INNER JOIN \"week_plans\" ON \"week_plans\".\"id\" = \"meal_slots\".\"plan_id\" LEFT JOIN \"recipes\" ON \"recipes\".\"id\" = \"meal_slots\".\"recipe_id\"",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 0), r.params.len);
}

test "two join equalities stay in caller order" {
    const alloc = std.testing.allocator;
    var q = select(alloc, meal_slots).join(week_plans, &.{
        .{ week_plans.id, meal_slots.plan_id },
        .{ week_plans.id, meal_slots.recipe_id },
    });
    defer q.deinit();

    var r = try q.toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"meal_slots\" INNER JOIN \"week_plans\" ON \"week_plans\".\"id\" = \"meal_slots\".\"plan_id\" AND \"week_plans\".\"id\" = \"meal_slots\".\"recipe_id\"",
        r.sql,
    );
}

test "select with no column list is a star" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings("SELECT * FROM \"users\"", r.sql);
    try std.testing.expectEqual(@as(usize, 0), r.params.len);
}

test "descending order appends DESC and a later column stays bare" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.orderBy(test_users.email, true).orderBy(test_users.age, false).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" ORDER BY \"email\" DESC, \"age\"",
        r.sql,
    );
}

test "limit and offset are independent literals" {
    const alloc = std.testing.allocator;
    var limited = select(alloc, test_users);
    defer limited.deinit();
    var limit_sql = try limited.limit(5).toSql(.sqlite);
    defer limit_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" LIMIT 5", limit_sql.sql);
    try std.testing.expect(std.mem.indexOf(u8, limit_sql.sql, "OFFSET") == null);

    var shifted = select(alloc, test_users);
    defer shifted.deinit();
    var offset_sql = try shifted.offset(3).toSql(.sqlite);
    defer offset_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" OFFSET 3", offset_sql.sql);
    try std.testing.expect(std.mem.indexOf(u8, offset_sql.sql, "LIMIT") == null);
}

test "comparisons bind real, blob, boolean, and null" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.where(and_(&.{
        ne(test_users.age, .{ .real = 1.5 }),
        lte(test_users.age, .{ .boolean = true }),
        eq(test_users.name, .nul),
        eq(test_users.email, .{ .blob = "secret-blob" }),
    })).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE (\"age\" <> ? AND \"age\" <= ? AND \"name\" = ? AND \"email\" = ?)",
        r.sql,
    );
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "1.5") == null);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "true") == null);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "secret-blob") == null);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "NULL") == null);
    try std.testing.expectEqual(@as(f64, 1.5), r.params[0].real);
    try std.testing.expect(r.params[1].boolean);
    try std.testing.expect(r.params[2] == .nul);
    try std.testing.expectEqualStrings("secret-blob", r.params[3].blob);
}

test "empty insert and an empty row fail with NoValues" {
    const alloc = std.testing.allocator;
    var empty = insert(alloc, test_users);
    defer empty.deinit();
    try std.testing.expectError(error.NoValues, empty.toSql(.sqlite));

    var blank = insert(alloc, test_users);
    defer blank.deinit();
    _ = blank.values(&.{});
    try std.testing.expectError(error.NoValues, blank.toSql(.sqlite));
}

test "insert rejects a later row whose columns are in a different order" {
    const alloc = std.testing.allocator;
    var q = insert(alloc, test_users);
    defer q.deinit();

    _ = q.values(&.{
        set(test_users.email, .{ .text = "a@b.co" }),
        set(test_users.name, .{ .text = "Ada" }),
    }).values(&.{
        set(test_users.name, .{ .text = "Grace" }),
        set(test_users.email, .{ .text = "g@h.co" }),
    });
    try std.testing.expectError(error.RowShapeMismatch, q.toSql(.sqlite));
}

test "returning lists every requested column" {
    const alloc = std.testing.allocator;
    var q = insert(alloc, test_users);
    defer q.deinit();

    var r = try q.values(&.{set(test_users.email, .{ .text = "a@b.co" })})
        .returning(&.{ test_users.id, test_users.email })
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "INSERT INTO \"users\" (\"email\") VALUES (?) RETURNING \"id\", \"email\"",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
}

test "update with no assignments fails, and no filter omits WHERE" {
    const alloc = std.testing.allocator;
    var bare = update(alloc, test_users);
    defer bare.deinit();
    try std.testing.expectError(error.NoValues, bare.toSql(.sqlite));

    var q = update(alloc, test_users);
    defer q.deinit();
    var r = try q.set(&.{set(test_users.name, .{ .text = "Grace" })}).toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings("UPDATE \"users\" SET \"name\" = ?", r.sql);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "WHERE") == null);
    try std.testing.expectEqualStrings("Grace", r.params[0].text);
}

test "delete with no filter omits WHERE" {
    const alloc = std.testing.allocator;
    var q = delete(alloc, test_users);
    defer q.deinit();

    var r = try q.toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings("DELETE FROM \"users\"", r.sql);
    try std.testing.expectEqual(@as(usize, 0), r.params.len);
}

test "sum and min aggregates, and a second group column" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.aggregate(.sum, test_users.age, "total")
        .aggregate(.min, test_users.age, null)
        .groupBy(test_users.age)
        .groupBy(test_users.name)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT SUM(\"age\") AS \"total\", MIN(\"age\") FROM \"users\" GROUP BY \"age\", \"name\"",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 0), r.params.len);
}

test "a filter on a table that is not in the statement fails" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    _ = q.where(eq(meal_slots.plan_id, .{ .text = "w1" }));
    try std.testing.expectError(error.ColumnNotInScope, q.toSql(.sqlite));
}

test "one-value exclusion stays NOT IN" {
    const alloc = std.testing.allocator;
    var q = select(alloc, listed);
    defer q.deinit();

    var r = try q.pick(&.{listed.id})
        .where(notIn(listed.status, &.{.{ .text = "archived" }}))
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT \"id\" FROM \"users\" WHERE \"status\" NOT IN (?)",
        r.sql,
    );
    try std.testing.expectEqualStrings("archived", r.params[0].text);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "<>") == null);
}

test "an empty AND group renders 1 and an empty OR group renders 0" {
    const alloc = std.testing.allocator;
    var all = select(alloc, test_users);
    defer all.deinit();
    var all_sql = try all.where(and_(&.{})).toSql(.sqlite);
    defer all_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE 1", all_sql.sql);

    var any = select(alloc, test_users);
    defer any.deinit();
    var any_sql = try any.where(or_(&.{})).toSql(.sqlite);
    defer any_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE 0", any_sql.sql);
}

test "a filter and order on the joined table stay qualified" {
    const alloc = std.testing.allocator;
    var q = select(alloc, meal_slots).join(week_plans, &.{.{ week_plans.id, meal_slots.plan_id }});
    defer q.deinit();

    var r = try q.where(eq(week_plans.id, .{ .text = "w1" }))
        .orderBy(week_plans.id, true)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT * FROM \"meal_slots\" INNER JOIN \"week_plans\" ON \"week_plans\".\"id\" = \"meal_slots\".\"plan_id\" WHERE \"week_plans\".\"id\" = ? ORDER BY \"week_plans\".\"id\" DESC",
        r.sql,
    );
    try std.testing.expectEqualStrings("w1", r.params[0].text);
    try std.testing.expect(std.mem.indexOf(u8, r.sql, "w1") == null);
}

test "writeDebug renders each bound value" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);

    const samples = [_]Value{
        .nul,
        .{ .int = 7 },
        .{ .real = 1.5 },
        .{ .text = "Ada" },
        .{ .blob = "abcd" },
        .{ .boolean = false },
    };
    for (samples, 0..) |sample, i| {
        if (i > 0) try buf.append(alloc, ' ');
        try sample.writeDebug(&buf, alloc);
    }

    try std.testing.expectEqualStrings("NULL 7 1.5 'Ada' <blob 4B> false", buf.items);
}

test "postgres numbers placeholders across where, insert and update" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q
        .where(gte(test_users.age, .{ .int = 18 }))
        .where(or_(&.{ eq(test_users.name, .{ .text = "a" }), eq(test_users.name, .{ .text = "b" }) }))
        .toSql(.postgres);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE \"age\" >= $1 AND (\"name\" = $2 OR \"name\" = $3)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 3), r.params.len);

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    var ri = try ins.values(&.{ set(test_users.email, .{ .text = "a@b.co" }), set(test_users.name, .{ .text = "A" }) }).toSql(.postgres);
    defer ri.deinit(alloc);
    try std.testing.expectEqualStrings("INSERT INTO \"users\" (\"email\", \"name\") VALUES ($1, $2)", ri.sql);

    var upd = update(alloc, test_users);
    defer upd.deinit();
    var ru = try upd.set(&.{set(test_users.name, .{ .text = "N" })}).where(eq(test_users.id, .{ .int = 7 })).toSql(.postgres);
    defer ru.deinit(alloc);
    try std.testing.expectEqualStrings("UPDATE \"users\" SET \"name\" = $1 WHERE \"id\" = $2", ru.sql);
}

test "postgres numbers membership values and renders empty groups as booleans" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q
        .where(inList(test_users.id, &.{ .{ .int = 1 }, .{ .int = 2 } }))
        .where(gte(test_users.age, .{ .int = 3 }))
        .toSql(.postgres);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE \"id\" IN ($1, $2) AND \"age\" >= $3",
        r.sql,
    );

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.postgres);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE FALSE", re.sql);
}
