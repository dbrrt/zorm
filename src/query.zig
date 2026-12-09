//! Type-safe query builder. Columns are referenced as values (`users.email`),
//! so typos are compile errors. Each builder accumulates intent and renders a
//! parameterized statement via `toSql()`: bound values become placeholders
//! collected in `params`, never interpolated into the SQL text. That pair is
//! what a driver prepares. ClickHouse writes `{pN: Type}` from the value. The
//! other dialects stay `?`, `$n`, `:n`, `@pN`, or a KQL `pN`. Function calls
//! (`call`) nest inside the statement; the caller names the function.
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

/// A column, a bound parameter, or a function call. Calls may nest. The
/// function name is an identifier the caller chooses for their dialect
/// (`lower`, `length`, `tolower`). Argument values stay parameters.
pub const Expr = union(enum) {
    column: struct { table: []const u8 = "", name: []const u8 },
    param: Value,
    call: struct { name: []const u8, args: []const Expr },
};

pub const Compare = struct {
    left: Expr,
    op: Op,
    right: ?Expr = null,
};

/// A boolean condition tree. Leaves are single `Predicate`s or a membership
/// list; `compare` is two expressions; `all`/`any` combine children with
/// AND/OR, and `not` negates one. Build leaves with the comparison helpers
/// (`eq`, `gt`, `inList`, `cmp`, ...) and compose them with `and_`/`or_`/`not_`.
/// Builders deep-copy the tree they're handed, so it's safe to build a
/// condition inline from temporaries.
pub const Condition = union(enum) {
    leaf: Predicate,
    membership: Membership,
    compare: Compare,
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

/// A column as an expression, so it can be passed to `call` or `cmp`.
pub fn columnOf(source: Column) Expr {
    return .{ .column = .{ .table = source.table, .name = source.name } };
}

/// A caller value. Rendered as a placeholder, never as a literal.
pub fn bound(value: Value) Expr {
    return .{ .param = value };
}

/// A function call. `name` must be an identifier (`lower`, not `lower(`).
/// `args` may contain columns, bound values, and further calls.
pub fn call(name: []const u8, args: []const Expr) Expr {
    return .{ .call = .{ .name = name, .args = args } };
}

/// Compare two expressions: `cmp(call("lower", &.{columnOf(users.email)}), .eq, bound(.{ .text = "a@b.co" }))`.
pub fn cmp(left: Expr, op: Op, right: Expr) Condition {
    return .{ .compare = .{ .left = left, .op = op, .right = right } };
}

/// `expr IS NULL`, or `IS NOT NULL` when `is_not` is true.
pub fn cmpNull(left: Expr, is_not: bool) Condition {
    return .{ .compare = .{ .left = left, .op = if (is_not) .is_not_null else .is_null } };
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
    column: []const u8 = "",
    descending: bool,
    expr: ?Expr = null,
};

// ---- Condition tree: copy / free / render ----------------------------------

/// Deep-copy a condition into `alloc`-owned memory. Leaf `Predicate`s (and the
/// strings they borrow) are copied by value, matching the builders' existing
/// "values are copied in" contract; only the tree's interior arrays/nodes are
/// heap-allocated. Freed by `freeCondition`.
fn cloneCondition(alloc: std.mem.Allocator, c: Condition) !Condition {
    switch (c) {
        .leaf => |p| return .{ .leaf = p },
        .compare => |cmp_| {
            const left = try cloneExpr(alloc, cmp_.left);
            errdefer freeExpr(alloc, left);
            return .{ .compare = .{
                .left = left,
                .op = cmp_.op,
                .right = if (cmp_.right) |right| try cloneExpr(alloc, right) else null,
            } };
        },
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
        .compare => |cmp_| {
            freeExpr(alloc, cmp_.left);
            if (cmp_.right) |right| freeExpr(alloc, right);
        },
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
    dialect: Dialect,
    qualify: bool,
    table: []const u8,
    column: []const u8,
) !void {
    // Cosmos property references are `alias.property` even on one container.
    const named = table.len != 0 and (qualify or dialect == .cosmos);
    if (named) {
        try dialect.writeIdent(buf, alloc, table);
        try buf.append(alloc, '.');
        try dialect.writeIdent(buf, alloc, column);
    } else {
        try dialect.writeIdent(buf, alloc, column);
    }
}

fn validFunction(name: []const u8) bool {
    if (name.len == 0) return false;
    if (!std.ascii.isAlphabetic(name[0]) and name[0] != '_') return false;
    for (name[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    }
    return true;
}

fn cloneExpr(alloc: std.mem.Allocator, expr: Expr) !Expr {
    switch (expr) {
        .column => |c| return .{ .column = c },
        .param => |v| return .{ .param = v },
        .call => |fn_| {
            const args = try alloc.alloc(Expr, fn_.args.len);
            var filled: usize = 0;
            errdefer {
                for (args[0..filled]) |arg| freeExpr(alloc, arg);
                alloc.free(args);
            }
            for (fn_.args) |arg| {
                args[filled] = try cloneExpr(alloc, arg);
                filled += 1;
            }
            return .{ .call = .{ .name = fn_.name, .args = args } };
        },
    }
}

fn freeExpr(alloc: std.mem.Allocator, expr: Expr) void {
    switch (expr) {
        .column, .param => {},
        .call => |fn_| {
            for (fn_.args) |arg| freeExpr(alloc, arg);
            alloc.free(fn_.args);
        },
    }
}

fn renderExpr(
    buf: *std.ArrayList(u8),
    params: *std.ArrayList(Value),
    alloc: std.mem.Allocator,
    dialect: Dialect,
    expr: Expr,
    qualify: bool,
) !void {
    switch (expr) {
        .column => |c| try quoteColumn(buf, alloc, dialect, qualify, c.table, c.name),
        .param => |value| {
            try params.append(alloc, value);
            try writeBound(buf, alloc, dialect, params.items.len, value);
        },
        .call => |fn_| {
            if (!validFunction(fn_.name)) return error.InvalidFunction;
            try buf.appendSlice(alloc, fn_.name);
            try buf.append(alloc, '(');
            for (fn_.args, 0..) |arg, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try renderExpr(buf, params, alloc, dialect, arg, qualify);
            }
            try buf.append(alloc, ')');
        },
    }
}

fn renderAdxExpr(
    buf: *std.ArrayList(u8),
    params: *std.ArrayList(Value),
    alloc: std.mem.Allocator,
    expr: Expr,
) !void {
    switch (expr) {
        .column => |c| try Dialect.adx.writeIdent(buf, alloc, c.name),
        .param => |value| {
            try params.append(alloc, value);
            try Dialect.adx.writePlaceholder(buf, alloc, params.items.len);
        },
        .call => |fn_| {
            if (!validFunction(fn_.name)) return error.InvalidFunction;
            try buf.appendSlice(alloc, fn_.name);
            try buf.append(alloc, '(');
            for (fn_.args, 0..) |arg, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try renderAdxExpr(buf, params, alloc, arg);
            }
            try buf.append(alloc, ')');
        },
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
            try quoteColumn(buf, alloc, dialect, qualify, p.table, p.column);
            if (p.op.takesValue()) {
                const op = if (dialect == .cosmos and p.op == .ne) "!=" else p.op.sql();
                try buf.print(alloc, " {s} ", .{op});
                try params.append(alloc, p.value);
                try writeBound(buf, alloc, dialect, params.items.len, p.value);
            } else {
                try buf.print(alloc, " {s}", .{p.op.sql()});
            }
        },
        .compare => |cmp_| {
            try renderExpr(buf, params, alloc, dialect, cmp_.left, qualify);
            if (cmp_.op.takesValue()) {
                const right = cmp_.right orelse return error.MissingValue;
                const op = if (dialect == .cosmos and cmp_.op == .ne) "!=" else cmp_.op.sql();
                try buf.print(alloc, " {s} ", .{op});
                try renderExpr(buf, params, alloc, dialect, right, qualify);
            } else {
                try buf.print(alloc, " {s}", .{cmp_.op.sql()});
            }
        },
        .membership => |m| {
            if (m.values.len == 0) return error.EmptyInList;
            try quoteColumn(buf, alloc, dialect, qualify, m.table, m.column);
            try buf.print(alloc, " {s}IN (", .{if (m.negated) "NOT " else ""});
            for (m.values, 0..) |value, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try params.append(alloc, value);
                try writeBound(buf, alloc, dialect, params.items.len, value);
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

const GroupKey = union(enum) {
    column: NamedColumn,
    expr: Expr,
};

pub const Projection = union(enum) {
    column: NamedColumn,
    aggregate: struct {
        func: AggFn,
        column: ?NamedColumn = null, // null => COUNT(*)
        alias: ?[]const u8 = null,
    },
    expr: struct {
        body: Expr,
        alias: ?[]const u8 = null,
    },

    fn render(
        self: Projection,
        buf: *std.ArrayList(u8),
        params: *std.ArrayList(Value),
        alloc: std.mem.Allocator,
        dialect: Dialect,
        qualify: bool,
    ) !void {
        switch (self) {
            .column => |c| try quoteColumn(buf, alloc, dialect, qualify, c.table, c.name),
            .expr => |e| {
                try renderExpr(buf, params, alloc, dialect, e.body, qualify);
                if (e.alias) |al| {
                    try buf.appendSlice(alloc, " AS ");
                    try dialect.writeIdent(buf, alloc, al);
                }
            },
            .aggregate => |a| {
                if (a.column) |c| {
                    try buf.print(alloc, "{s}(", .{a.func.sql()});
                    try quoteColumn(buf, alloc, dialect, qualify, c.table, c.name);
                    try buf.append(alloc, ')');
                } else {
                    try buf.print(alloc, "{s}(*)", .{a.func.sql()});
                }
                if (a.alias) |al| {
                    try buf.appendSlice(alloc, " AS ");
                    try dialect.writeIdent(buf, alloc, al);
                }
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
        groups: std.ArrayList(GroupKey) = .empty,
        havings: std.ArrayList(Condition) = .empty,
        orders: std.ArrayList(OrderBy) = .empty,
        joins: std.ArrayList(JoinAttachment) = .empty,
        limit_val: ?i64 = null,
        offset_val: ?i64 = null,
        err: ?anyerror = null,

        pub fn deinit(self: *Self) void {
            for (self.projections.items) |p| if (p == .expr) freeExpr(self.alloc, p.expr.body);
            self.projections.deinit(self.alloc);
            for (self.preds.items) |c| freeCondition(self.alloc, c);
            self.preds.deinit(self.alloc);
            for (self.groups.items) |g| if (g == .expr) freeExpr(self.alloc, g.expr);
            self.groups.deinit(self.alloc);
            for (self.havings.items) |c| freeCondition(self.alloc, c);
            self.havings.deinit(self.alloc);
            for (self.orders.items) |o| if (o.expr) |e| freeExpr(self.alloc, e);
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

        /// Project an expression, optionally aliased: `pickExpr(call("lower", &.{columnOf(users.email)}), "email")`.
        pub fn pickExpr(self: *Self, expr: Expr, alias: ?[]const u8) *Self {
            if (!exprInScope(tables, expr)) {
                self.err = error.ColumnNotInScope;
                return self;
            }
            const owned = cloneExpr(self.alloc, expr) catch |e| {
                self.err = e;
                return self;
            };
            self.projections.append(self.alloc, .{ .expr = .{ .body = owned, .alias = alias } }) catch |e| {
                freeExpr(self.alloc, owned);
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
            self.groups.append(self.alloc, .{ .column = .{ .table = col.table, .name = col.name } }) catch |e| {
                self.err = e;
            };
            return self;
        }

        /// Group by an expression, such as `call("lower", &.{columnOf(users.email)})`.
        pub fn groupByExpr(self: *Self, expr: Expr) *Self {
            if (!exprInScope(tables, expr)) {
                self.err = error.ColumnNotInScope;
                return self;
            }
            const owned = cloneExpr(self.alloc, expr) catch |e| {
                self.err = e;
                return self;
            };
            self.groups.append(self.alloc, .{ .expr = owned }) catch |e| {
                freeExpr(self.alloc, owned);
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

        /// Order by an expression. Ascending omits ASC. `true` writes DESC.
        pub fn orderByExpr(self: *Self, expr: Expr, descending: bool) *Self {
            if (!exprInScope(tables, expr)) {
                self.err = error.ColumnNotInScope;
                return self;
            }
            const owned = cloneExpr(self.alloc, expr) catch |e| {
                self.err = e;
                return self;
            };
            self.orders.append(self.alloc, .{ .descending = descending, .expr = owned }) catch |e| {
                freeExpr(self.alloc, owned);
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
            if (dialect == .adx) return self.toKql();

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
                    try p.render(&buf, &params, self.alloc, dialect, qualify);
                }
            }
            try buf.appendSlice(self.alloc, " FROM ");
            try dialect.writeIdent(&buf, self.alloc, self.from);
            if (dialect == .cosmos) {
                try buf.appendSlice(self.alloc, " AS ");
                try dialect.writeIdent(&buf, self.alloc, self.from);
            }

            for (self.joins.items) |joined| {
                try buf.print(self.alloc, " {s} JOIN ", .{
                    if (joined.kind == .inner) "INNER" else "LEFT",
                });
                try dialect.writeIdent(&buf, self.alloc, joined.table);
                if (dialect == .cosmos) {
                    try buf.appendSlice(self.alloc, " AS ");
                    try dialect.writeIdent(&buf, self.alloc, joined.table);
                }
                try buf.appendSlice(self.alloc, " ON ");
                for (joined.pairs, 0..) |pair, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, " AND ");
                    try quoteColumn(&buf, self.alloc, dialect, true, pair.left_table, pair.left_column);
                    try buf.appendSlice(self.alloc, " = ");
                    try quoteColumn(&buf, self.alloc, dialect, true, pair.right_table, pair.right_column);
                }
            }

            try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, qualify);

            if (self.groups.items.len > 0) {
                try buf.appendSlice(self.alloc, " GROUP BY ");
                for (self.groups.items, 0..) |g, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    switch (g) {
                        .column => |c| try quoteColumn(&buf, self.alloc, dialect, qualify, c.table, c.name),
                        .expr => |e| try renderExpr(&buf, &params, self.alloc, dialect, e, qualify),
                    }
                }
            }

            try renderClause(&buf, &params, self.alloc, dialect, "HAVING", self.havings.items, qualify);

            if (self.orders.items.len > 0) {
                try buf.appendSlice(self.alloc, " ORDER BY ");
                for (self.orders.items, 0..) |o, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    if (o.expr) |e| {
                        try renderExpr(&buf, &params, self.alloc, dialect, e, qualify);
                    } else {
                        try quoteColumn(&buf, self.alloc, dialect, qualify, o.table, o.column);
                    }
                    if (o.descending) try buf.appendSlice(self.alloc, " DESC");
                }
            }

            // Limit and offset are integers, safe to inline as literals.
            try writeRowLimit(&buf, self.alloc, dialect, self.limit_val, self.offset_val);

            const sql = try buf.toOwnedSlice(self.alloc);
            errdefer self.alloc.free(sql);
            return .{
                .sql = sql,
                .params = try params.toOwnedSlice(self.alloc),
            };
        }

        /// Azure Data Explorer. Joins, grouping, and aggregates are not
        /// written: those KQL forms are a different statement.
        fn toKql(self: *Self) !Rendered {
            if (self.joins.items.len != 0 or self.groups.items.len != 0 or self.havings.items.len != 0) {
                return error.StatementUnsupported;
            }

            var body: std.ArrayList(u8) = .empty;
            defer body.deinit(self.alloc);
            var params: std.ArrayList(Value) = .empty;
            errdefer params.deinit(self.alloc);

            if (self.preds.items.len > 0) {
                try body.appendSlice(self.alloc, " | where ");
                for (self.preds.items, 0..) |c, i| {
                    if (i > 0) try body.appendSlice(self.alloc, " and ");
                    try renderAdxCondition(&body, &params, self.alloc, c);
                }
            }
            if (self.orders.items.len > 0) {
                try body.appendSlice(self.alloc, " | order by ");
                for (self.orders.items, 0..) |o, i| {
                    if (i > 0) try body.appendSlice(self.alloc, ", ");
                    if (o.expr) |e| {
                        try renderAdxExpr(&body, &params, self.alloc, e);
                    } else {
                        try Dialect.adx.writeIdent(&body, self.alloc, o.column);
                    }
                    if (o.descending) try body.appendSlice(self.alloc, " desc");
                }
            }
            if (self.offset_val) |n| {
                try body.print(self.alloc, " | serialize rn = row_number() | where rn > {d}", .{n});
            }
            if (self.limit_val) |n| try body.print(self.alloc, " | take {d}", .{n});
            if (self.projections.items.len > 0) {
                try body.appendSlice(self.alloc, " | project ");
                for (self.projections.items, 0..) |p, i| {
                    if (i > 0) try body.appendSlice(self.alloc, ", ");
                    switch (p) {
                        .column => |c| try Dialect.adx.writeIdent(&body, self.alloc, c.name),
                        .aggregate => return error.StatementUnsupported,
                        .expr => |e| {
                            if (e.alias) |al| {
                                try Dialect.adx.writeIdent(&body, self.alloc, al);
                                try body.appendSlice(self.alloc, " = ");
                            }
                            try renderAdxExpr(&body, &params, self.alloc, e.body);
                        },
                    }
                }
            }

            var buf: std.ArrayList(u8) = .empty;
            errdefer buf.deinit(self.alloc);
            if (params.items.len > 0) {
                try buf.appendSlice(self.alloc, "declare query_parameters(");
                for (params.items, 0..) |value, i| {
                    if (i > 0) try buf.appendSlice(self.alloc, ", ");
                    try buf.print(self.alloc, "p{d}:{s}", .{ i + 1, adxParamType(value) });
                }
                try buf.appendSlice(self.alloc, ");\n");
            }
            try Dialect.adx.writeIdent(&buf, self.alloc, self.from);
            try buf.appendSlice(self.alloc, body.items);

            const sql = try buf.toOwnedSlice(self.alloc);
            errdefer self.alloc.free(sql);
            return .{
                .sql = sql,
                .params = try params.toOwnedSlice(self.alloc),
            };
        }
    };
}

fn adxParamType(value: Value) []const u8 {
    return switch (value) {
        .int => "long",
        .real => "real",
        .text => "string",
        .boolean => "bool",
        .blob, .nul => "dynamic",
    };
}

fn renderAdxCondition(
    buf: *std.ArrayList(u8),
    params: *std.ArrayList(Value),
    alloc: std.mem.Allocator,
    c: Condition,
) !void {
    switch (c) {
        .compare => |cmp_| {
            if (cmp_.op == .is_null or cmp_.op == .is_not_null) {
                try buf.appendSlice(alloc, if (cmp_.op == .is_null) "isnull(" else "isnotnull(");
                try renderAdxExpr(buf, params, alloc, cmp_.left);
                try buf.append(alloc, ')');
                return;
            }
            try renderAdxExpr(buf, params, alloc, cmp_.left);
            const op: []const u8 = switch (cmp_.op) {
                .eq => "==",
                .ne => "!=",
                .lt => "<",
                .lte => "<=",
                .gt => ">",
                .gte => ">=",
                else => "matches regex",
            };
            try buf.print(alloc, " {s} ", .{op});
            try renderAdxExpr(buf, params, alloc, cmp_.right orelse return error.MissingValue);
        },
        .leaf => |p| {
            if (p.op == .is_null or p.op == .is_not_null) {
                try buf.appendSlice(alloc, if (p.op == .is_null) "isnull(" else "isnotnull(");
                try Dialect.adx.writeIdent(buf, alloc, p.column);
                try buf.append(alloc, ')');
                return;
            }
            try Dialect.adx.writeIdent(buf, alloc, p.column);
            const op: []const u8 = switch (p.op) {
                .eq => "==",
                .ne => "!=",
                .lt => "<",
                .lte => "<=",
                .gt => ">",
                .gte => ">=",
                else => "matches regex",
            };
            try buf.print(alloc, " {s} ", .{op});
            try params.append(alloc, p.value);
            try Dialect.adx.writePlaceholder(buf, alloc, params.items.len);
        },
        .membership => |m| {
            if (m.values.len == 0) return error.EmptyInList;
            try Dialect.adx.writeIdent(buf, alloc, m.column);
            try buf.appendSlice(alloc, if (m.negated) " !in (" else " in (");
            for (m.values, 0..) |value, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try params.append(alloc, value);
                try Dialect.adx.writePlaceholder(buf, alloc, params.items.len);
            }
            try buf.append(alloc, ')');
        },
        .all, .any => |kids| {
            if (kids.len == 0) {
                try buf.appendSlice(alloc, Dialect.adx.constant(c == .all));
                return;
            }
            const joiner = if (c == .all) " and " else " or ";
            try buf.append(alloc, '(');
            for (kids, 0..) |k, i| {
                if (i > 0) try buf.appendSlice(alloc, joiner);
                try renderAdxCondition(buf, params, alloc, k);
            }
            try buf.append(alloc, ')');
        },
        .not => |child| {
            try buf.appendSlice(alloc, "not (");
            try renderAdxCondition(buf, params, alloc, child.*);
            try buf.append(alloc, ')');
        },
    }
}

fn clickHouseParamType(value: Value) []const u8 {
    return switch (value) {
        .int => "Int64",
        .real => "Float64",
        .text, .blob => "String",
        .boolean => "Bool",
        .nul => "Nullable(String)",
    };
}

/// ClickHouse parameters are `{pN: Type}` from the bound value. The other
/// dialects stay on `Dialect.writePlaceholder`, which only has the index.
fn writeBound(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, index: usize, value: Value) !void {
    if (dialect == .clickhouse) {
        try buf.print(alloc, "{{p{d}: {s}}}", .{ index, clickHouseParamType(value) });
        return;
    }
    try dialect.writePlaceholder(buf, alloc, index);
}

fn writeRowLimit(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, limit_val: ?i64, offset_val: ?i64) !void {
    switch (dialect) {
        // Oracle has no LIMIT. The row-limiting clause is OFFSET, then FETCH.
        .oracle => {
            if (offset_val) |n| try buf.print(alloc, " OFFSET {d} ROWS", .{n});
            if (limit_val) |n| try buf.print(alloc, " FETCH NEXT {d} ROWS ONLY", .{n});
        },
        // Db2 requires a fetch immediately after OFFSET. Offset alone fetches
        // through the largest BIGINT.
        .db2 => {
            if (offset_val) |n| {
                try buf.print(alloc, " OFFSET {d} ROWS FETCH NEXT {d} ROWS ONLY", .{ n, limit_val orelse std.math.maxInt(i64) });
            } else if (limit_val) |n| {
                try buf.print(alloc, " FETCH FIRST {d} ROWS ONLY", .{n});
            }
        },
        .sqlite, .postgres, .mysql, .mariadb, .clickhouse, .bigquery => {
            if (limit_val) |n| try buf.print(alloc, " LIMIT {d}", .{n});
            if (offset_val) |n| try buf.print(alloc, " OFFSET {d}", .{n});
        },
        // OFFSET and LIMIT are one clause. A limit alone starts at 0.
        // An offset alone has no defined LIMIT, so it is refused.
        .cosmos => {
            if (offset_val != null and limit_val == null) return error.LimitRequired;
            if (limit_val) |n| try buf.print(alloc, " OFFSET {d} LIMIT {d}", .{ offset_val orelse 0, n });
        },
        .adx => {},
    }
}

fn conditionInScope(comptime tables: anytype, c: Condition) bool {
    switch (c) {
        .leaf => |p| return p.table.len == 0 or tableAllowed(tables, p.table),
        .compare => |cmp_| {
            if (!exprInScope(tables, cmp_.left)) return false;
            if (cmp_.right) |right| return exprInScope(tables, right);
            return true;
        },
        .membership => |m| return m.table.len == 0 or tableAllowed(tables, m.table),
        .all, .any => |kids| {
            for (kids) |k| if (!conditionInScope(tables, k)) return false;
            return true;
        },
        .not => |child| return conditionInScope(tables, child.*),
    }
}

fn exprInScope(comptime tables: anytype, expr: Expr) bool {
    switch (expr) {
        .column => |c| return c.table.len == 0 or tableAllowed(tables, c.table),
        .param => return true,
        .call => |fn_| {
            for (fn_.args) |arg| if (!exprInScope(tables, arg)) return false;
            return true;
        },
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
        if (dialect == .cosmos or dialect == .adx) return error.StatementUnsupported;
        if (self.rows.items.len == 0) return error.NoValues;

        const columns = self.rows.items[0];
        if (columns.len == 0) return error.NoValues;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.appendSlice(self.alloc, "INSERT INTO ");
        try dialect.writeIdent(&buf, self.alloc, self.table_name);
        try buf.appendSlice(self.alloc, " (");
        for (columns, 0..) |a, i| {
            if (i > 0) try buf.appendSlice(self.alloc, ", ");
            try dialect.writeIdent(&buf, self.alloc, a.column);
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
                try writeBound(&buf, self.alloc, dialect, params.items.len, a.value);
            }
            try buf.append(self.alloc, ')');
        }

        if (self.returning_cols.items.len > 0) {
            if (!dialect.supportsReturning()) return error.ReturningUnsupported;
            try buf.appendSlice(self.alloc, " RETURNING ");
            for (self.returning_cols.items, 0..) |c, i| {
                if (i > 0) try buf.appendSlice(self.alloc, ", ");
                try dialect.writeIdent(&buf, self.alloc, c);
            }
        }

        const sql = try buf.toOwnedSlice(self.alloc);
        errdefer self.alloc.free(sql);
        return .{
            .sql = sql,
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
        if (dialect == .cosmos or dialect == .adx) return error.StatementUnsupported;
        if (self.assignments.items.len == 0) return error.NoValues;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.appendSlice(self.alloc, "UPDATE ");
        try dialect.writeIdent(&buf, self.alloc, self.table_name);
        try buf.appendSlice(self.alloc, " SET ");
        for (self.assignments.items, 0..) |a, i| {
            if (i > 0) try buf.appendSlice(self.alloc, ", ");
            try dialect.writeIdent(&buf, self.alloc, a.column);
            try buf.appendSlice(self.alloc, " = ");
            try params.append(self.alloc, a.value);
            try writeBound(&buf, self.alloc, dialect, params.items.len, a.value);
        }

        try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, false);

        const sql = try buf.toOwnedSlice(self.alloc);
        errdefer self.alloc.free(sql);
        return .{
            .sql = sql,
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
        if (dialect == .cosmos or dialect == .adx) return error.StatementUnsupported;

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.alloc);
        var params: std.ArrayList(Value) = .empty;
        errdefer params.deinit(self.alloc);

        try buf.appendSlice(self.alloc, "DELETE FROM ");
        try dialect.writeIdent(&buf, self.alloc, self.table_name);
        try renderClause(&buf, &params, self.alloc, dialect, "WHERE", self.preds.items, false);

        const sql = try buf.toOwnedSlice(self.alloc);
        errdefer self.alloc.free(sql);
        return .{
            .sql = sql,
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

const test_posts = schema.table("posts", struct {
    id: Column = schema.integer().primaryKey(),
    author_id: Column = schema.integer(),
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

test "function calls stay parameterized in select, filter, group, and order" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    const email = columnOf(test_users.email);
    const name = columnOf(test_users.name);
    const lowered = call("lower", &.{ call("trim", &.{email}) });
    var r = try q.pickExpr(lowered, "email")
        .where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" })))
        .groupByExpr(lowered)
        .orderByExpr(call("length", &.{name}), true)
        .toSql(.sqlite);
    defer r.deinit(alloc);

    try std.testing.expectEqualStrings(
        "SELECT lower(trim(\"email\")) AS \"email\" FROM \"users\" " ++
            "WHERE lower(trim(\"email\")) = ? " ++
            "GROUP BY lower(trim(\"email\")) " ++
            "ORDER BY length(\"name\") DESC",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);
    try std.testing.expectEqualStrings("a@b.co", r.params[0].text);

    var pg = select(alloc, test_users);
    defer pg.deinit();
    var pg_sql = try pg.where(cmp(call("lower", &.{email}), .eq, bound(.{ .text = "a@b.co" }))).toSql(.postgres);
    defer pg_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE lower(\"email\") = $1", pg_sql.sql);

    var ch = select(alloc, test_users);
    defer ch.deinit();
    var ch_sql = try ch.where(cmp(call("lower", &.{email}), .eq, bound(.{ .text = "a@b.co" }))).toSql(.clickhouse);
    defer ch_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE lower(`email`) = {p1: String}", ch_sql.sql);

    var cosmos_q = select(alloc, test_users);
    defer cosmos_q.deinit();
    var cosmos_sql = try cosmos_q.where(cmp(call("lower", &.{email}), .ne, bound(.{ .text = "a@b.co" }))).toSql(.cosmos);
    defer cosmos_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM users AS users WHERE lower(users.email) != @p1",
        cosmos_sql.sql,
    );

    var adx_q = select(alloc, test_users);
    defer adx_q.deinit();
    var adx_sql = try adx_q.pickExpr(call("tolower", &.{email}), "email")
        .where(cmp(call("tolower", &.{email}), .eq, bound(.{ .text = "a@b.co" })))
        .orderByExpr(call("strlen", &.{email}), true)
        .toSql(.adx);
    defer adx_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "declare query_parameters(p1:string);\n" ++
            "users | where tolower(email) == p1 | order by strlen(email) desc | project email = tolower(email)",
        adx_sql.sql,
    );

    var mysql_q = select(alloc, test_users);
    defer mysql_q.deinit();
    var mysql_sql = try mysql_q.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.mysql);
    defer mysql_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT lower(trim(`email`)) AS `email` FROM `users` WHERE lower(trim(`email`)) = ? GROUP BY lower(trim(`email`)) ORDER BY length(`name`) DESC",
        mysql_sql.sql,
    );

    var oracle_q = select(alloc, test_users);
    defer oracle_q.deinit();
    var oracle_sql = try oracle_q.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.oracle);
    defer oracle_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT lower(trim(\"email\")) AS \"email\" FROM \"users\" WHERE lower(trim(\"email\")) = :1 GROUP BY lower(trim(\"email\")) ORDER BY length(\"name\") DESC",
        oracle_sql.sql,
    );

    var db2_q = select(alloc, test_users);
    defer db2_q.deinit();
    var db2_sql = try db2_q.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.db2);
    defer db2_sql.deinit(alloc);
    try std.testing.expectEqualStrings(r.sql, db2_sql.sql);

    var click_full = select(alloc, test_users);
    defer click_full.deinit();
    var click_full_sql = try click_full.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.clickhouse);
    defer click_full_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT lower(trim(`email`)) AS `email` FROM `users` WHERE lower(trim(`email`)) = {p1: String} GROUP BY lower(trim(`email`)) ORDER BY length(`name`) DESC",
        click_full_sql.sql,
    );

    var bq = select(alloc, test_users);
    defer bq.deinit();
    var bq_sql = try bq.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.bigquery);
    defer bq_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT lower(trim(`email`)) AS `email` FROM `users` WHERE lower(trim(`email`)) = @p1 GROUP BY lower(trim(`email`)) ORDER BY length(`name`) DESC",
        bq_sql.sql,
    );

    var cosmos_full = select(alloc, test_users);
    defer cosmos_full.deinit();
    var cosmos_full_sql = try cosmos_full.pickExpr(lowered, "email").where(cmp(lowered, .eq, bound(.{ .text = "a@b.co" }))).groupByExpr(lowered).orderByExpr(call("length", &.{name}), true).toSql(.cosmos);
    defer cosmos_full_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT lower(trim(users.email)) AS email FROM users AS users WHERE lower(trim(users.email)) = @p1 GROUP BY lower(trim(users.email)) ORDER BY length(users.name) DESC",
        cosmos_full_sql.sql,
    );

    var bad = select(alloc, test_users);
    defer bad.deinit();
    try std.testing.expectError(error.InvalidFunction, bad.where(cmp(call("lower(", &.{email}), .eq, bound(.{ .text = "a" }))).toSql(.sqlite));

    var scope = select(alloc, test_users);
    defer scope.deinit();
    try std.testing.expectError(error.ColumnNotInScope, scope.where(cmp(columnOf(test_posts.id), .eq, bound(.{ .int = 1 }))).toSql(.sqlite));

    var grouped = select(alloc, test_users);
    defer grouped.deinit();
    try std.testing.expectError(error.StatementUnsupported, grouped.groupByExpr(lowered).toSql(.adx));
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

