const std = @import("std");
const vaxis = @import("vaxis");

const common = @import("../common.zig");

pub const Mode = enum {
    oneshot,
    free
};

mode: Mode,
text_input: vaxis.widgets.TextInput,
prefix: []const u8,

pub fn init(allocator: std.mem.Allocator) @This() {
    return .{
        .text_input = .init(allocator),
        .mode = .oneshot,
        .prefix = " >> ",
    };
}

pub fn deinit(self: *@This()) void {
    self.text_input.deinit();
}


pub fn handleEvent(self: *@This(), event: common.Event) !void {
    switch(event) {
        .key_press => |key| {
            if(key.matches(vaxis.Key.backspace, .{ .ctrl = true })) {
                self.text_input.clearAndFree();
                return;
            }

            switch(self.mode) {
                .oneshot => {
                    if(key.matches(vaxis.Key.backspace, .{ })) self.text_input.clearAndFree()
                    else if(key.text != null) try self.text_input.update( .{ .key_press = key });
                },
                .free => try self.text_input.update(.{ .key_press = key }),
            }

        },
        .paste => |text| if(self.mode == .free) try self.text_input.insertSliceAtCursor(text),
        else => { },
    }
}

pub fn eql(self: *@This(), other: []const u8) bool {
    const first = self.text_input.buf.firstHalf();
    const second = self.text_input.buf.secondHalf();

    if (first.len + second.len != other.len) return false;

    return std.mem.eql(u8, first, other[0..first.len]) and
        std.mem.eql(u8, second, other[first.len..]);
}

pub fn length(self: *@This()) usize {
    const first = self.text_input.buf.firstHalf();
    const second = self.text_input.buf.secondHalf();
    return first.len + second.len;
}

pub fn toOwnedSlice(self: *@This()) ![]const u8 {
    return self.text_input.toOwnedSlice();
}

pub fn draw(self: *@This(), window: vaxis.Window) void {

    const child = window.child(.{
        .x_off = @intCast(self.prefix.len),
        .width = window.width -| @as(u16, @intCast(self.prefix.len)),
        .height = window.height,
    });

    self.text_input.draw(child);


    _ = window.print(&.{
        .{ .text = self.prefix },
    }, .{ });
}


pub fn clear(self: *@This()) void {
    self.text_input.clearAndFree();
}
