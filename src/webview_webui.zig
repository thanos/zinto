const std = @import("std");
const webui = @import("webui");
const zassets = @import("zinto_assets");

var request_count = std.atomic.Value(u32).init(0);

/// WebUI-backed webview adapter.
///
/// This backend serves the built frontend over WebUI's internal web server,
/// avoiding `file://` rendering pitfalls.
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

    window: webui,

    pub fn init(alloc: std.mem.Allocator, opts: AppOptions) !App {
        var w = webui.newWindow();

        // Best-effort window sizing; actual size is browser/webview dependent.
        w.setSize(opts.width, opts.height);
        w.setCenter();
        w.setResizable(true);
        w.setKiosk(false);
        w.setFrameless(false);
        return .{
            .alloc = alloc,
            .opts = opts,
            .window = w,
        };
    }

    pub fn deinit(self: *App) void {
        self.window.destroy();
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

    pub fn run(self: *App) !void {
        // WebUI expects a file name (resolved relative to root folder) or an HTML string.
        // We provide an in-memory file handler backed by the embedded asset map, so
        // we don't rely on filesystem paths at all.
        self.window.setFileHandler(serveFile);

        // Ensure the window can be closed and that `webui.wait()` unblocks.
        self.window.setCloseHandlerWv(struct {
            fn onClose(_: usize) bool {
                webui.exit();
                return true;
            }
        }.onClose);

        const index_z: [:0]const u8 = "index.html\x00";
        try self.window.showWv(index_z);

        // Blocks until all windows are closed.
        webui.wait();
    }
};

fn serveFile(filename: []const u8) ?[]const u8 {
    const n = request_count.fetchAdd(1, .monotonic);
    if (n < 20) {
        std.debug.print("webui file handler: {s}\n", .{filename});
    }

    // WebUI gives filenames like "index.html" or "/_app/...".
    var path_buf: [1024]u8 = undefined;
    const path = blk: {
        if (filename.len == 0 or std.mem.eql(u8, filename, "/")) break :blk "/index.html";
        if (filename[0] == '/') break :blk filename;
        // prefix with '/'
        const needed = filename.len + 1;
        if (needed > path_buf.len) return null;
        path_buf[0] = '/';
        @memcpy(path_buf[1..needed], filename);
        break :blk path_buf[0..needed];
    };

    if (zassets.resolve(path)) |asset| {
        return buildHttpResponse(asset.mime, asset.bytes);
    }

    // SPA fallback: only for "route-like" paths (no extension).
    if (!std.mem.containsAtLeast(u8, path, 1, ".")) {
        if (zassets.resolve("/200.html")) |fb| return buildHttpResponse(fb.mime, fb.bytes);
    }

    if (n < 20) std.debug.print("webui file handler: MISS {s}\n", .{path});
    return null;
}

fn buildHttpResponse(content_type: []const u8, body: []const u8) ?[]const u8 {
    // WebUI expects "full HTTP header and body". We allocate and intentionally leak
    // for demo simplicity (WebUI will not free this memory for us).
    const gpa = std.heap.c_allocator;
    const header = std.fmt.allocPrint(
        gpa,
        "HTTP/1.1 200 OK\r\nContent-Type: {s}\r\nContent-Length: {d}\r\n\r\n",
        .{ content_type, body.len },
    ) catch return null;
    const out = gpa.alloc(u8, header.len + body.len) catch return null;
    @memcpy(out[0..header.len], header);
    @memcpy(out[header.len..], body);
    return out;
}