test "mysql and mariadb quote identifiers with backticks and bind with question marks" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).toSql(.mysql);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE `email` = ?", r.sql);

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    var ri = try ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })})
        .returning(&.{test_users.id})
        .toSql(.mariadb);
    defer ri.deinit(alloc);
    try std.testing.expectEqualStrings("INSERT INTO `users` (`email`) VALUES (?) RETURNING `id`", ri.sql);

    var denied = insert(alloc, test_users);
    defer denied.deinit();
    _ = denied.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    try std.testing.expectError(error.ReturningUnsupported, denied.toSql(.mysql));

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.mysql);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE FALSE", re.sql);
}

test "comparisons render their operators and bind only the values" {
    const alloc = std.testing.allocator;
    var q = select(alloc, test_users);
    defer q.deinit();

    var r = try q.where(and_(&.{
        like(test_users.email, .{ .text = "%@b.co" }),
        lt(test_users.age, .{ .int = 10 }),
        gt(test_users.age, .{ .int = 1 }),
        lte(test_users.age, .{ .int = 9 }),
        ne(test_users.name, .{ .text = "Ada" }),
        isNull(test_users.name),
        isNotNull(test_users.email),
    })).toSql(.sqlite);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE (\"email\" LIKE ? AND \"age\" < ? AND \"age\" > ? AND \"age\" <= ? AND \"name\" <> ? AND \"name\" IS NULL AND \"email\" IS NOT NULL)",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 5), r.params.len);
}

