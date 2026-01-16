const std = @import("std");
const turf = @import("turf");
const zassets = @import("zinto_assets");

/// Turf-backed webview adapter.
///
/// Notes:
/// - Turf doesn't currently expose a custom URL scheme hook, so we materialize
///   embedded assets to a local directory and load `file://.../index.html`.
/// - IPC is plumbed through Turf's JS bridge by sending messages of type
///   `"zinto_ipc"` and receiving `"zinto_ipc_response"`.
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
    msg_queue: *turf.MessageQueue,
    window: turf.Window,
    // Asset extraction root (owned)
    assets_root: []u8,

    pub fn init(alloc: std.mem.Allocator, opts: AppOptions) !App {
        const title_z = try alloc.dupeZ(u8, opts.title);
        defer alloc.free(title_z);

        const msg_queue = try alloc.create(turf.MessageQueue);
        msg_queue.* = turf.MessageQueue.init(alloc);

        const win = try turf.Window.init(
            alloc,
            .{
                .geometry = .{
                    .x = 50,
                    .y = 50,
                    .width = @as(i32, @intCast(opts.width)),
                    .height = @as(i32, @intCast(opts.height)),
                },
                .title = title_z,
            },
            msg_queue,
        );

        const assets_root = try ensureAssetsOnDisk(alloc);

        return .{
            .alloc = alloc,
            .opts = opts,
            .msg_queue = msg_queue,
            .window = win,
            .assets_root = assets_root,
        };
    }

    pub fn deinit(self: *App) void {
        self.window.deinit();
        self.msg_queue.deinit();
        self.alloc.destroy(self.msg_queue);
        self.alloc.free(self.assets_root);
    }

    pub fn bindProtocol(self: *App, scheme: []const u8, handler: ProtocolHandlerFn) !void {
        self.protocol_name = scheme;
        self.protocol_handler = handler;
    }

    pub fn bindIpc(self: *App, handler: IpcHandlerFn) !void {
        self.ipc_handler = handler;
        // Surfaced to Turf so its platform backend can call into our dispatcher.
        // (Only used on platforms where Turf supports it.)
        self.window.platform.ipc_handler = handler;
    }

    pub fn navigate(self: *App, url: []const u8) !void {
        self.start_url = url;
    }

    pub fn run(self: *App) !void {
        // Create native window + inject turf JS bridge.
        self.window.createWindow();
        self.window.show();

        // Load our embedded frontend from disk.
        const index_path = try std.fs.path.join(self.alloc, &.{ self.assets_root, "index.html" });
        defer self.alloc.free(index_path);
        const index_path_z = try self.alloc.dupeZ(u8, index_path);
        defer self.alloc.free(index_path_z);
        try self.window.loadFile(index_path_z);

        // Start the webview event loop (blocks).
        try self.window.run();
    }
};

fn ensureAssetsOnDisk(alloc: std.mem.Allocator) ![]u8 {
    // Keep it stable and local to the repo (avoids OS temp permissions quirks).
    const root = try alloc.dupe(u8, ".zinto_assets");

    var root_dir = std.fs.cwd().makeOpenPath(root, .{}) catch |err| switch (err) {
        else => return err,
    };
    root_dir.close();

    inline for (zassets.files) |f| {
        if (f.path.len == 0) continue;
        const rel = if (f.path[0] == '/') f.path[1..] else f.path;
        if (rel.len == 0) continue;

        if (std.fs.path.dirname(rel)) |d| {
            _ = try std.fs.cwd().makeOpenPath(try std.fs.path.join(alloc, &.{ root, d }), .{});
        }

        const fs_path = try std.fs.path.join(alloc, &.{ root, rel });
        defer alloc.free(fs_path);

        // Write file (overwrite).
        try std.fs.cwd().writeFile(.{ .sub_path = fs_path, .data = f.bytes });
    }

    return root;
}

