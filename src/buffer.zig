const std = @import("std");

const block_size = 4;
pub fn For(comptime T: type) type {
    return struct {
        slice: []T,
        cursor: usize,
        gap: usize,

        pub fn init(allocator: std.mem.Allocator) !@This() {
            return .{
                .slice = try allocator.alloc(T, block_size),
                .cursor = 0,
                .gap = block_size,
            };
        }

        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            allocator.free(self.slice);
        }

        pub fn growIfNeeded(self: *@This(), allocator: std.mem.Allocator) !void {
            if(self.gap != 0) return;

            const new_slice = try allocator.alloc(T, self.slice.len + block_size);
            errdefer allocator.free(new_slice);

            @memcpy(new_slice[0..self.cursor], self.slice[0..self.cursor]);
            @memcpy(new_slice[new_slice.len - (self.slice.len - self.cursor)..], self.slice[self.cursor..]);

            allocator.free(self.slice);
            self.slice = new_slice;
            self.gap = block_size;
        }

        pub fn insert(self: *@This(), allocator: std.mem.Allocator, item: T) !void {
            try self.growIfNeeded(allocator);

            self.slice[self.cursor] = item;
            self.cursor += 1;
            self.gap -= 1;
        }

        pub fn removeNext(self: *@This(), count: usize) void {
            const a = self.ahead();
            const c = if(count > a) a else count;

            self.gap += c;
        }

        pub fn removePrevious(self: *@This(), count: usize) void {
            const c = if(count > self.cursor) self.cursor else count;

            self.cursor -= c;
            self.gap += c;
        }

        pub fn moveTo(self: *@This(), position: usize) void {
            if(position > self.cursor)
                self.moveForward(position - self.cursor)
            else
                self.moveBackward(self.cursor - position);
        }

        pub fn moveForward(self: *@This(), distance: usize) void {
            const a = self.ahead();
            const d = if(distance > a) a else distance;

            if(d == 0) return;

            if(self.gap > 0)
                @memcpy(
                    self.slice[self.cursor..self.cursor + d],
                    self.slice[self.cursor + self.gap..self.cursor + self.gap + d]);

            self.cursor += d;
        }

        pub fn moveBackward(self: *@This(), distance: usize) void {
            const d = if(distance > self.cursor) self.cursor else distance;
        
            if(d == 0) return;

            if(self.gap > 0)
                @memcpy(
                    self.slice[self.cursor + self.gap - d..self.cursor + self.gap],
                    self.slice[self.cursor - d..self.cursor]);

            self.cursor -= d;
        }

        pub fn toOwnedSlice(self: *@This(), allocator: std.mem.Allocator) ![]const u8 {
            const r = try allocator.alloc(T, self.length());
            errdefer allocator.free(r);

            if(self.cursor > 0)
                @memcpy(r[0..self.cursor], self.slice[0..self.cursor]);

            if(self.ahead() > 0)
                @memcpy(r[self.cursor..], self.slice[self.cursor+self.gap..]);

            const new_slice = try allocator.alloc(T, block_size);
            allocator.free(self.slice);
            self.slice = new_slice;
            self.gap = self.slice.len;
            self.cursor = 0;

            return r;
        }

        // Cannot fail if allocator is null
        pub fn reset(self: *@This(), allocator: ?std.mem.Allocator) !void {
            if(allocator) |a| {
                const new_slice = try a.alloc(T, block_size);
                a.free(self.slice);
                self.slice = new_slice;
            }

            self.gap = self.slice.len;
            self.cursor = 0;
        }

        pub inline fn ahead(self: *@This()) usize {
            return self.slice.len - self.cursor - self.gap;
        }
        
        pub inline fn length(self: *@This()) usize {
            return self.slice.len - self.gap;
        }
    };
}