test "oracle update and delete number placeholders" {
    const alloc = std.testing.allocator;

    var upd = update(alloc, test_users);
    defer upd.deinit();
    var ru = try upd.set(&.{set(test_users.name, .{ .text = "N" })}).where(eq(test_users.id, .{ .int = 7 })).toSql(.oracle);
    defer ru.deinit(alloc);
    try std.testing.expectEqualStrings("UPDATE \"users\" SET \"name\" = :1 WHERE \"id\" = :2", ru.sql);

    var del = delete(alloc, test_users);
    defer del.deinit();
    var rd = try del.where(eq(test_users.email, .{ .text = "a@b.co" })).toSql(.oracle);
    defer rd.deinit(alloc);
    try std.testing.expectEqualStrings("DELETE FROM \"users\" WHERE \"email\" = :1", rd.sql);

    var shifted = select(alloc, test_users);
    defer shifted.deinit();
    var offset_sql = try shifted.offset(3).toSql(.oracle);
    defer offset_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" OFFSET 3 ROWS", offset_sql.sql);
}

test "oracle binds with colon numbers and limits with FETCH" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).limit(5).offset(3).toSql(.oracle);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE \"email\" = :1 OFFSET 3 ROWS FETCH NEXT 5 ROWS ONLY",
        r.sql,
    );

    var limited = select(alloc, test_users);
    defer limited.deinit();
    var limit_sql = try limited.limit(5).toSql(.oracle);
    defer limit_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" FETCH NEXT 5 ROWS ONLY", limit_sql.sql);

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    try std.testing.expectError(error.ReturningUnsupported, ins.toSql(.oracle));

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.oracle);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE FALSE", re.sql);
}

