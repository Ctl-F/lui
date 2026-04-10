const std = @import("std");
pub const sdl = @import("lui/sdlNative.zig");
const sparseSet = @import("lui/sparseSet.zig");

const Lui = @This();

backend: BackendInfo,
initializedBackend: bool,
params: NativeInitParams,
windowBuffer: []WindowContext,
windows: []WindowContext,

pub fn Color(comptime channels: enum { RGB, RGBA }, comptime backing: enum { int8, int32, float32 }) type {
    const lowerType = switch (backing) {
        .int8 => u8,
        .int32 => u32,
        .float32 => f32,
    };

    const Col = switch (channels) {
        .RGB => struct {
            r: lowerType,
            g: lowerType,
            b: lowerType,
        },
        .RGBA => struct {
            r: lowerType,
            g: lowerType,
            b: lowerType,
            a: lowerType,
        },
    };

    return Col;
}

pub const ColorRGBA = Color(.RGBA, .float32);

pub const BackendInfo = union(enum) {
    openGl: OpenGL,

    pub const OpenGL = struct {
        major: u32,
        minor: u32,
        profile: enum { Core, Compat },

        fn focusWindow(window: WindowContext) !void {
            sdl.makeCurrent(window.window, window.context);
        }

        fn clearColor(color: ColorRGBA) !void {
            sdl.glClearColor(color.r, color.g, color.b, color.a);
            sdl.glClear(sdl.GLBuffers.Both);
        }

        fn swapWindow(window: WindowContext) !void {
            sdl.glSwapWindow(window.window);
        }
    };

    pub fn focusWindow(this: @This(), window: WindowContext) !void {
        switch (this) {
            .openGl => |gl| {
                return try gl.focusWindow(window);
            },
        }
    }
    pub fn clearColor(this: @This(), color: ColorRGBA) !void {
        switch (this) {
            .openGl => |gl| {
                return try gl.clearColor(color);
            },
        }
    }
    pub fn present(this: @This(), window: WindowContext) !void {
        switch (this) {
            .openGl => |gl| {
                gl.swapWindow(window);
                return;
            },
        }
    }
};

pub const Limit = enum(u16) {
    None = 0,
    _,
};

pub const WindowContext = struct {
    window: sdl.Window,
    context: sdl.Context,
};

pub const WindowHandle = usize;

pub const NativeInitParams = struct {
    maxWindowCount: Limit,
    backend: BackendInfo,
    allocator: std.mem.Allocator,
};

pub const ContextError = error{
    Unknown,
    SDLInit,
    WindowCreate,
    ContextCreate,
    InvalidConfig,
    ContextLoad,
    AllocationError,
};

pub fn init(params: NativeInitParams) ContextError!Lui {
    std.log.info("Lui.init with params: {}\n", .{params});

    try sdl.init();
    errdefer sdl.quit();

    const num: usize = if (params.maxWindowCount == .None) 1 else @intFromEnum(params.maxWindowCount);
    const windowPool = params.allocator.alloc(WindowContext, num) catch return error.AllocationError;

    errdefer params.allocator.free(windowPool);

    return Lui{
        .backend = params.backend,
        .params = params,
        .windowBuffer = windowPool,
        .initializedBackend = false,
        .windows = &.{},
    };
}

pub fn report(err: anyerror) !void {
    std.log.err("Error reported: {}\n", .{err});
    sdl.report(err);
    return err;
}

pub const WindowCreateInfo = struct {
    title: [*c]const u8,
    width: u32,
    height: u32,
    flags: u64,
};

fn resizeWindowBuffer(this: *Lui) !void {
    std.debug.assert(this.params.maxWindowCount == .None);

    const buffer = this.params.allocator.alloc(WindowContext, this.windowBuffer.len * 2) catch return error.AllocationError;
    errdefer this.params.allocator.free(buffer);

    @memcpy(buffer[0..this.windowBuffer.len], this.windowBuffer);

    this.params.allocator.free(this.windowBuffer);
    this.windowBuffer = buffer;
}

fn findNewWindowSlot(this: *Lui) ?WindowHandle {
    const next = this.windows.len;

    if (next >= this.windowBuffer.len) {
        if (this.params.maxWindowCount == .None) {
            this.resizeWindowBuffer() catch return null;

            return this.findNewWindowSlot();
        } else {
            return null;
        }
    }

    this.windows = this.windowBuffer[0 .. next + 1];
    return next;
}

pub fn createWindow(this: *Lui, info: WindowCreateInfo) !WindowHandle {
    const slot = this.findNewWindowSlot();
    if (slot == null) return error.WindowCreate;

    if (!this.initializedBackend) {
        try initBackend(this.params.backend);
        this.initializedBackend = true;
    }

    var flags = info.flags;

    if (this.params.backend == .openGl) {
        flags |= sdl.sdl.SDL_WINDOW_OPENGL;
    }

    const win = try sdl.createWindow(@intCast(info.width), @intCast(info.height), info.title, @intCast(flags));
    errdefer sdl.destroyWindow(win);

    const context = try sdl.createContext(win);
    errdefer sdl.destroyContext(context);

    try sdl.makeCurrent(win, context);
    try sdl.gladInit();

    this.windows[slot.?] = .{
        .window = win,
        .context = context,
    };

    return slot.?;
}

fn initBackend(backendInfo: BackendInfo) !void {
    switch (backendInfo) {
        .openGl => |gl| return try initBackendOpenGL(gl),
        //else => unreachable,
    }
    unreachable;
}

fn initBackendOpenGL(glInfo: BackendInfo.OpenGL) !void {
    sdl.glHint(.ContextVersionMajor, @enumFromInt(glInfo.major));
    sdl.glHint(.ContextVersionMinor, @enumFromInt(glInfo.minor));
    //sdl.glHint(.ContextShare, @enumFromInt(1));

    sdl.glHint(.ContextProfile, switch (glInfo.profile) {
        .Core => sdl.GLParam.ProfileCore,
        .Compat => sdl.GLParam.ProfileCompat,
    });
}

pub fn beginWindow(this: *Lui, handle: WindowHandle) void {
    const window = this.getWindow(handle);

    sdl.makeCurrent(window.window, window.context) catch |err| {
        report(err) catch unreachable;
    };
}

pub fn clearWindow(this: *Lui, color: ColorRGBA) void {
    _ = this;

    sdl.glClearColor(color.r, color.g, color.b, color.a);
    sdl.glClear(sdl.GLBuffers.Both);
}

pub fn presentWindow(this: *Lui, handle: WindowHandle) void {
    const window = this.getWindow(handle);
    _ = sdl.glSwapWindow(window.window);
}

pub fn getWindow(this: *Lui, handle: WindowHandle) WindowContext {
    return this.windows[handle];
}

test {
    std.testing.refAllDecls(sparseSet);
}
