pub const sdl = @cImport(@cInclude("SDL3/SDL.h"));
const glad = @cImport(@cInclude("glad/glad.h"));
const std = @import("std");

pub const Window = ?*sdl.SDL_Window;
pub const Context = sdl.SDL_GLContext;
pub const Event = sdl.SDL_Event;

pub inline fn init() !void {
    return if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO)) error.SDLInit else void{};
}

pub inline fn quit() void {
    sdl.SDL_Quit();
}

pub inline fn createWindow(width: c_int, height: c_int, title: [*c]const u8, flags: u64) !Window {
    const window = sdl.SDL_CreateWindow(title, width, height, @intCast(flags));
    return window orelse error.WindowCreate;
}

pub inline fn glSwapWindow(window: Window) void {
    _ = sdl.SDL_GL_SwapWindow(window);
}

pub inline fn destroyWindow(window: Window) void {
    sdl.SDL_DestroyWindow(window);
}

pub inline fn getWindowFromID(id: u32) Window {
    return sdl.SDL_GetWindowFromID(id);
}
pub inline fn getWindowFromEvent(event: [*c]const Event) Window {
    return sdl.SDL_GetWindowFromEvent(event);
}

pub inline fn pollEvent(event: *Event) bool {
    return sdl.SDL_PollEvent(event);
}

pub inline fn createContext(window: Window) !Context {
    std.debug.assert(window != null);
    const context = sdl.SDL_GL_CreateContext(window);

    return context orelse error.ContextCreate;
}

pub inline fn makeCurrent(window: Window, context: Context) !void {
    return if (!sdl.SDL_GL_MakeCurrent(window, context)) error.Unknown else void{};
}

pub inline fn destroyContext(context: Context) void {
    _ = sdl.SDL_GL_DestroyContext(context);
}

pub inline fn getProcAddressFn() (*const fn ([*c]const u8) sdl.SDL_FunctionPointer) {
    return @ptrCast(&sdl.SDL_GL_GetProcAddress);
}

pub inline fn gladInit() !void {
    if (glad.gladLoadGLLoader(@ptrCast(getProcAddressFn())) == 0) {
        return error.ContextLoad;
    }
}

pub const GLParam = enum(c_int) {
    ProfileCore = sdl.SDL_GL_CONTEXT_PROFILE_CORE,
    ProfileCompat = sdl.SDL_GL_CONTEXT_PROFILE_COMPATIBILITY,
    ProfileES = sdl.SDL_GL_CONTEXT_PROFILE_ES,
    _,
};

pub const GLHint = enum(c_uint) {
    ContextVersionMajor = sdl.SDL_GL_CONTEXT_MAJOR_VERSION,
    ContextVersionMinor = sdl.SDL_GL_CONTEXT_MINOR_VERSION,
    ContextProfile = sdl.SDL_GL_CONTEXT_PROFILE_MASK,
    ContextShare = sdl.SDL_GL_SHARE_WITH_CURRENT_CONTEXT,
    _,
};

pub const EventType = enum(c_int) {
    Quit = sdl.SDL_EVENT_QUIT,
    KeyDown = sdl.SDL_EVENT_KEY_DOWN,
    KeyUp = sdl.SDL_EVENT_KEY_UP,
    MouseUp = sdl.SDL_EVENT_MOUSE_BUTTON_UP,
    MouseDown = sdl.SDL_EVENT_MOUSE_BUTTON_DOWN,
    MouseWheel = sdl.SDL_EVENT_MOUSE_WHEEL,
    MouseMove = sdl.SDL_EVENT_MOUSE_MOTION,
    WindowOpened = sdl.SDL_EVENT_WINDOW_SHOWN,
    WindowClosed = sdl.SDL_EVENT_WINDOW_CLOSE_REQUESTED,
    WindowEnterFocus = sdl.SDL_EVENT_WINDOW_FOCUS_GAINED,
    WindowExitFocus = sdl.SDL_EVENT_WINDOW_FOCUS_LOST,
    WindowResized = sdl.SDL_EVENT_WINDOW_RESIZED,
    WindowMoved = sdl.SDL_EVENT_WINDOW_MOVED,
    WindowMouseEnter = sdl.SDL_EVENT_WINDOW_MOUSE_ENTER,
    WindowMouseExit = sdl.SDL_EVENT_WINDOW_MOUSE_LEAVE,
    // TODO: Add More Event Types Here

    fn getOrdinal(val: c_int) ?usize {
        const info = @typeInfo(@This()).@"enum";

        inline for (info.fields, 0..) |field, ordinal| {
            if (@as(c_int, @intCast(field.value)) == val) {
                return ordinal;
            }
        }

        return null;
    }

    fn getVal(ordinal: usize) ?c_int {
        const info = @typeInfo(@This()).@"enum";

        inline for (info.fields, 0..) |field, ord| {
            if (ord == ordinal) {
                return field.value;
            }
        }

        return null;
    }
};
const EventCount = @typeInfo(EventType).@"enum".fields.len;

