const std = @import("std");
const builtin = @import("builtin");
const mibu = @import("mibu");

pub const Capabilities = struct {
    bracketed_paste: bool,
    inband_resize: bool,
    synchronized_output: bool,
    kitty_keyboard: bool,
};

tty: std.Io.File,
writer: std.Io.File.Writer,

pub fn init(io: std.Io, buffer: []u8) !@This() {
    var r: @This() = undefined;
    r.tty = try std.Io.Dir.openFileAbsolute(io, "/dev/tty", .{ .mode = .read_write });
    r.writer = r.tty.writer(io, buffer);
    return r;
}

// Must never fail to prevent messing up the terminal
pub fn deinit(self: *@This(), io: std.Io) void {
    self.writer.interface.flush() catch { };
    self.tty.close(io);
}
