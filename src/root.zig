const std = @import("std");
const vaxis = @import("vaxis");

pub fn Operation(comptime T: type) type {
    return struct {
        handle: T,
        sequence: []const u8,
        description: ?[]const u8 = null,
        argument: ArgumentRequirement = .none

    };
}

pub fn Result(comptime T: type) type {
    return struct {
        handle: T,
        argument: ?[]const u8 = null,

        pub fn deinit(self: *const @This(), allocator: std.mem.Allocator) void {
            if(self.argument) |arg| allocator.free(arg);
        }
    };
}

pub const ArgumentRequirement = enum {
    none,
    optional,
    required
};


pub fn query(comptime T: type, allocator: std.mem.Allocator, io: std.Io, environ_map: *std.process.Environ.Map, operations: []const Operation(T)) !?Result(T) {

    var buffer: [1024]u8 = undefined;
    var context: Context = undefined;
    
    context.tty = try vaxis.Tty.init(io, &buffer);
    defer context.tty.deinit();

    const writer = context.tty.writer();
    context.vx = try vaxis.init(io, allocator, environ_map, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });

    defer context.vx.deinit(allocator, writer);

    context.loop = .init(io, &context.tty, &context.vx);
    
    try context.loop.start();
    defer context.loop.stop();

    try context.vx.enterAltScreen(writer);

    try context.vx.setMouseMode(writer, false);

    try writer.flush();

    try context.vx.queryTerminal(writer, .fromSeconds(1));

    context.vx.setPasteAllocator(allocator);

    var state: State(T) = .operation;
    
    while(true) {
        state = switch(state) {
            .operation => try doOperationTui(T, allocator, &context, &operations),
            .argument => |op| try doArgumentTui(T, allocator, &context, op),
            .exit => |v| return v,
        };

        try context.loop.postEvent(.blank);
    }


    return null;
}


const Event = union(enum) {
    key_press: vaxis.Key,
    mouse: vaxis.Mouse,
    winsize: vaxis.Winsize,
    paste: []const u8,
    blank
};

fn State(comptime T: type) type {
    return union(enum) {
        operation,
        argument: *const Operation(T),
        exit: ?Result(T),
    };
}

const Context = struct {
    vx: vaxis.Vaxis,
    tty: vaxis.Tty,
    loop: vaxis.Loop(Event)
};
fn doOperationTui(comptime T: type, allocator: std.mem.Allocator, ctx: *Context, operations: *const []const Operation(T)) !State(T) {

    const writer = ctx.tty.writer();

    try ctx.vx.setBracketedPaste(writer, true);
    defer ctx.vx.setBracketedPaste(writer, false) catch unreachable;

    var input = vaxis.widgets.TextInput.init(allocator);
    defer input.deinit();
    
    try writer.flush();
    while(true) {
        const event = try ctx.loop.nextEvent();
        switch(event) {
            .key_press => |key| {
                if(key.matches(vaxis.Key.escape, .{ }) or key.matches('c', .{ .ctrl = true })) return .{ .exit = null };
                if(key.matches(vaxis.Key.backspace, .{}) or key.matches(vaxis.Key.backspace, .{ .ctrl = true }))
                    input.clearAndFree()
                else if(key.text) |_| try input.update(.{ .key_press = key });


                for(operations.*) |*operation| {
                    const first = input.buf.firstHalf();
                    const second = input.buf.secondHalf();

                    if (first.len + second.len != operation.sequence.len) continue;

                    if(std.mem.eql(u8, first, operation.sequence[0..first.len]) and
        std.mem.eql(u8, second, operation.sequence[first.len..]))
                        return if(operation.argument == .none)
                            .{ .exit = .{ .handle = operation.handle }}
                        else .{ .argument = operation };
                }
            },
            .winsize => |ws| try ctx.vx.resize(allocator, writer, ws),
            .paste => |text| ctx.vx.pasteAllocator().?.free(text),
            else => { }
        }

        const win = ctx.vx.window();

        win.clear();

        const prompt_win = win.child(.{
            .x_off = 0,
            .y_off = win.height -| 2,
            .width = win.width,
            .height = 2,
        });

        const input_win = prompt_win.child(.{
            .x_off = 0,
            .y_off = 0,
            .width = win.width,
            .height = win.height,
            .border = .{
                .where = .top,
                .glyphs = .single_square,
            }
        });

        if(win.height > 1) {
            _ = prompt_win.print(&.{
                .{ .text = "Operation" },
            }, .{ });
        }

        input.draw(input_win);

        try ctx.vx.render(writer);
        try writer.flush();
    }

    unreachable;
}

fn doArgumentTui(comptime T: type, allocator: std.mem.Allocator, ctx: *Context, operation: *const Operation(T)) !State(T) {

    if(operation.argument == .none) unreachable;
    const optional = operation.argument == .optional;
    const writer = ctx.tty.writer();

    try ctx.vx.setBracketedPaste(writer, false);

    var input = vaxis.widgets.TextInput.init(allocator);
    defer input.deinit();
    
    ctx.vx.window().clear();
    try ctx.vx.render(writer);
    try writer.flush();

    while(true) {
        const event = try ctx.loop.nextEvent();
        switch(event) {
            .key_press => |key| {
                if(key.matches(vaxis.Key.escape, .{ })) return .operation;
                if(key.matches('c', .{ .ctrl = true })) return .{ .exit = null };
                if(key.matches(vaxis.Key.backspace, .{ .ctrl = true }))
                    input.clearAndFree()
                else if(key.matches(vaxis.Key.enter, .{ })) {
                    const first = input.buf.firstHalf();
                    const second = input.buf.secondHalf();

                    const len = first.len + second.len;
                    if(len == 0 and optional) return .{ .exit = .{ .handle = operation.handle, .argument = null } };

                    if(len > 0) return .{ .exit = .{ .handle = operation.handle, .argument = try input.toOwnedSlice() }};

                } else try input.update(.{ .key_press = key });

            },
            .winsize => |ws| try ctx.vx.resize(allocator, writer, ws),
            else => { }
        }

        const win = ctx.vx.window();

        win.clear();


        const prompt_win = win.child(.{
            .x_off = 0,
            .y_off = win.height -| 2,
            .width = win.width,
            .height = 2,
        });

        const input_win = prompt_win.child(.{
            .x_off = 0,
            .y_off = 0,
            .width = win.width,
            .height = win.height,
            .border = .{
                .where = .top,
                .glyphs = .single_square,
            }
        });

        if(win.height > 1) {
            _ = prompt_win.print(&.{
                .{ .text = if (optional) "Argument (optional)" else "Argument (required)" },
            }, .{ });
        }

        input.draw(input_win);
       
        try ctx.vx.render(writer);
        try writer.flush();
    }

    unreachable;
}
