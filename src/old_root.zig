const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");

const mibu = @import("mibu");

const log = std.log.scoped(.ergo_ops);


pub fn Operation(comptime T: type) type {
    return struct {
        userdata: T = if(T == void) .{} else undefined,
        sequence: []const u8,
        description: ?[]const u8 = null,
        argument: ArgumentRequirement = .none
    };
}

const MinimalOperation = struct {
    sequence: []const u8,
    description: ?[]const u8,
    argument: ArgumentRequirement = .none,
};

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

pub fn query(comptime T: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    operations: []const Operation(T),
    config: ?void,
    title: ?[]const u8,
    context: ?[]const u8) !?Result(T) {

    _ = config;
    if(operations.len == 0) return null;

    // TODO: Handle unicode characters
    for(operations) |op| {
        if(std.mem.containsAtLeastScalar(u8, op.sequence, '/', 1))
            return error.InvalidCharacter;
    }

    
    std.debug.print("{}", .{ provider.get(0) });
    if(true)
        return null;

    var out_buffer: [1024]u8 = undefined;
    var in_buffer: [1024]u8 = undefined;

    const tty = try std.Io.Dir.openFileAbsolute(
        io,
        "/dev/tty",
        .{ .mode = .read_write },
    );
    defer tty.close(io);

    var writer_impl = tty.writer(io, &out_buffer);
    var reader_impl = tty.reader(io, &in_buffer);

    const writer = &writer_impl.interface;
    const reader = &reader_impl.interface;

    if (builtin.os.tag == .windows) {
        try mibu.enableWindowsVTS(tty.handle);
    }

    var raw_term = try mibu.term.enableRawMode(tty.handle);
    defer raw_term.disableRawMode() catch log.err("Failed to disable raw mode", .{});

    defer writer.flush() catch {};

    // Bracketed paste
    if(!(try mibu.events.queryModeWithTimeout(io, tty, writer, 2004, 200)).supported())
        return error.TerminalNotSupported;

    try mibu.term.enableBracketedPaste(writer);
    defer mibu.term.disableBracketedPaste(writer) catch log.err("Failed to disable bracketed paste", .{});


    // In-band resize paste
    if(!(try mibu.events.queryModeWithTimeout(io, tty, writer, 2048, 200)).supported())
        return error.TerminalNotSupported;

    try mibu.term.enableInBandResize(writer);
    defer mibu.term.disableInBandResize(writer) catch log.err("Failed to disable in-band resize", .{});

    // Synchronized output
    if(!(try mibu.events.queryModeWithTimeout(io, tty, writer, 2026, 200)).supported())
        return error.TerminalNotSupported;

    try writer.print("{s}", .{mibu.utils.enable_mouse_tracking});
    defer writer.print("{s}", .{mibu.utils.disable_mouse_tracking}) catch log.err("Failed to disable mouse tracking", .{});
    
    const supports_kitty = try mibu.events.supportsKittyKeyboardWithTimeout(io, tty, writer, 1000);
    if (supports_kitty) try mibu.term.pushKittyKeyboard(writer, .{ .disambiguate = true, .report_events = true });
    defer if (supports_kitty) mibu.term.popKittyKeyboard(writer) catch {};


    var model: Model(T) = .{
        .state = .operation,
        .operations = operations,
        .buffer = try .init(allocator),
        .matches = try allocator.alloc(usize, operations.len),
        .match_count = 0,
        .selection = 0,
        .pasting = false,
        .title = title,
        .context = context,
    };


    defer model.buffer.deinit(allocator);
    defer allocator.free(model.matches);

    try mibu.term.beginSynchronizedUpdate(writer);
    try writer.print("\n", .{ });
    defer {
        writer.print("\n\r", .{ }) catch { };
        writer.flush() catch { };
    }
    try mibu.cursor.goUp(writer, 1);
    try mibu.cursor.save(writer);
   
    try mibu.term.endSynchronizedUpdate(writer);
   
    try writer.flush();
    try draw(T, &model, writer, reader, try mibu.term.getSize(tty.handle));

    while(true) {
        const next = try mibu.events.nextWithTimeout(io, tty, 200); //50 ms
        if(next == .timeout) continue;
 
        const new_state = try handleEvent(T, &model, next, allocator);
        if(@as(std.meta.Tag(State(T)), model.state) != @as(std.meta.Tag(State(T)), new_state)) {
            switch(new_state) {
                .operation => {
                    try model.buffer.reset(allocator);
                },
                .argument => {
                    try model.buffer.reset(allocator);
                },
                .exit => |v| return v
            }
        }

        model.state = new_state;

        const size = try mibu.term.getSize(tty.handle);
        try draw(T, &model, writer, reader, size);
    }

    return null;
}