test "clickhouse binds typed parameters and limits with LIMIT OFFSET" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(and_(&.{
        eq(test_users.email, .{ .text = "a@b.co" }),
        eq(test_users.age, .{ .int = 3 }),
        eq(test_users.age, .{ .real = 1.5 }),
        eq(test_users.name, .{ .boolean = true }),
        eq(test_users.email, .{ .blob = "ab" }),
        eq(test_users.name, .nul),
    })).limit(5).offset(3).toSql(.clickhouse);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM `users` WHERE (`email` = {p1: String} AND `age` = {p2: Int64} AND `age` = {p3: Float64} AND `name` = {p4: Bool} AND `email` = {p5: String} AND `name` = {p6: Nullable(String)}) LIMIT 5 OFFSET 3",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 6), r.params.len);

    var members = select(alloc, test_users);
    defer members.deinit();
    var rl = try members.where(inList(test_users.id, &.{ .{ .int = 1 }, .{ .int = 2 } })).toSql(.clickhouse);
    defer rl.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE `id` IN ({p1: Int64}, {p2: Int64})", rl.sql);

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    try std.testing.expectError(error.ReturningUnsupported, ins.toSql(.clickhouse));

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.clickhouse);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE false", re.sql);
}

test "db2 binds with question marks and limits with FETCH" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).limit(5).offset(3).toSql(.db2);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" WHERE \"email\" = ? OFFSET 3 ROWS FETCH NEXT 5 ROWS ONLY",
        r.sql,
    );

    var limited = select(alloc, test_users);
    defer limited.deinit();
    var limit_sql = try limited.limit(5).toSql(.db2);
    defer limit_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" FETCH FIRST 5 ROWS ONLY", limit_sql.sql);

    var shifted = select(alloc, test_users);
    defer shifted.deinit();
    var offset_sql = try shifted.offset(3).toSql(.db2);
    defer offset_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM \"users\" OFFSET 3 ROWS FETCH NEXT 9223372036854775807 ROWS ONLY",
        offset_sql.sql,
    );

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    try std.testing.expectError(error.ReturningUnsupported, ins.toSql(.db2));

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.db2);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM \"users\" WHERE FALSE", re.sql);
}

