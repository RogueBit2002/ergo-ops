const std = @import("std");
const mibu = @import("mibu");
const api = @import("../root.zig");
const internals = @import("../internals.zig");

pub fn update(self: *@This(), ctx: *internals.Context, event: mibu.events.Event) !internals.ModeReturn {
    _ = self;
    _ = ctx;
    switch(event) {
        .key => return .{ .exit = null },
        else => { },
    }
    return .stay;
}
