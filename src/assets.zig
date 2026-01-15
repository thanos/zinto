const std = @import("std");

/// Generated file-map lives here.
///
/// `tools/gen_assets.zig` will overwrite this file with an embedded map of
/// `frontend/dist/**` after `bun run build`.
///
/// This placeholder keeps the repo coherent before codegen has run.

pub const Asset = struct {
    path: []const u8,
    mime: []const u8,
    bytes: []const u8,
};

pub fn normalizeAssetPath(uri_or_path: []const u8) []const u8 {
    // Accept:
    // - "zinto:///foo" (strip prefix)
    // - "/foo" (already a path)
    // - "foo" (make it "/foo")
    if (std.mem.startsWith(u8, uri_or_path, "zinto://")) {
        // naive: find first '/' after scheme+authority.
        if (std.mem.indexOfScalar(u8, uri_or_path, '/')) |i| {
            return uri_or_path[i..];
        }
        return "/"; // unlikely
    }
    if (uri_or_path.len == 0) return "/";
    if (uri_or_path[0] == '/') return uri_or_path;
    return "/"; // keep conservative; generator will produce exact paths
}

pub fn mimeForPath(path: []const u8) []const u8 {
    const ext = std.fs.path.extension(path);
    if (std.mem.eql(u8, ext, ".html")) return "text/html; charset=utf-8";
    if (std.mem.eql(u8, ext, ".js")) return "text/javascript; charset=utf-8";
    if (std.mem.eql(u8, ext, ".css")) return "text/css; charset=utf-8";
    if (std.mem.eql(u8, ext, ".json")) return "application/json; charset=utf-8";
    if (std.mem.eql(u8, ext, ".svg")) return "image/svg+xml";
    if (std.mem.eql(u8, ext, ".png")) return "image/png";
    if (std.mem.eql(u8, ext, ".jpg") or std.mem.eql(u8, ext, ".jpeg")) return "image/jpeg";
    if (std.mem.eql(u8, ext, ".webp")) return "image/webp";
    if (std.mem.eql(u8, ext, ".woff")) return "font/woff";
    if (std.mem.eql(u8, ext, ".woff2")) return "font/woff2";
    return "application/octet-stream";
}

/// Returns an owned response body.
pub fn serve(alloc: std.mem.Allocator, path: []const u8) !@import("zinto_webview").Response {
    const resolved = resolve(path) orelse resolve("/index.html") orelse Asset{
        .path = "/index.html",
        .mime = "text/html; charset=utf-8",
        .bytes =
        \\<!doctype html>
        \\<html>
        \\  <head><meta charset="utf-8" /><title>Zinto (placeholder)</title></head>
        \\  <body>
        \\    <h1>Zinto</h1>
        \\    <p>Run <code>zig build codegen</code> after setting up <code>frontend/</code> dependencies.</p>
        \\  </body>
        \\</html>
        ,
    };

    const body = try alloc.dupe(u8, resolved.bytes);
    return .{ .status = 200, .content_type = resolved.mime, .body = body };
}

/// Generated `assets.zig` will replace this with a lookup over embedded files.
pub fn resolve(path: []const u8) ?Asset {
    _ = path;
    return null;
}