test "bigquery binds named parameters and limits with LIMIT" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).limit(5).offset(3).toSql(.bigquery);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM `users` WHERE `email` = @p1 LIMIT 5 OFFSET 3",
        r.sql,
    );

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    try std.testing.expectError(error.ReturningUnsupported, ins.toSql(.bigquery));

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.bigquery);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM `users` WHERE FALSE", re.sql);
}

test "cosmos qualifies properties, pairs offset with limit, and refuses DML" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).limit(5).offset(3).toSql(.cosmos);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM users AS users WHERE users.email = @p1 OFFSET 3 LIMIT 5",
        r.sql,
    );

    var limited = select(alloc, test_users);
    defer limited.deinit();
    var limit_sql = try limited.limit(5).toSql(.cosmos);
    defer limit_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM users AS users OFFSET 0 LIMIT 5", limit_sql.sql);

    var shifted = select(alloc, test_users);
    defer shifted.deinit();
    try std.testing.expectError(error.LimitRequired, shifted.offset(3).toSql(.cosmos));

    var differed = select(alloc, test_users);
    defer differed.deinit();
    var ne_sql = try differed.where(ne(test_users.name, .{ .text = "a" })).toSql(.cosmos);
    defer ne_sql.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM users AS users WHERE users.name != @p1", ne_sql.sql);

    var joined = select(alloc, test_posts).join(test_users, &.{.{ test_users.id, test_posts.author_id }});
    defer joined.deinit();
    var joined_sql = try joined.toSql(.cosmos);
    defer joined_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "SELECT * FROM posts AS posts INNER JOIN users AS users ON users.id = posts.author_id",
        joined_sql.sql,
    );

    var empty = select(alloc, test_users);
    defer empty.deinit();
    var re = try empty.where(or_(&.{})).toSql(.cosmos);
    defer re.deinit(alloc);
    try std.testing.expectEqualStrings("SELECT * FROM users AS users WHERE false", re.sql);

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })});
    try std.testing.expectError(error.StatementUnsupported, ins.toSql(.cosmos));
}

