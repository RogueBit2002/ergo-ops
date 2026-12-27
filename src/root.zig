const std = @import("std");
const vaxis = @import("vaxis");
const common = @import("common.zig");
const Prompt = @import("widgets/prompt.zig");
const StatusBar = @import("widgets/status_bar.zig");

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

fn Model(comptime T: type) type {
    return struct {
        state: State(T),
        prompt: Prompt,
        status_bar: StatusBar,
        operations: []const Operation(T),
    };
}

fn State(comptime T: type) type {
    return union(enum) {
        operation,
        argument: usize,
        exit: ?Result(T),
    };
}

pub fn query(comptime T: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ_map: *std.process.Environ.Map,
    operations: []const Operation(T)) !?Result(T) {

    var list: std.ArrayList(Operation(T)) = .empty;
    errdefer list.deinit(allocator);
    
    for(operations) |op| {
        //if(std.mem.containsAtLeastScalar(u8, op.sequence, '/', 1)) {
        //    std.log.warn("Operation with sequence {s} contains reserved character '/'; Skipping...", .{ op.sequence });
        //    continue;
        //}
        try list.append(allocator, op);
    }

    const ops = try list.toOwnedSlice(allocator);
    defer allocator.free(ops);

    list.deinit(allocator);

    if(ops.len == 0) return null;

    var buffer: [1024]u8 = undefined; 
    
    var tty = try vaxis.Tty.init(io, &buffer);
    defer tty.deinit();

    const writer = tty.writer();

    var vx = try vaxis.init(io, allocator, environ_map, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });
    defer vx.deinit(allocator, writer);

    vx.setPasteAllocator(allocator);
    try vx.setBracketedPaste(writer, true);
    
    var loop: vaxis.Loop(common.Event) = .init(io, &tty, &vx);

    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(writer);

    try vx.setMouseMode(writer, true);

    try writer.flush();
    
    try vx.queryTerminal(writer, .fromSeconds(1));
    
    try loop.installResizeHandler();
    defer loop.uninstallResizeHandler();

    var model: Model(T) = .{
        .prompt = .init(allocator),
        .status_bar = .{ },
        .state = .operation,
        .operations = ops,
    };

    defer model.prompt.deinit();

    while(true) {
        const event = try loop.tryEvent();
        if(event == null) continue;
       
        const os = model.state;
        switch(event.?) {
            .winsize => |ws| try vx.resize(allocator, tty.writer(), ws),
            else => {
                defer if(event.? == .paste) vx.pasteAllocator().?.free(event.?.paste);

                model.state = try handleEvent(T, allocator, &model, event.?);
            }
        }

        if(@as(std.meta.Tag(State(T)), model.state) != @as(std.meta.Tag(State(T)), os)) {
            switch(model.state) {
                .operation => {
                    model.prompt.clear();
                    model.prompt.mode = .oneshot;
                },
                .argument => {
                    model.prompt.clear();
                    model.prompt.mode = .free;
                },
                .exit => |v| return v
            }
        }

        const win = vx.window();

        win.clear();

        draw(T, win, &model);
        
        try vx.render(writer);
        try writer.flush();
    }

    return null;
}


fn handleEvent(comptime T: type, allocator: std.mem.Allocator, model: *Model(T), event: common.Event) !State(T) {
    _ = allocator;
    switch(event) {
        .key_press => |key| {
            if(key.matches(vaxis.Key.escape, .{ }))
                if(model.state == .operation)
                    return .{ .exit = null }
                else return .operation;

            if(model.state == .argument and key.matches(vaxis.Key.enter, .{ })) {
                const op = model.operations[model.state.argument];

                if(op.argument == .optional)
                    return .{
                        .exit = .{
                            .handle = op.handle,
                            .argument = if(model.prompt.length() > 0) try model.prompt.toOwnedSlice() else null
                        }
                    };

                if(model.prompt.length() > 0)
                    return .{ .exit = .{
                        .handle = op.handle,
                        .argument = try model.prompt.toOwnedSlice()
                    }
                };
            }
            try model.prompt.handleEvent(event);

            switch(model.state) {
                .operation => {
                    for(model.operations, 0..) |*operation, i| {
                        if(!model.prompt.eql(operation.sequence))
                            continue;

                        if(operation.argument == .none)
                            return .{ .exit = .{ .handle = operation.handle, .argument = null }};

                        return .{ .argument = i };
                    }
                },
                else => { },
            }
        },
        .paste => try model.prompt.handleEvent(event),
        else => { },
    }

    // Calculate recommendations
    if(model.state == .operation) {
    }
    
    return model.state;
}

