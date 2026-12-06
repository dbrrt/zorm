# Contract: Schema and DDL

Parity reference: `cuichette/platform/lib/zorm/src/schema.zig` and `ddl.zig`.

## Public root

Wave 001 exports these names from the `zorm` module and no others:

- Modules: `schema`, `ddl`
- `version` = `"0.1.0"`
- Types: `Column`, `SqlType`, `Default`, `ForeignKeyAction`, `Index`
- Declarations: `table`, `integer`, `real`, `text`, `blob`, `boolean`, `index`
- Statements: `createTable`, `createIndex`

`boolean()` stores `integer`. `nameOf` stays on the `schema` module and is not required on the root.

## Create table

Fixture: `users(id integer primary key autoincrement, email text not null unique, active boolean not null default 1, bio text)`, if-not-exists.

```text
CREATE TABLE IF NOT EXISTS "users" (
  "id" INTEGER PRIMARY KEY AUTOINCREMENT,
  "email" TEXT NOT NULL UNIQUE,
  "active" INTEGER NOT NULL DEFAULT 1,
  "bio" TEXT
);
```

Text default `O'Brien` renders as `'O''Brien'`.

Unconditional create is the same statement without `IF NOT EXISTS `.

## Create index

Unique, if-not-exists, one column:

```text
CREATE UNIQUE INDEX IF NOT EXISTS "users_by_email" ON "users" ("email");
```

Two columns, unconditional, not unique:

```text
CREATE INDEX "users_name_email" ON "users" ("name", "email");
```

## Package

`build.zig.zon` name `.zorm`, version `0.1.0`, minimum Zig `0.16.0`, fingerprint `0x48471568053c64fb`, no dependencies.

`zig build test` passes on the host. `zig build check-wasm` compiles a freestanding wasm32 object that imports this module.