test "adx renders KQL with a parameter declaration" {
    const alloc = std.testing.allocator;

    var q = select(alloc, test_users);
    defer q.deinit();
    var r = try q.where(eq(test_users.email, .{ .text = "a@b.co" })).limit(5).offset(3).toSql(.adx);
    defer r.deinit(alloc);
    try std.testing.expectEqualStrings(
        "declare query_parameters(p1:string);\nusers | where email == p1 | serialize rn = row_number() | where rn > 3 | take 5",
        r.sql,
    );
    try std.testing.expectEqual(@as(usize, 1), r.params.len);

    var plain = select(alloc, test_users);
    defer plain.deinit();
    var bare = try plain.toSql(.adx);
    defer bare.deinit(alloc);
    try std.testing.expectEqualStrings("users", bare.sql);

    var filtered = select(alloc, test_users);
    defer filtered.deinit();
    var pred = try filtered.where(and_(&.{
        isNull(test_users.name),
        like(test_users.email, .{ .text = "a.*" }),
    })).toSql(.adx);
    defer pred.deinit(alloc);
    try std.testing.expectEqualStrings(
        "declare query_parameters(p1:string);\nusers | where (isnull(name) and email matches regex p1)",
        pred.sql,
    );

    var membership = select(alloc, test_users);
    defer membership.deinit();
    var listed_sql = try membership.where(notIn(test_users.age, &.{ .{ .int = 1 }, .{ .int = 2 } })).toSql(.adx);
    defer listed_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "declare query_parameters(p1:long, p2:long);\nusers | where age !in (p1, p2)",
        listed_sql.sql,
    );

    var joined = select(alloc, test_posts).join(test_users, &.{.{ test_users.id, test_posts.author_id }});
    defer joined.deinit();
    try std.testing.expectError(error.StatementUnsupported, joined.toSql(.adx));

    var ins = insert(alloc, test_users);
    defer ins.deinit();
    _ = ins.values(&.{set(test_users.email, .{ .text = "a@b.co" })});
    try std.testing.expectError(error.StatementUnsupported, ins.toSql(.adx));

    var ordered = select(alloc, test_users);
    defer ordered.deinit();
    var ordered_sql = try ordered.pick(&.{test_users.email}).orderBy(test_users.email, true).toSql(.adx);
    defer ordered_sql.deinit(alloc);
    try std.testing.expectEqualStrings("users | order by email desc | project email", ordered_sql.sql);

    var absent = select(alloc, test_users);
    defer absent.deinit();
    var absent_sql = try absent.where(cmpNull(columnOf(test_users.email), false)).toSql(.adx);
    defer absent_sql.deinit(alloc);
    try std.testing.expectEqualStrings("users | where isnull(email)", absent_sql.sql);

    var present = select(alloc, test_users);
    defer present.deinit();
    var present_sql = try present.where(cmpNull(columnOf(test_users.name), true)).toSql(.adx);
    defer present_sql.deinit(alloc);
    try std.testing.expectEqualStrings("users | where isnotnull(name)", present_sql.sql);

    var negated = eq(test_users.email, .{ .text = "a@b.co" });
    var inverted = select(alloc, test_users);
    defer inverted.deinit();
    var inverted_sql = try inverted.where(not_(&negated)).toSql(.adx);
    defer inverted_sql.deinit(alloc);
    try std.testing.expectEqualStrings(
        "declare query_parameters(p1:string);\nusers | where not (email == p1)",
        inverted_sql.sql,
    );

    var empty_and = select(alloc, test_users);
    defer empty_and.deinit();
    var and_sql = try empty_and.where(and_(&.{})).toSql(.adx);
    defer and_sql.deinit(alloc);
    try std.testing.expectEqualStrings("users | where true", and_sql.sql);

    var empty_or = select(alloc, test_users);
    defer empty_or.deinit();
    var or_sql = try empty_or.where(or_(&.{})).toSql(.adx);
    defer or_sql.deinit(alloc);
    try std.testing.expectEqualStrings("users | where false", or_sql.sql);

    var empty_list = select(alloc, test_users);
    defer empty_list.deinit();
    try std.testing.expectError(error.EmptyInList, empty_list.where(inList(test_users.age, &.{})).toSql(.adx));

    var counted = select(alloc, test_users);
    defer counted.deinit();
    try std.testing.expectError(error.StatementUnsupported, counted.count(null).toSql(.adx));
}