fn handleEvent(comptime T: type, model: *Model(T), event: mibu.events.Event, allocator: std.mem.Allocator) !State(T) {
    switch(event) {
        .key => |key| key: {
            if(key.event == .release) break :key;

            if(key.code == .esc)
                if(model.state == .operation)
                    return .{ .exit = null }
                else return .operation;
            
            switch(model.state) {
                .operation => {
                    try handleTextEvent(T, model, event, true, allocator);

                    const buffer = model.buffer.buffer[0..model.buffer.cursor];

                    for(model.operations, 0..) |*operation, i| {

                        if(!std.mem.eql(u8, buffer, operation.sequence))
                            continue;

                        if(operation.argument == .none)
                            return .{ .exit = .{ .userdata = operation.userdata, .index = i, .argument = null }};

                        return .{ .argument = i };
                    }

                },
                .argument => |index| {
                    if(key.code != .enter) {
                        try handleTextEvent(T, model, event, false, allocator);
                        break: key;
                    }

                    const op = model.operations[index];

                    if(op.argument == .optional) 
                        return .{
                            .exit = .{
                                .index = index,
                                .userdata = op.userdata,
                                .argument = if(model.buffer.length() > 0) try model.buffer.toOwnedSlice(allocator) else null
                            }
                        };

                    if(model.buffer.length() > 0)
                        return .{
                            .exit = .{
                                .index = index,
                                .userdata = op.userdata,
                                .argument = try model.buffer.toOwnedSlice(allocator)
                            }
                        };
                },

                else => unreachable
            }
        },

        .paste_start => model.pasting = true,
        .paste_end => model.pasting = false,
        else => { }
    }

    return model.state;
}

fn handleTextEvent(comptime T: type, model: *Model(T), event: mibu.events.Event, oneshot: bool, allocator: std.mem.Allocator) !void {

    switch(event) {
        .key => |key| { 
            if(oneshot and model.pasting) return;
            if((key.code == .backspace and key.mods.ctrl)
                or (oneshot and key.code == .backspace)) {
                
                try model.buffer.reset(allocator);
                return;
            }

            if(key.mods.alt or key.mods.ctrl or key.mods.super or key.mods.hyper or key.mods.meta)
                return;
            
            if(oneshot and key.code != .char)
                return;

            switch(key.code) {
                .left => model.buffer.moveLeft(1),
                .right => model.buffer.moveRight(1),
                .home => model.buffer.moveTo(0),
                .end => model.buffer.moveTo(model.buffer.length()),
                .backspace => model.buffer.removeBefore(),
                .delete => model.buffer.removeNext(),
                .char => |char| {
                    var buf: [4]u8 = undefined;
                    const len = try std.unicode.utf8Encode(char, &buf);
                    for(buf[0..len]) |u| {
                        try model.buffer.add(allocator, u);
                    }

                },
                else => { }
            }
        },
        else => { }
    }
}

fn draw(comptime T: type, model: *Model(T), writer: *Io.Writer, reader: *Io.Reader, size: mibu.term.TermSize) !void {

    defer writer.flush() catch { };
   try mibu.cursor.restore(writer);
   try mibu.term.beginSynchronizedUpdate(writer);
   defer mibu.term.endSynchronizedUpdate(writer) catch {};

    try mibu.cursor.restore(writer);
    const pos = try mibu.cursor.getPosition(reader, writer);
   try drawHeader(T, model, writer, pos, size.width); 
    try drawPrompt(T, model, writer);
}

fn drawHeader(comptime T: type, model: *Model(T), writer: *Io.Writer, position: mibu.cursor.Position, width: u16) !void {
    try mibu.cursor.goTo(writer, position.col, position.row);
    try mibu.color.fg256(writer, @enumFromInt(242));

    for(0..width) |_| {
        try writer.print("─", .{ });
    }

    if(model.title == null) return;
    //try mibu.cursor.restore(writer);
    try mibu.cursor.goTo(writer, position.col, position.row);
    try mibu.cursor.goRight(writer, 2);
    try mibu.color.fgDefault(writer);
    try writer.print(" {s} ", .{ model.title.? });
    
    if(model.context == null) return;
    try mibu.color.fg256(writer, @enumFromInt(242));
    try writer.print("\u{2022}", .{});
    try mibu.color.fgDefault(writer);
    try writer.print(" {s} ", .{ model.context.? });
}

fn drawPrompt(comptime T: type, model: *Model(T), writer: *Io.Writer) !void {
    try mibu.cursor.restore(writer);
    try mibu.cursor.goDown(writer, 1);
    try mibu.clear.screenFromCursor(writer);
    
    const prefix_color: mibu.color.Color = switch(model.state) {
        .operation => @enumFromInt(117),
        .argument => @enumFromInt(204),
        else => unreachable,
    };

    const prefix: []const u8 = switch(model.state) {
        .operation => " \u{f105} ",
        .argument => |index| if(model.operations[index].argument == .optional) " ~ " else " \u{f105} ",
        else => unreachable,
    };
    
    try mibu.color.fg256(writer, prefix_color);
    try writer.print("{s}", .{ prefix });
    try mibu.color.fgDefault(writer);
    try writer.print("{s}", .{ model.buffer.buffer[0..model.buffer.cursor] });
    try writer.print("{s}", .{ model.buffer.buffer[model.buffer.cursor+model.buffer.gap..]});

    if(model.buffer.cursor == model.buffer.length())
        return;

    try mibu.cursor.goLeft(writer, model.buffer.length() - model.buffer.cursor);
}
