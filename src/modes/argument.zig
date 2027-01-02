const std = @import("std");
const mibu = @import("mibu");
const api = @import("../root.zig");
const internals = @import("../internals.zig");

index: usize,

pub fn update(self: *const @This(), ctx: *internals.Context, event: mibu.events.Event) !internals.ModeReturn {

    if(event != .key) return .stay;

    const key = event.key;
    
    if(key.event == .release) return .stay;

    if(key.code == .esc) return .{ .mode = .{ .operation = .{ } } };

    if(key.code != .enter) {
        try internals.handleTextEvent(ctx, event, false);
        return .stay;
    }
    
    const op = ctx.provider.get(self.index);

    if(op.argument == .optional) 
        return .{
            .exit = .{
                .index = self.index,
                .argument = if(ctx.buffer.length() > 0) try ctx.buffer.toOwnedSlice(ctx.allocator) else null
            }
        };

    if(ctx.buffer.length() == 0)
        return .stay;

    return .{
        .exit = .{
            .index = self.index,
            .argument = try ctx.buffer.toOwnedSlice(ctx.allocator)
        }
    };
}
