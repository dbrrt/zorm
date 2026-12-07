# Notes

A notes app on a real SQLite file. zorm renders the statements. `sqlite.zig` opens the connection and runs them.

```bash
zig build example
```

Needs the SQLite development files (`libsqlite3-dev` on Debian and Ubuntu).

1. `main.zig` opens `zorm-notes.db`.
2. `schema.zig` declares the table twice. zorm diffs the two snapshots into `0001_init` and `0002_add_pinned`.
3. `applyMigrations` runs each tag once through the connection. Run it again and both are skipped.
4. The same declarations insert and select.

Delete `zorm-notes.db` to start over.
