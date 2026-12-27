const std = @import("std");
const vaxis = @import("vaxis");
const common = @import("common.zig");
const Prompt = @import("widgets/prompt.zig");
const StatusBar = @import("widgets/status_bar.zig");

pub fn Operation(comptime T: type) type {
    return struct {
        userdata: T = if(T == void) .{} else undefined,
        sequence: []const u8,
        description: ?[]const u8 = null,
        argument: ArgumentRequirement = .none
    };
}

pub fn Result(comptime T: type) type {
    return struct {
        userdata: T,
        index: usize,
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
        text_input: vaxis.widgets.TextInput,
        operations: []const Operation(T),
        matches: []usize,
        match_count: usize,
        selection: usize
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
        .text_input = .init(allocator),
        .state = .operation,
        .operations = ops,
        .matches = try allocator.alloc(usize, ops.len),
        .match_count = 0,
        .selection = 0,
    };

    defer model.text_input.deinit();
    defer allocator.free(model.matches);

    while(true) {
        const event = try loop.tryEvent();
        if(event == null) continue; // Without new events it's not worth redrawing
       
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
                    model.text_input.clearAndFree();
                },
                .argument => {
                    model.text_input.clearAndFree();
                },
                .exit => |v| return v
            }
        }

        switch(model.state) {
            .operation => blk: {
                if(model.text_input.buf.realLength() == 0) {
                    model.match_count = model.matches.len;
                    for(0..model.match_count) |i| model.matches[i] = i;
                    break :blk;
                }

                var count: usize = 0;
                for(model.operations, 0..) |op, i| {
                    if(!std.mem.startsWith(u8, op.sequence, model.text_input.buf.firstHalf()))
                        continue;

                    model.matches[count] = i;
                    count += 1;
                }

                model.match_count = count;

            },
            else => { }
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
        .key_press => |key| press: {
            if(key.matches(vaxis.Key.escape, .{ }))
                if(model.state == .operation)
                    return .{ .exit = null }
                else return .operation;

            switch(model.state) {
                .operation => {

                    try handleTextEvent(&model.text_input, event, true);


                    const buffer = model.text_input.buf.firstHalf();

                    for(model.operations, 0..) |*operation, i| {

                        if(!std.mem.eql(u8, buffer, operation.sequence))
                            continue;

                        if(operation.argument == .none)
                            return .{ .exit = .{ .userdata = operation.userdata, .index = i, .argument = null }};

                        return .{ .argument = i };
                    }
                },
                .argument => |index| {
                    if(!key.matches(vaxis.Key.enter, .{ })) {
                        try handleTextEvent(&model.text_input, event, false);
                        break: press;
                    }
                    const op = model.operations[index];

                    if(op.argument == .optional) 
                        return .{
                            .exit = .{
                                .index = index,
                                .userdata = op.userdata,
                                .argument = if(model.text_input.buf.realLength() > 0) try model.text_input.toOwnedSlice() else null
                            }
                        };

                    if(model.text_input.buf.realLength() > 0)
                        return .{
                            .exit = .{
                                .index = index,
                                .userdata = op.userdata,
                                .argument = try model.text_input.toOwnedSlice()
                            }
                        };
                },
                else => unreachable
            }
        },
        .paste => try handleTextEvent(&model.text_input, event, model.state == .operation),
        else => { },
    }

    return model.state;
}

