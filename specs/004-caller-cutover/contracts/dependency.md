# Contract: Cooking API Dependency

The caller is `cuichette/platform/apps/api`. This library does not gain cooking tables.

## Manifest

`build.zig.zon` dependency:

```zig
.zorm = .{
    .path = "../../../../zorm",
},
```

The path `../../lib/zorm` does not appear in that file when the wave ends.

`build.zig` still resolves `b.dependency("zorm", ...)` for the host and for:

```text
cpu_arch = wasm32
os_tag = freestanding
optimize = ReleaseSmall
```

Both import the module as `"zorm"`.

## Generator

`zig build gen-migration`, run in `apps/api` after the switch, prints the same stdout bytes as the run captured immediately before the switch.

Schema sources under `apps/api/src` are not part of the diff that performs the switch, except the package manifest.

## Tests and binaries

From `apps/api`:

- `zig build` produces the server binary and the worker artifact.
- `zig build wasm` produces the worker artifact.
- `zig build test` exits 0.

A failing test caused by statement text is fixed in this repository. The API test is not edited to accept new text.

## Non-goals

No registry URL. No second module name. No cooking schema moved into this repository. The in-tree directory may remain on disk and must not be on the API build path.
