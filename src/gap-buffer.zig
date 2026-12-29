const std = @import("std");

buffer: []u8,
cursor: usize,
gap: usize,

const block_size = 4;
pub fn init(allocator: std.mem.Allocator) !@This() {
    return .{
        .buffer = try allocator.alloc(u8, block_size),
        .cursor = 0,
        .gap = block_size,
    };
}

pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
    allocator.free(self.buffer);
}

fn growIfNeeded(self: *@This(), allocator: std.mem.Allocator) !void {
    if(self.gap != 0) return;

    const new_buffer = try allocator.alloc(u8, self.buffer.len + block_size);
    errdefer allocator.free(new_buffer);

    @memcpy(new_buffer[0..self.cursor], self.buffer[0..self.cursor]);
    @memcpy(new_buffer[new_buffer.len - (self.buffer.len - self.cursor)..], self.buffer[self.cursor..]);

    allocator.free(self.buffer);
    self.buffer = new_buffer;
    self.gap = block_size;
}

pub fn add(self: *@This(), allocator: std.mem.Allocator, char: u8) !void {
    try self.growIfNeeded(allocator);
    
    self.buffer[self.cursor] = char;
    self.cursor += 1;
    self.gap -= 1;
}

pub fn removeBefore(self: *@This()) void {
    if(self.cursor == 0) return;

    var amount: usize = 1;
    for(1..4) |n| {
        const offset: usize = 3 - n;
        if(self.cursor -| offset == 0) continue;
        const len = std.unicode.utf8ByteSequenceLength(self.buffer[self.cursor - 1 - offset]) catch continue;
        amount = len;
        break;
    }

    self.cursor -= amount;
    self.gap += amount;
}

pub fn removeNext(self: *@This()) void {
    const a = self.ahead();
    if(a == 0) return;


    const len = std.unicode.utf8ByteSequenceLength(self.buffer[self.cursor + self.gap]) catch 1;
    self.gap += len;
}

pub fn moveTo(self: *@This(), position: usize) void {
    const pos = if(position > self.length()) self.length() else position;
    if(pos > self.cursor)
        self.moveRight(pos - self.cursor)
    else self.moveLeft(self.cursor - pos);
}


pub fn moveLeft(self: *@This(), distance: usize) void {
    const d = if(distance > self.cursor) self.cursor else distance;
    if(d == 0) return;

    if(self.gap > 0)
        @memcpy(
            self.buffer[self.cursor + self.gap - d..self.cursor + self.gap],
            self.buffer[self.cursor - d..self.cursor]);
    self.cursor -= d;
}

pub fn moveRight(self: *@This(), distance: usize) void {
    const d = if(distance > self.ahead()) self.ahead() else distance;
    if(d == 0) return;

    if(self.gap > 0)
        @memcpy(
            self.buffer[self.cursor..self.cursor + d],
            self.buffer[self.cursor + self.gap..self.cursor + self.gap + d]);

    self.cursor += d;
}

pub fn toOwnedSlice(self: *@This(), allocator: std.mem.Allocator) ![]const u8 {
    const r = try allocator.alloc(u8, self.length());
    errdefer allocator.free(r);

    if(self.cursor > 0)
        @memcpy(r[0..self.cursor], self.buffer[0..self.cursor]);

    if(self.ahead() > 0)
        @memcpy(r[self.cursor..], self.buffer[self.cursor+self.gap..]);

    const new_buffer = try allocator.alloc(u8, block_size);
    allocator.free(self.buffer);
    self.buffer = new_buffer;
    self.gap = self.buffer.len;
    self.cursor = 0;

    return r;
}

pub fn reset(self: *@This(), allocator: std.mem.Allocator) !void {
    const new_buffer = try allocator.alloc(u8, block_size);
    allocator.free(self.buffer);
    self.buffer = new_buffer;
    self.gap = self.buffer.len;
    self.cursor = 0;
}
pub fn ahead(self: *@This()) usize {
    return self.buffer.len - self.cursor - self.gap;

}

pub fn length(self: *@This()) usize {
    return self.buffer.len - self.gap;
}