fn draw(comptime T: type, window: vaxis.Window, model: *Model(T)) void {
    
    model.status_bar.state = switch(model.state) {
        //156
        .operation => .{ .text = "OPERATION", .style = .{ .bg = .{ .index = 117 }, .fg = .{ .index = 0 } } },
        .argument => |index| .{ 
            .text = if(model.operations[index].argument == .optional) "ARGUMENT (OPT)" else "ARGUMENT",
            .style = .{ .bg = .{ .index = 204 }, .fg = .{ .index = 0 } } },
        else => unreachable,
    };

    model.status_bar.context = blk: switch(model.state) {
        .argument => |index| {
            const op = model.operations[index];
            if(op.description) |desc|
                break :blk &.{ .{ .text = op.sequence }, .{ .text = desc } };

            break :blk &.{ .{ .text = op.sequence }};
        },        .operation => &.{ },
        else => unreachable
    };

    const title_window = window.child(.{
        .height = 1,
        .width = window.width,
    });
 
    const context_window = window.child(.{
        .height = window.height -| 4,
        .width = window.width,
        .y_off = 2,
    });

    const status_window = window.child(.{
        .height = 1,
        .width = window.width,
        .y_off = window.height -| 2,
    });
    const prompt_window = window.child(.{
        .height = 1,
        .width = window.width,
        .y_off = window.height -| 1,
    });
    
    {
        const title = "ergo-ops";
        const subtitle = "demo";
        
        const style_a: vaxis.Style = .{
            .bg = .{ .index = 239 },
            .fg = .default,
            .bold = true
        };

        const style_b: vaxis.Style = .{
            .bg = .{ .index = 236 },
            .fg = .default
        };

        _ = title_window.fill(.{ .style = style_b });
        _ = title_window.print(&.{
            .{ .text = " ", .style = style_a},
            .{ .text = title, .style = style_a },
            .{ .text = " ", .style = style_a},
            .{ .text = "\u{E0B0}", .style = .{ .fg = style_a.bg, .bg = style_b.bg } },
            .{ .text = " ", .style = style_b },
            .{ .text = subtitle, .style = style_b }
        }, .{ });

    }
    
    

    _ = context_window.print(&.{
        .{ .text = "context" },
    }, .{ .col_offset = 1 });


    drawStatusNvim(T, model, status_window);
    model.prompt.draw(prompt_window); 
}


fn drawStatusNvim(comptime T: type, model: *Model(T), window: vaxis.Window) void {
        const state_label = switch(model.state) {
            .operation => "OPERATION",
            .argument => |index| if(model.operations[index].argument == .optional) "ARGUMENT (OPT)" else "ARGUMENT",
            else => unreachable,
        };
        
        const style_a: vaxis.Style = switch(model.state) {
            .operation => .{
                .bg = .{ .index = 117 },
                .fg = .{ .index = 0 },
            },
            .argument => .{
                .bg = .{ .index = 204 },
                .fg = .{ .index = 0 }
            },
            else => .{ }
        };

        const style_b: vaxis.Style = .{
            .bg = .{ .index = 239 },
            .fg = .default,
            .bold = true
        };

        const style_c: vaxis.Style = .{
            .bg = .{ .index = 236 },
            .fg = .default
        };

        _ = window.fill(.{ .style = style_c });
        const r = window.print(&.{
            .{ .text = " ", .style = style_a},
            .{ .text = state_label, .style = style_a },
            .{ .text = " ", .style = style_a},
            .{ .text = "\u{E0B0}", .style = if(model.state == .operation) .{ .fg = style_a.bg, .bg = style_c.bg } else .{ .fg = style_a.bg, .bg = style_b.bg }},
            //.{ .text = " ", .style = style_b },
            //.{ .text = subtitle, .style = style_b }
        }, .{ });

        if(model.state == .argument) {
            const op = model.operations[model.state.argument];

            _ = window.print(&.{
                .{ .text  = " ", .style = style_b },
                .{ .text = "\u{f4b5}", .style = style_b },
                .{ .text  = " ", .style = style_b },
                .{ .text = op.sequence, .style = style_b },
                .{ .text = " ", .style = style_b },
                .{ .text = "\u{E0B0}", .style = .{ .fg = style_b.bg, .bg = style_c.bg } },
                .{ .text = " ", .style = style_c },
                .{ .text = if (op.description) |d| d else "", .style = style_c}
            }, .{ .col_offset = r.col });

        }
}


fn filterKey(key: vaxis.Key, oneshot: bool) bool {
    const bad_modifiers: vaxis.Key.Modifiers = .{
        .alt = true,
        .ctrl = true,
        .super = true,
        .hyper = true,
        .meta = true, 
    };
    
    if(@backingInt(key.modifiers) & & @backingInt(bad_modifiers))
        return false;

    if(oneshot and key.text == null) return false;

    return true;
}
