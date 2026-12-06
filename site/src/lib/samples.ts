export const fetchCommand = "zig fetch --save git+https://github.com/dbrrt/zorm.git";

export const buildZig = `const zorm_dep = b.dependency("zorm", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("zorm", zorm_dep.module("zorm"));`;

export const declaration = `<span class="kw">const</span> users = zorm.table(<span class="st">"users"</span>, <span class="kw">struct</span> {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
});

<span class="kw">var</span> query = zorm.select(allocator, users);
<span class="kw">defer</span> query.deinit();
<span class="kw">var</span> rendered = <span class="kw">try</span> query
    .where(zorm.eq(users.email, .{ .text = <span class="st">"a@b.co"</span> }))
    .toSql();`;

export const renderedSelect = `<span class="kw">SELECT</span> * <span class="kw">FROM</span> <span class="st">"users"</span>
<span class="kw">WHERE</span> <span class="st">"email"</span> = ?`;

export const buildZigHtml = `<span class="kw">const</span> zorm_dep = b.dependency(<span class="st">"zorm"</span>, .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport(<span class="st">"zorm"</span>, zorm_dep.module(<span class="st">"zorm"</span>));`;

export const imports = `<span class="kw">const</span> std = @import(<span class="st">"std"</span>);
<span class="kw">const</span> zorm = @import(<span class="st">"zorm"</span>);
<span class="kw">const</span> Column = zorm.Column;

<span class="kw">const</span> users = zorm.table(<span class="st">"users"</span>, <span class="kw">struct</span> {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
    active: Column = zorm.boolean().notNull().default(.{ .int = 1 }),
    bio: Column = zorm.text(),
});

<span class="kw">const</span> create = <span class="kw">try</span> zorm.createTable(allocator, users, <span class="kw">true</span>);
<span class="kw">defer</span> allocator.free(create);`;

export const createUsers = `<span class="kw">CREATE TABLE IF NOT EXISTS</span> <span class="st">"users"</span> (
  <span class="st">"id"</span> <span class="kw">INTEGER PRIMARY KEY AUTOINCREMENT</span>,
  <span class="st">"email"</span> <span class="kw">TEXT NOT NULL UNIQUE</span>,
  <span class="st">"active"</span> <span class="kw">INTEGER NOT NULL DEFAULT</span> 1,
  <span class="st">"bio"</span> <span class="kw">TEXT</span>
);`;

export const postsTable = `<span class="kw">const</span> posts = zorm.table(<span class="st">"posts"</span>, <span class="kw">struct</span> {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    author_id: Column = zorm.integer().notNull().references(<span class="st">"users"</span>, <span class="st">"id"</span>).onDelete(.cascade),
    title: Column = zorm.text().notNull(),
});`;

export const pathDep = `.zorm = .{ .path = <span class="st">"../zorm"</span> },`;

export const indexDecl = `<span class="kw">const</span> posts_by_author = zorm.index(<span class="st">"posts_by_author"</span>, posts, &amp;.{posts.author_id});
<span class="kw">const</span> index_sql = <span class="kw">try</span> zorm.createIndex(allocator, posts_by_author, <span class="kw">true</span>);`;

export const selectEmail = `<span class="kw">var</span> query = zorm.select(allocator, users);
<span class="kw">defer</span> query.deinit();
<span class="kw">var</span> rendered = <span class="kw">try</span> query
    .where(zorm.eq(users.email, .{ .text = <span class="st">"a@b.co"</span> }))
    .toSql();
<span class="kw">defer</span> rendered.deinit(allocator);`;

export const selectEmailSql = `<span class="kw">SELECT</span> * <span class="kw">FROM</span> <span class="st">"users"</span> <span class="kw">WHERE</span> <span class="st">"email"</span> = ?`;

export const joinQuery = `<span class="kw">var</span> query = zorm.select(allocator, posts)
    .join(users, &amp;.{.{ users.id, posts.author_id }});
<span class="kw">defer</span> query.deinit();
<span class="kw">var</span> rendered = <span class="kw">try</span> query
    .pick(&amp;.{ posts.title, users.email })
    .toSql();`;

export const joinSql = `<span class="kw">SELECT</span> <span class="st">"posts"</span>.<span class="st">"title"</span>, <span class="st">"users"</span>.<span class="st">"email"</span>
<span class="kw">FROM</span> <span class="st">"posts"</span>
<span class="kw">INNER JOIN</span> <span class="st">"users"</span>
  <span class="kw">ON</span> <span class="st">"users"</span>.<span class="st">"id"</span> = <span class="st">"posts"</span>.<span class="st">"author_id"</span>`;

export const migration = `<span class="kw">const</span> snap_v1 = <span class="kw">try</span> zorm.buildSnapshotWith(allocator, .{ users, posts }, .{posts_by_author});
<span class="kw">const</span> text = <span class="kw">try</span> zorm.generateMigration(allocator, zorm.snapshot.empty, snap_v1);
<span class="kw">defer</span> allocator.free(text);

<span class="kw">const</span> migrations = [_]zorm.Migration{
    .{ .tag = <span class="st">"0001_init"</span>, .up_sql = text },
};
<span class="kw">const</span> report = <span class="kw">try</span> zorm.applyMigrations(executor, &amp;migrations, now);`;
