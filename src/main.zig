const std = @import("std");
const clap = @import("clap");
//const toml = @import("toml");

const Io = std.Io;

const builtin = @import("builtin");
const mibu = @import("mibu");
const ergo_ops = @import("ergo-ops");

pub const std_options: std.Options = .{
    .log_level = .debug,
};


pub fn main(init: std.process.Init) !void {

    const allocator = init.gpa;
    const io = init.io;

    const result = try ergo_ops.query(u64, allocator, io, &.{
        .{ .userdata = 0, .sequence = "app", .description = "Run fsel", .argument = .optional },
        .{ .userdata = 1, .sequence = "gg", .description = "Web search", .argument = .required },
        .{ .userdata = 2, .sequence = "c" }
    });

    defer if(result) |r| r.deinit(allocator);
    if(result == null) return;

    std.debug.print("{}\n", .{ result.? });
}
