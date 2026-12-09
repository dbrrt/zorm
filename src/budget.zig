//! Test allocator that fails after a fixed number of successful allocations.
//! Used to run the allocation-failure paths. Not part of the library surface.

const std = @import("std");

pub const Budget = struct {
    parent: std.mem.Allocator,
    left: usize,
    /// When set, `remap` refuses so the caller keeps the original slice.
    fail_remap: bool = false,

    pub fn allocator(self: *Budget) std.mem.Allocator {
        return .{
            .ptr = self,
            .vtable = &.{
                .alloc = alloc,
                .resize = resize,
                .remap = remap,
                .free = free,
            },
        };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Budget = @ptrCast(@alignCast(ctx));
        if (self.left == 0) return null;
        const result = self.parent.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.left -= 1;
        return result;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *Budget = @ptrCast(@alignCast(ctx));
        return self.parent.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Budget = @ptrCast(@alignCast(ctx));
        if (self.fail_remap) return null;
        return self.parent.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Budget = @ptrCast(@alignCast(ctx));
        self.parent.rawFree(memory, alignment, ret_addr);
    }
};

/// Runs `run` with a budget of 0, 1, 2, … until it succeeds. An allocation
/// failure is retried. Any other error is returned. Gives up after 64 tries.
pub fn untilSuccess(run: *const fn (std.mem.Allocator) anyerror!void) !void {
    var left: usize = 0;
    while (left < 64) : (left += 1) {
        var budget: Budget = .{ .parent = std.testing.allocator, .left = left };
        if (run(budget.allocator())) |_| {
            return;
        } else |err| switch (err) {
            error.OutOfMemory => {},
            else => return err,
        }
    }
    return error.TestUnexpectedResult;
}

test "budget stops at the limit and forwards resize, remap, and free" {
    var budget: Budget = .{ .parent = std.testing.allocator, .left = 2 };
    const alloc = budget.allocator();
    const mem = try alloc.alloc(u8, 8);
    _ = alloc.resize(mem, 8);
    const moved = alloc.remap(mem, 8) orelse return error.TestUnexpectedResult;
    alloc.free(moved);

    var blocked: Budget = .{ .parent = std.testing.allocator, .left = 1, .fail_remap = true };
    const blocked_alloc = blocked.allocator();
    const held = try blocked_alloc.alloc(u8, 8);
    try std.testing.expect(blocked_alloc.remap(held, 4) == null);
    blocked_alloc.free(held);

    var empty: Budget = .{ .parent = std.testing.allocator, .left = 0 };
    var denied: Budget = .{ .parent = empty.allocator(), .left = 1 };
    try std.testing.expectError(error.OutOfMemory, denied.allocator().alloc(u8, 1));
}

test "untilSuccess retries allocation and returns other errors" {
    const Probe = struct {
        fn once(alloc: std.mem.Allocator) anyerror!void {
            const mem = try alloc.alloc(u8, 4);
            defer alloc.free(mem);
        }
        fn always(alloc: std.mem.Allocator) anyerror!void {
            _ = alloc;
            return error.OutOfMemory;
        }
        fn other(alloc: std.mem.Allocator) anyerror!void {
            _ = alloc;
            return error.NotOutOfMemory;
        }
    };
    try untilSuccess(Probe.once);
    try std.testing.expectError(error.TestUnexpectedResult, untilSuccess(Probe.always));
    try std.testing.expectError(error.NotOutOfMemory, untilSuccess(Probe.other));
}
