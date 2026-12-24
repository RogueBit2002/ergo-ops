const std = @import("std");

const clap = @import("clap");
const toml = @import("toml");
const ergoop = @import("ergoop");

pub fn main(init: std.process.Init) !void {

    const result = try ergoop.query(u64, init.gpa, init.io, init.environ_map, &.{
        .{ .handle = 0, .sequence = "app", .argument = .optional },
        .{ .handle = 1, .sequence = "gg", .argument = .required },
        .{ .handle = 2, .sequence = "c" }
    });
    defer if(result) |r| r.deinit(init.gpa);
    if(result == null) return;

    std.debug.print("{}\n", .{ result.? });
    

}