fn draw(comptime T: type, window: vaxis.Window, model: *Model(T)) void {
    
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
    
    {
        for(0..model.match_count) |i| {
            const op = model.operations[model.matches[i]];
            _ = context_window.print(&.{
                .{ .text = op.sequence },
            }, .{ .row_offset = @intCast(i) });

        }
    }
    

    drawStatusNvim(T, model, status_window);
    drawAioPrompt(T, model, prompt_window);

    //const style: vaxis.Style = switch(model.state) {
    //    else => .{ },
    //    .operation => blk: {
    //        var valid: bool = model.text_input.buf.realLength() == 0;
    //        for(model.operations) |op| {
    //            if(!std.mem.startsWith(u8, op.sequence, model.text_input.buf.firstHalf()))
    //                continue;
//
//                valid = true;
//                break;
//            }
//
//            break :blk if(valid) .{ } else .{
//                .ul = .{ .index = 1 },
//                .ul_style = .curly,
//            };
//        }
//    };

//    {
//    const prefix = " ? "; //"  "; //" \u{f105} ";
//    _ = prompt_window.print(&.{
//        .{ .text = prefix }
//    }, .{ });
//    model.text_input.drawWithStyle(prompt_window.child(.{ .width = prompt_window.width -| 3, .x_off = 3 }), style);
//    }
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

fn handleTextEvent(text_input: *vaxis.widgets.TextInput, event: common.Event, oneshot: bool) !void {
    const bad_modifiers: vaxis.Key.Modifiers = .{
        .alt = true,
        .ctrl = true,
        .super = true,
        .hyper = true,
        .meta = true, 
    };

    switch(event) {
        .key_press => |key| {
            if(key.matches(vaxis.Key.backspace, .{ .ctrl = true })
                or (oneshot and key.matches(vaxis.Key.backspace, .{ }))) {
                text_input.clearAndFree();
                return;
            }

            if(@backingInt(key.mods) & @backingInt(bad_modifiers) > 0)
                return;
            
            if(oneshot and key.text == null)
                return;

            try text_input.update(.{ .key_press = key });
        },
        .paste => |text| if (!oneshot) try text_input.insertSliceAtCursor(text),
        else => { }
    }
}


fn drawAioPrompt(comptime T: type, model: *Model(T), window: vaxis.Window) void {
    const prefix = switch(model.state) {
        .operation => " \u{f105} ",
        .argument => |index| if(model.operations[index].argument == .optional) " ~ " else " \u{f105} ",
        else => unreachable
    };

    const main_color: vaxis.Color = switch(model.state) {
        .operation => .{ .index = 117 },
        .argument => .{ .index = 204 },
        else => unreachable
    };
    
    const prefix_length = blk: {
        var counter: u16 = 0;
        var iter = vaxis.unicode.graphemeIterator(prefix);
        while (iter.next()) |_| : (counter += 1) { }
        break :blk counter;
    };

    const prefix_win = window.child(.{
        .width = prefix_length,
    });

    const context_win = window.child(.{
        .width = window.width / 4,
        .x_off = window.width - (window.width / 4)
    });
    const input_win = window.child(.{
        .width = window.width -| prefix_length -| (window.width / 4),
        .x_off = prefix_length
    });

    

    _ = prefix_win.print(&.{
        .{ .text = prefix, .style = .{ .fg = main_color } }
    }, .{ });

    if(model.text_input.buf.realLength() == 0) {
        const placeholder = switch(model.state) {
            .operation => "...",
            .argument => |index| if(model.operations[index].argument == .optional) "optional argument" else "argument",
            else => unreachable
        };

        _ = input_win.print(&.{
            .{ .text = placeholder, .style = .{ .fg = .{ .index = 242 } } }
        }, .{ });

        input_win.showCursor(0, 0);
    } else {
        const style: vaxis.Style = switch(model.state) {
            else => .{ },
            .operation => blk: {
                var valid: bool = model.text_input.buf.realLength() == 0;
                for(model.operations) |op| {
                if(!std.mem.startsWith(u8, op.sequence, model.text_input.buf.firstHalf()))
                        continue;

                    valid = true;
                    break;
                }

                break :blk if(valid) .{ } else .{
                    .ul = .{ .index = 1 },
                    .ul_style = .curly,
                };
            }
        };

        model.text_input.drawWithStyle(input_win, style);
    }

    switch(model.state) {
        .operation => {
            var offset: u16 = 0;
            for(0..model.match_count) |i| {
                const op = model.operations[model.matches[i]];

                const style: vaxis.Style = .{
                    //.ul = .{ .index = 11 },
                    //.ul_style = .single
                    .fg = .{ .index = 242 }
                };

                const r = context_win.print(&.{
                    .{ .text = op.sequence, .style = style }
                }, .{ .col_offset = offset, .wrap = .none });
                offset = r.col + 1;
            }
        },
        .argument => |index| blk: {

            const style: vaxis.Style = .{
                    //.ul = .{ .index = 11 },
                    //.ul_style = .single
                    .fg = .{ .index = 242 }
                };

            const op = model.operations[index];
            const r = context_win.print(&.{
                //.{ .text = "\u{f4b5} " },
                .{ .text = op.sequence, .style = style }
            }, .{ });

            if(op.description == null)
                break :blk;
        
            const offset = r.col + 3; // space + dot + space
            

            const remaining_width = context_win.width -| offset;
            if(remaining_width == 0)
                break :blk;

            const description_length = cnt: {
                var counter: u16 = 0;
                var iter = vaxis.unicode.graphemeIterator(op.description.?);
                while (iter.next()) |_| : (counter += 1) { }
                break :cnt counter;
            };
       
            if(description_length <= remaining_width)
                _ = context_win.print(&.{
                    .{ .text = "\u{2022} ", .style = style },
                    .{ .text = op.description.?, .style = style}
                }, .{ .col_offset = offset - 2 })
            else if(remaining_width >= 3) {
                _ = context_win.print(&.{
                    .{ .text = op.description.?, .style = style }
                }, .{ .col_offset = offset });
                _ = context_win.print(&.{
                    .{ .text = "\u{2022} ", .style = style, },
                    .{ .text = "..", .style = style }
                }, .{ .col_offset = offset - 2 + remaining_width - 2});
            }
        },
        else => { }
    }
}
