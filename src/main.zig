const std = @import("std");

const bridge = @import("zinto_bridge");
const assets = @import("zinto_assets");
const async_mod = @import("zinto_async");
const webview = @import("zinto_webview");

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa_state.deinit();
    const gpa = gpa_state.allocator();

    // Background async worker (intended for libxev event loop).
    var worker = try async_mod.AsyncWorker.init(gpa);
    defer worker.deinit();
    try worker.start();

    // Webview host. `webview_stub.zig` is a placeholder implementation that lets the
    // project compile and makes the contracts explicit; swap with a real turf/webview impl.
    var app = try webview.App.init(gpa, .{
        .title = "Zinto",
        .width = 1024,
        .height = 768,
    });
    defer app.deinit();

    try app.bindProtocol("zinto", struct {
        pub fn handler(alloc: std.mem.Allocator, uri: []const u8) !webview.Response {
            // uri includes scheme prefix for real implementations; the stub will pass a path.
            const path = assets.normalizeAssetPath(uri);
            return try assets.serve(alloc, path);
        }
    }.handler);

    try app.bindIpc(struct {
        pub fn onMessage(alloc: std.mem.Allocator, msg: []const u8) ![]u8 {
            // Dispatch to comptime-reflected API in bridge.zig
            return try bridge.dispatchJson(alloc, msg);
        }
    }.onMessage);

    // Navigate to embedded app root.
    try app.navigate("zinto:///");

    // Main thread blocks on the webview loop.
    try app.run();
}

