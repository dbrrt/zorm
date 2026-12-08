const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("zorm", .{
        .root_source_file = b.path("src/zorm.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run zorm unit tests");
    test_step.dependOn(&run_tests.step);

    // kcov writes one report under kcov-output/. The null slot is the test binary.
    // The self-hosted x86_64 backend emits debug info kcov cannot map, so this
    // binary uses LLVM. The other steps keep the default backend.
    const covered = b.addTest(.{
        .root_module = mod,
        .use_llvm = true,
    });
    covered.setExecCmd(&.{
        "kcov",
        "--include-pattern=/src/",
        "--exclude-pattern=/lib/std",
        "kcov-output",
        null,
    });
    const coverage_step = b.step("coverage", "Run tests under kcov and write kcov-output/");
    coverage_step.dependOn(&b.addRunArtifact(covered).step);

    const demo_mod = b.createModule(.{
        .root_source_file = b.path("examples/demo.zig"),
        .target = target,
        .optimize = optimize,
    });
    demo_mod.addImport("zorm", mod);
    const demo = b.addExecutable(.{ .name = "zorm-demo", .root_module = demo_mod });
    b.installArtifact(demo);
    const run_demo = b.addRunArtifact(demo);
    const demo_step = b.step("demo", "Run the zorm end-to-end demo");
    demo_step.dependOn(&run_demo.step);

    // A real database. Needs the SQLite development files (libsqlite3-dev).
    const notes_mod = b.createModule(.{
        .root_source_file = b.path("examples/notes/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    notes_mod.addImport("zorm", mod);
    notes_mod.linkSystemLibrary("sqlite3", .{});
    const notes_exe = b.addExecutable(.{ .name = "zorm-notes", .root_module = notes_mod });
    const run_notes = b.addRunArtifact(notes_exe);
    const notes_step = b.step("example", "Run the notes app against a real SQLite database");
    notes_step.dependOn(&run_notes.step);

    // Always release. A debug bench measures safety checks, not statement construction.
    const bench_zorm = b.createModule(.{
        .root_source_file = b.path("src/zorm.zig"),
        .target = target,
        .optimize = .ReleaseFast,
    });
    const bench_mod = b.createModule(.{
        .root_source_file = b.path("bench/render.zig"),
        .target = target,
        .optimize = .ReleaseFast,
    });
    bench_mod.addImport("zorm", bench_zorm);
    const bench_exe = b.addExecutable(.{ .name = "zorm-bench", .root_module = bench_mod });
    const run_bench = b.addRunArtifact(bench_exe);
    const bench_step = b.step("bench", "Time statement construction (ReleaseFast)");
    bench_step.dependOn(&run_bench.step);

    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
    });
    const wasm_mod = b.createModule(.{
        .root_source_file = b.path("src/zorm.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
    });
    const link_mod = b.createModule(.{
        .root_source_file = b.path("src/link_check.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
    });
    link_mod.addImport("zorm", wasm_mod);
    const link_check = b.addExecutable(.{
        .name = "zorm-link-check",
        .root_module = link_mod,
    });
    link_check.entry = .disabled;
    const check_wasm = b.step("check-wasm", "Compile a freestanding wasm32 object that imports zorm");
    check_wasm.dependOn(&link_check.step);
}