test "an expression or filter on a table outside the statement fails" {
    const alloc = std.testing.allocator;
    const other = columnOf(test_posts.id);

    var projected = select(alloc, test_users);
    defer projected.deinit();
    try std.testing.expectError(error.ColumnNotInScope, projected.pickExpr(other, null).toSql(.sqlite));

    var grouped = select(alloc, test_users);
    defer grouped.deinit();
    try std.testing.expectError(error.ColumnNotInScope, grouped.groupByExpr(other).toSql(.sqlite));

    var ordered = select(alloc, test_users);
    defer ordered.deinit();
    try std.testing.expectError(error.ColumnNotInScope, ordered.orderByExpr(other, false).toSql(.sqlite));

    var filtered = select(alloc, test_users);
    defer filtered.deinit();
    try std.testing.expectError(error.ColumnNotInScope, filtered.having(eq(test_posts.id, .{ .int = 1 })).toSql(.sqlite));
}

fn selectAlloc(alloc: std.mem.Allocator) !void {
    var q = select(alloc, test_users);
    defer q.deinit();
    const email = columnOf(test_users.email);
    const nested = call("f", &.{ email, call("g", &.{email}) });
    const ids = [_]Value{.{ .int = 1 }};
    const ages = [_]Value{.{ .int = 2 }};
    const names = [_]Value{.{ .int = 3 }};
    const having_ages = [_]Value{.{ .int = 4 }};
    const listed_ids = inList(test_users.id, &ids);
    const listed_ages = inList(test_users.age, &ages);
    const excluded = inList(test_users.name, &names);
    _ = q.pick(&.{test_users.email})
        .count(null)
        .aggregate(.sum, test_users.age, "years")
        .pickExpr(nested, "email")
        .where(cmp(email, .eq, call("lower", &.{ email, call("trim", &.{email}) })))
        .where(and_(&.{ listed_ids, listed_ages }))
        .where(not_(&excluded))
        .groupBy(test_users.email)
        .groupByExpr(nested)
        .having(inList(test_users.age, &having_ages))
        .orderBy(test_users.email, false)
        .orderByExpr(nested, true);
    var sql = try q.toSql(.sqlite);
    defer sql.deinit(alloc);
}

