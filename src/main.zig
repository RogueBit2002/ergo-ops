const std = @import("std");

const clap = @import("clap");
const toml = @import("toml");
const ergo_ops = @import("ergo_ops");

pub fn main(init: std.process.Init) !void {

    const allocator = init.gpa;
    const io = init.io;

    const result = try ergo_ops.query(u64, allocator, io, init.environ_map, &.{
        .{ .handle = 0, .sequence = "app", .argument = .optional },
        .{ .handle = 1, .sequence = "gg", .argument = .required },
        .{ .handle = 2, .sequence = "c" }
    });

    defer if(result) |r| r.deinit(allocator);
    if(result == null) return;

    std.debug.print("{}\n", .{ result.? });
}
