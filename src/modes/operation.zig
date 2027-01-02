const std = @import("std");
const mibu = @import("mibu");
const api = @import("../root.zig");
const internals = @import("../internals.zig");

prefix: bool = false,
bad: bool = false,

pub fn update(self: *@This(), ctx: *internals.Context, event: mibu.events.Event) !internals.ModeReturn {
    //TODO: Update timers

    if(event != .key) return .stay;

    const key = event.key;

    if(key.event == .release) return .stay;

    if(key.code == .esc) return .{ .exit = null };

    if(key.code == .char and key.code.char == '/') return .{ .mode = .{ .search = .{ } } };

    // TODO: Return search if character is '/'
    try internals.handleTextEvent(ctx, event, true);

    const content = ctx.buffer.slice[0..ctx.buffer.cursor];

    self.prefix = false;
    self.bad = true;

    for(0..ctx.provider.count()) |i| {

        const operation = ctx.provider.get(i);

        if(!std.mem.startsWith(u8, operation.sequence, content))
            continue;

        self.bad = false;

        if(!std.mem.eql(u8, content, operation.sequence))
            continue;

        self.prefix = true;

        if(operation.argument == .none)
            return .{ .exit = .{ .index = i, .argument = null } };

        return .{ .mode = .{ .argument = .{ .index = i } } };

    }

    return .stay;
}