fn joinAlloc(alloc: std.mem.Allocator) !void {
    var q = select(alloc, test_posts).join(test_users, &.{.{ test_users.id, test_posts.author_id }});
    defer q.deinit();
    var sql = try q.toSql(.sqlite);
    defer sql.deinit(alloc);
}

fn insertAlloc(alloc: std.mem.Allocator) !void {
    var q = insert(alloc, test_users);
    defer q.deinit();
    _ = q.values(&.{set(test_users.email, .{ .text = "a@b.co" })}).returning(&.{test_users.id});
    var sql = try q.toSql(.sqlite);
    defer sql.deinit(alloc);
}

fn updateAlloc(alloc: std.mem.Allocator) !void {
    var q = update(alloc, test_users);
    defer q.deinit();
    const ids = [_]Value{.{ .int = 1 }};
    _ = q.set(&.{set(test_users.name, .{ .text = "N" })}).where(inList(test_users.id, &ids));
    var sql = try q.toSql(.sqlite);
    defer sql.deinit(alloc);
}

fn deleteAlloc(alloc: std.mem.Allocator) !void {
    var q = delete(alloc, test_users);
    defer q.deinit();
    const ids = [_]Value{.{ .int = 1 }};
    _ = q.where(inList(test_users.id, &ids));
    var sql = try q.toSql(.sqlite);
    defer sql.deinit(alloc);
}

fn exprAlloc(alloc: std.mem.Allocator) !void {
    const email = columnOf(test_users.email);
    const nested = call("g", &.{email});
    {
        var q = select(alloc, test_users);
        defer q.deinit();
        _ = q.pickExpr(nested, null);
        var sql = try q.toSql(.sqlite);
        defer sql.deinit(alloc);
    }
    {
        var q = select(alloc, test_users);
        defer q.deinit();
        _ = q.groupByExpr(nested);
        var sql = try q.toSql(.sqlite);
        defer sql.deinit(alloc);
    }
    {
        var q = select(alloc, test_users);
        defer q.deinit();
        _ = q.orderByExpr(nested, false);
        var sql = try q.toSql(.sqlite);
        defer sql.deinit(alloc);
    }
}

fn adxAlloc(alloc: std.mem.Allocator) !void {
    var q = select(alloc, test_users);
    defer q.deinit();
    _ = q.where(eq(test_users.email, .{ .text = "a@b.co" })).orderBy(test_users.email, false).pick(&.{test_users.email});
    var sql = try q.toSql(.adx);
    defer sql.deinit(alloc);
}

test "an allocation failure is stored and every partial copy is freed" {
    const untilSuccess = @import("budget.zig").untilSuccess;
    try untilSuccess(selectAlloc);
    try untilSuccess(exprAlloc);
    try untilSuccess(joinAlloc);
    try untilSuccess(insertAlloc);
    try untilSuccess(updateAlloc);
    try untilSuccess(deleteAlloc);
    try untilSuccess(adxAlloc);
}