pub const EventDispatcher = struct {
    pub const EventError = error{
        Unknown,
        EventListenerPoolIsFull,
        UnknownEvent,
    };

    pub const EventListener = ?*const fn (context: *anyopaque, event: Event) void;
    const MaxEventListenersPerPool = 8;
    const ListenerPool = [MaxEventListenersPerPool]EventListener;

    listeners: [EventCount]ListenerPool = [_]ListenerPool{[_]EventListener{null} ** MaxEventListenersPerPool} ** EventCount,

    pub const default = @This(){};

    pub fn register(this: *@This(), eventType: EventType, listener: EventListener) EventError!void {
        const id: usize = EventType.getOrdinal(@intFromEnum(eventType)) orelse return EventError.UnknownEvent;

        if (id >= this.listeners.len) return EventError.UnknownEvent;

        for (0..this.listeners[id].len) |slot| {
            if (this.listeners[id][slot] == null) {
                this.listeners[id][slot] = listener;
                return;
            }
        }

        return EventError.EventListenerPoolIsFull;
    }

    pub fn remove(this: *@This(), eventType: EventType, listener: EventListener) EventError!void {
        if (listener == null) return;

        const id: usize = EventType.getOrdinal(@intFromEnum(eventType)) orelse return EventError.UnknownEvent;
        if (id >= this.listeners.len) return EventError.UnknownEvent;

        for (0..this.listeners[id].len) |slot| {
            if (this.listeners[id][slot] == listener) {
                this.listeners[id][slot] = null;
                return;
            }
        }
    }

    pub fn fireEvent(this: *@This(), event: Event, context: *anyopaque) EventError!void {
        const eventType = EventType.getOrdinal(@intCast(event.type)) orelse return EventError.UnknownEvent;
        if (eventType >= this.listeners.len) unreachable; // this branch should be caught with the previous line

        const pool = this.listeners[eventType];

        for (pool) |dispatch| {
            if (dispatch) |func| {
                func(context, event);
            }
        }
    }
};

pub fn hasFocus(window: Window) bool {
    const flags = sdl.SDL_GetWindowFlags(window);

    return (flags & sdl.SDL_WINDOW_INPUT_FOCUS) != 0;
}

pub inline fn requestFocus(window: Window) void {
    _ = sdl.SDL_RaiseWindow(window);
}

pub inline fn glHint(hint: GLHint, param: GLParam) void {
    _ = sdl.SDL_GL_SetAttribute(@intFromEnum(hint), @intFromEnum(param));
}

pub inline fn glClearColor(r: f32, g: f32, b: f32, a: f32) void {
    glad.glClearColor(r, g, b, a);
}

pub inline fn glClear(bufferMask: c_uint) void {
    glad.glClear(bufferMask);
}

pub inline fn report(err: anyerror) void {
    std.debug.print("SDL_Error[{}]: {s}\n", .{ err, sdl.SDL_GetError() });
}

pub const GLBuffers = struct {
    pub const Color = glad.GL_COLOR_BUFFER_BIT;
    pub const Depth = glad.GL_DEPTH_BUFFER_BIT;
    pub const Both = glad.GL_COLOR_BUFFER_BIT | glad.GL_DEPTH_BUFFER_BIT;
};

pub inline fn glViewport(x: i32, y: i32, width: i32, height: i32) void {
    glad.glViewport(x, y, width, height);
}
