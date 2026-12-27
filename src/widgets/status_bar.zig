const std = @import("std");
const vaxis = @import("vaxis");

state: vaxis.Segment = .{ .text = "" },
context: []const vaxis.Segment = &.{},

pub fn draw(self: *@This(), window: vaxis.Window) void {
  
    const state_win = window.child(.{
        .width = @as(u16, @intCast(self.state.text.len)) + 4,
    });

    const context_win = window.child(.{
        .x_off = @as(u16, @intCast(self.state.text.len)) + 4,
        .width = window.width -| (@as(u16, @intCast(self.state.text.len)) + 2)
    });

    const state_dec_style: vaxis.Style = .{
        .fg = self.state.style.bg,
    };

    // TODO: Use state styling to determine color of decoration
    _ = state_win.print(&.{
        .{ .text = "\u{E0B2}", .style = state_dec_style }, .{ .text = " ", .style = self.state.style }, self.state, .{ .text = " ", .style = self.state.style },  .{ .text = "\u{E0B0}", .style = state_dec_style }
    }, .{ });

    var offset: u16 = 0;
    for(self.context) |context| {
        _ = context_win.print(&.{
            .{ .text = "\u{00B7}" }, context
        }, .{ .col_offset = offset });

        offset += @as(u16, @intCast(context.text.len)) + 1;
    }
}
