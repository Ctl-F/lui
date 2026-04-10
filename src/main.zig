const std = @import("std");
const lui = @import("lui");

const Context = struct {
    run: bool = true,
};

var gpa = std.heap.DebugAllocator(.{}).init;
pub fn main() !void {
    const allocator = gpa.allocator();

    var ui = lui.init(.{
        .maxWindowCount = .None,
        .backend = lui.BackendInfo{
            .openGl = .{
                .major = 3,
                .minor = 3,
                .profile = .Core,
            },
        },
        .allocator = allocator,
    }) catch |err| {
        return try lui.report(err);
    };

    const window = ui.createWindow(.{
        .width = 800,
        .height = 600,
        .title = "FirstWindow",
        .flags = 0,
    }) catch |err| {
        return try lui.report(err);
    };

    const window2 = ui.createWindow(.{
        .width = 200,
        .height = 600,
        .title = "Second window",
        .flags = 0,
    }) catch |err| {
        return try lui.report(err);
    };

    var context: Context = .{};
    var dispatch = lui.sdl.EventDispatcher.default;

    try dispatch.register(.Quit, &onQuit);

    while (context.run) {
        var event: lui.sdl.Event = undefined;
        while (lui.sdl.pollEvent(&event)) {
            std.debug.print("Event: {}\n", .{event.type});

            dispatch.fireEvent(event, &context) catch {};
        }
        ui.beginWindow(window);

        ui.presentWindow(window);
        ui.beginWindow(window2);

        ui.presentWindow(window2);
    }
}

fn onQuit(context: *anyopaque, event: lui.sdl.Event) void {
    const ctx: *Context = @ptrCast(@alignCast(context));

    _ = event;
    ctx.run = false;
}
