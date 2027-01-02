const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");

const mibu = @import("mibu");
const internals = @import("internals.zig");
const Terminal = @import("terminal.zig");

const log = std.log.scoped(.ergo_ops);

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

pub const Config = struct {

};

pub fn query(comptime T: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    operations: []const Operation(T),
    config: ?void,
    title: ?[]const u8,
    context: ?[]const u8) !?Result(T) {

    _ = config;
    _ = title;
    _ = context;

    if(operations.len == 0) return null;

    // TODO: Handle unicode characters
    // TODO: Maybe just don't allow unicode characters?
    for(operations) |op| {
        if(std.mem.containsAtLeastScalar(u8, op.sequence, '/', 1))
            return error.InvalidCharacter;
    }

    const provider = internals.Provider.from(T, &operations);

    var buffer: [1024]u8 = undefined;

    var terminal: Terminal = try .init(io, &buffer);
    defer terminal.deinit(io);

    // TODO: Move this to terminal
    const writer = &terminal.writer.interface;
    
    if (builtin.os.tag == .windows) {
        try mibu.enableWindowsVTS(terminal.tty.handle);
    }

    var raw_term = try mibu.term.enableRawMode(terminal.tty.handle);
    defer raw_term.disableRawMode() catch log.err("Failed to disable raw mode", .{});

    defer writer.flush() catch {};

    // Bracketed paste
    if(!(try mibu.events.queryModeWithTimeout(io, terminal.tty, writer, 2004, 200)).supported())
        return error.TerminalNotSupported;

    try mibu.term.enableBracketedPaste(writer);
    defer mibu.term.disableBracketedPaste(writer) catch log.err("Failed to disable bracketed paste", .{});


    // In-band resize paste
    if(!(try mibu.events.queryModeWithTimeout(io, terminal.tty, writer, 2048, 200)).supported())
        return error.TerminalNotSupported;

    try mibu.term.enableInBandResize(writer);
    defer mibu.term.disableInBandResize(writer) catch log.err("Failed to disable in-band resize", .{});

    // Synchronized output
    if(!(try mibu.events.queryModeWithTimeout(io, terminal.tty, writer, 2026, 200)).supported())
        return error.TerminalNotSupported;

    try writer.print("{s}", .{mibu.utils.enable_mouse_tracking});
    defer writer.print("{s}", .{mibu.utils.disable_mouse_tracking}) catch log.err("Failed to disable mouse tracking", .{});
    
    const supports_kitty = try mibu.events.supportsKittyKeyboardWithTimeout(io, terminal.tty, writer, 1000);
    if (supports_kitty) try mibu.term.pushKittyKeyboard(writer, .{ .disambiguate = true, .report_events = true });
    defer if (supports_kitty) mibu.term.popKittyKeyboard(writer) catch {};

    var ctx: internals.Context = undefined;
    ctx.allocator = allocator;
    ctx.buffer = try .init(allocator);
    defer ctx.buffer.deinit(allocator);
    ctx.provider = provider;
    ctx.pasting = false;
    ctx.suggestions = .{
        .sorted = try allocator.alloc(usize, operations.len),
        .count = operations.len
    };

    defer allocator.free(ctx.suggestions.sorted);

    var mode: internals.Mode = .{ .operation = .{ } };

    while(true) {
        const next = try mibu.events.nextWithTimeout(io, terminal.tty, 200); //50 ms
        if(next == .timeout) continue;

        switch(next) {
            .paste_start => ctx.pasting = true,
            .paste_end => ctx.pasting = false,
            else => { }
        }

        const ret: internals.ModeReturn = switch(mode) {
            inline else => |*v| try v.*.update(&ctx, next), // Some next level jank
        };

        switch(ret) {
            .stay => { },
            .exit => |v| return if(v) |r| .{
                .index = r.index,
                .argument = r.argument,
                .userdata = operations[r.index].userdata,
            } else null,
            .mode => |m| {
                try ctx.buffer.reset(ctx.allocator);
                for(0..operations.len) |i| {
                    ctx.suggestions.sorted[i] = i;
                }
                ctx.suggestions.count = operations.len;
                mode = m;
            }
        }

        std.debug.print("{}\n\r", .{ mode });
    }

    return null;
}
