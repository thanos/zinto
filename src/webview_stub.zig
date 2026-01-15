const std = @import("std");

/// Placeholder webview adapter so the project has a concrete contract to implement.
/// Swap this out with a real turf/webview implementation.
pub const Response = struct {
    status: u16 = 200,
    content_type: []const u8 = "text/plain; charset=utf-8",
    body: []const u8,
};

pub const AppOptions = struct {
    title: []const u8,
    width: u32,
    height: u32,
};

pub const ProtocolHandlerFn = *const fn (alloc: std.mem.Allocator, uri: []const u8) anyerror!Response;
pub const IpcHandlerFn = *const fn (alloc: std.mem.Allocator, msg: []const u8) anyerror![]u8;

pub const App = struct {
    alloc: std.mem.Allocator,
    opts: AppOptions,
    protocol_name: ?[]const u8 = null,
    protocol_handler: ?ProtocolHandlerFn = null,
    ipc_handler: ?IpcHandlerFn = null,
    start_url: ?[]const u8 = null,

    pub fn init(alloc: std.mem.Allocator, opts: AppOptions) !App {
        return .{ .alloc = alloc, .opts = opts };
    }

    pub fn deinit(self: *App) void {
        _ = self;
    }

    pub fn bindProtocol(self: *App, scheme: []const u8, handler: ProtocolHandlerFn) !void {
        self.protocol_name = scheme;
        self.protocol_handler = handler;
    }

    pub fn bindIpc(self: *App, handler: IpcHandlerFn) !void {
        self.ipc_handler = handler;
    }

    pub fn navigate(self: *App, url: []const u8) !void {
        self.start_url = url;
    }

    /// Runs a tiny in-process "simulated" loop:
    /// - fetches `zinto:///index.html` from the embedded assets handler
    /// - prints the first bytes
    /// This keeps the repo runnable in environments without an actual webview.
    pub fn run(self: *App) !void {
        std.debug.print("Zinto stub webview running: {s} ({d}x{d})\n", .{ self.opts.title, self.opts.width, self.opts.height });
        if (self.start_url) |u| std.debug.print("navigate: {s}\n", .{u});

        if (self.protocol_handler) |h| {
            const res = try h(self.alloc, "/index.html");
            defer self.alloc.free(res.body);
            std.debug.print("served {s} ({s}) bytes={d}\n", .{ "/index.html", res.content_type, res.body.len });
            const preview_len: usize = @min(res.body.len, 200);
            std.debug.print("{s}\n", .{res.body[0..preview_len]});
        } else {
            std.debug.print("no protocol handler bound\n", .{});
        }

        if (self.ipc_handler) |_| {
            std.debug.print("ipc bridge bound\n", .{});
        } else {
            std.debug.print("no ipc handler bound\n", .{});
        }
    }
};

