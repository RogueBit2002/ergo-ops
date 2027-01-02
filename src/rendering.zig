const std = @import("std");
const mibu = @import("mibu");

const internals = @import("internals.zig");
const api = @import("root.zig");
const Terminal = @import("terminal.zig");

pub fn prepare(terminal: *Terminal) !void {
    const writer = &terminal.writer.interface;

    defer writer.flush() catch { };
    try mibu.term.beginSynchronizedUpdate(writer);
    defer mibu.term.endSynchronizedUpdate(writer) catch { };

    try writer.print("\n", .{});
    try mibu.cursor.goUp(writer, 1);
    try mibu.cursor.save(writer);
}

pub fn finalize(terminal: *Terminal) void {
    const writer = &terminal.writer.interface;
    
    writer.print("\n\r", .{ }) catch { };
    writer.flush() catch { };
}
