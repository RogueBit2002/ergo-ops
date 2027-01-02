const std = @import("std");
const api = @import("root.zig");
const mibu = @import("mibu");
const Buffer = @import("buffer.zig");

//pub const Model = struct {
//    allocator: std.mem.Allocator,
//    provider: Provider,
//    buffer: Buffer.For(u8),
//    title: ?[]const u8,
//    context: ?[]const u8,
//    pasting: bool,
//    state: State,
//};

pub const Context = struct {
    allocator: std.mem.Allocator,
    provider: Provider,
    buffer: Buffer.For(u8),
    pasting: bool,
    suggestions: struct {
        sorted: []usize,
        count: usize
    }
};

pub const Mode = union(enum) {
    operation: @import("modes/operation.zig"),
    argument: @import("modes/argument.zig"),
    search: @import("modes/search.zig"),
};

pub const ModeReturn = union(enum) {
    stay: void,
    mode: Mode,
    exit: ?Result,
};

pub const Operation = struct {
    sequence: []const u8,
    description: ?[]const u8,
    argument: api.ArgumentRequirement
};

pub const Result = struct {
    index: usize,
    argument: ?[]const u8
};

pub const Provider = struct {
    ptr: *const anyopaque,
    getFn: *const fn (*const anyopaque, usize) Operation,
    countFn: *const fn (*const anyopaque) usize,

    pub fn get(self: *const @This(), index: usize) Operation {
        return self.getFn(self.ptr, index);
    }

    pub fn count(self: *const @This()) usize {
        return self.countFn(self.ptr);
    }

    pub fn from(comptime T: type, operations: *const []const api.Operation(T)) Provider {

        const anon = struct {
            fn get(ptr: *const anyopaque, index: usize) Operation {
                const ops: *const []const api.Operation(T) =
                    @ptrCast(@alignCast(ptr));
                
                const op = ops.*[index];

                return .{
                    .sequence = op.sequence,
                    .description = op.description,
                    .argument = op.argument
                };
            }
            
            fn count(ptr: *const anyopaque) usize {
                const ops: *const []const api.Operation(T) =
                    @ptrCast(@alignCast(ptr));
               
                return ops.*.len;
            }
        };

        return .{
            .ptr = @ptrCast(operations),
            .getFn = anon.get,
            .countFn = anon.count,
        };
    }
};

pub fn handleTextEvent(ctx: *Context, event: mibu.events.Event, oneshot: bool) !void {
    switch(event) {
        .key => |key| { 
            if(oneshot and ctx.pasting) return;
            if((key.code == .backspace and key.mods.ctrl)
                or (oneshot and key.code == .backspace)) {
                
                try ctx.buffer.reset(ctx.allocator);
                return;
            }

            if(key.mods.alt or key.mods.ctrl or key.mods.super or key.mods.hyper or key.mods.meta)
                return;
            
            if(oneshot and key.code != .char)
                return;

            switch(key.code) {
                .left => ctx.buffer.moveBackward(1),
                .right => ctx.buffer.moveForward(1),
                .home => ctx.buffer.moveTo(0),
                .end => ctx.buffer.moveTo(ctx.buffer.length()),
                .backspace => ctx.buffer.removePrevious(1),
                .delete => ctx.buffer.removeNext(1),
                .char => |char| {
                    var buf: [4]u8 = undefined;
                    const len = try std.unicode.utf8Encode(char, &buf);
                    if(len == 1) try ctx.buffer.insert(ctx.allocator, buf[0]);
                },
                else => { }
            }
        },
        else => { }
    }
}

