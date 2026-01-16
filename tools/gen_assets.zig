const std = @import("std");

fn mimeForPath(path: []const u8) []const u8 {
    const ext = std.fs.path.extension(path);
    if (std.mem.eql(u8, ext, ".html")) return "text/html; charset=utf-8";
    // Use application/javascript to satisfy stricter module loaders.
    if (std.mem.eql(u8, ext, ".js")) return "application/javascript; charset=utf-8";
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

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa_state.deinit();
    const gpa = gpa_state.allocator();

    var args = std.process.args();
    _ = args.next(); // exe
    const dist_dir = args.next() orelse {
        std.debug.print("usage: gen_assets <frontend_dist_dir> <output_assets_zig>\n", .{});
        return error.InvalidArgs;
    };
    const out_file = args.next() orelse return error.InvalidArgs;

    var files = std.ArrayListUnmanaged(FileInfo){};
    defer {
        for (files.items) |f| gpa.free(f.fs_path);
        files.deinit(gpa);
    }

    try collectFiles(gpa, dist_dir, &files);
    std.sort.heap(FileInfo, files.items, {}, FileInfo.lessThan);

    var out = std.ArrayList(u8).empty;
    defer out.deinit(gpa);

    const w = out.writer(gpa);
    try w.writeAll(
        \\const std = @import("std");
        \\
        \\pub const Asset = struct {
        \\    path: []const u8,
        \\    mime: []const u8,
        \\    bytes: []const u8,
        \\};
        \\
        \\pub fn normalizeAssetPath(uri_or_path: []const u8) []const u8 {
        \\    if (std.mem.startsWith(u8, uri_or_path, "zinto://")) {
        \\        if (std.mem.indexOfScalar(u8, uri_or_path, '/')) |i| return uri_or_path[i..];
        \\        return "/";
        \\    }
        \\    if (uri_or_path.len == 0) return "/";
        \\    if (uri_or_path[0] == '/') return uri_or_path;
        \\    return "/";
        \\}
        \\
        \\fn mimeForPath(path: []const u8) []const u8 {
        \\    const ext = std.fs.path.extension(path);
        \\    if (std.mem.eql(u8, ext, ".html")) return "text/html; charset=utf-8";
        \\    if (std.mem.eql(u8, ext, ".js")) return "text/javascript; charset=utf-8";
        \\    if (std.mem.eql(u8, ext, ".css")) return "text/css; charset=utf-8";
        \\    if (std.mem.eql(u8, ext, ".json")) return "application/json; charset=utf-8";
        \\    if (std.mem.eql(u8, ext, ".svg")) return "image/svg+xml";
        \\    if (std.mem.eql(u8, ext, ".png")) return "image/png";
        \\    if (std.mem.eql(u8, ext, ".jpg") or std.mem.eql(u8, ext, ".jpeg")) return "image/jpeg";
        \\    if (std.mem.eql(u8, ext, ".webp")) return "image/webp";
        \\    if (std.mem.eql(u8, ext, ".woff")) return "font/woff";
        \\    if (std.mem.eql(u8, ext, ".woff2")) return "font/woff2";
        \\    return "application/octet-stream";
        \\}
        \\
        \\pub fn resolve(path: []const u8) ?Asset {
        \\    inline for (files) |f| {
        \\        if (std.mem.eql(u8, path, f.path)) return .{
        \\            .path = f.path,
        \\            .mime = f.mime,
        \\            .bytes = f.bytes,
        \\        };
        \\    }
        \\    return null;
        \\}
        \\
        \\/// Returns an owned response body.
        \\pub fn serve(alloc: std.mem.Allocator, path: []const u8) !@import("zinto_webview").Response {
        \\    const resolved = resolve(path) orelse resolve("/index.html") orelse return error.NotFound;
        \\    const body = try alloc.dupe(u8, resolved.bytes);
        \\    return .{ .status = 200, .content_type = resolved.mime, .body = body };
        \\}
        \\
        \\pub const files = [_]Asset{
        \\
    );

    for (files.items) |f| {
        const asset_path = try toAssetPath(gpa, dist_dir, f.fs_path);
        defer gpa.free(asset_path);
        const mime = mimeForPath(asset_path);

        // `@embedFile` paths are relative to the generated file, not CWD.
        // Zig 0.15+ rejects ".." segments for package-path sandboxing, so the caller must
        // choose an output location where assets can be referenced without ".." (e.g.
        // generating into `frontend/` so `frontend/dist/...` becomes `dist/...`).
        const out_dir = std.fs.path.dirname(out_file) orelse ".";
        const embed_rel = try std.fs.path.relative(gpa, out_dir, f.fs_path);
        defer gpa.free(embed_rel);

        try w.print(
            \\    .{{ .path = "{s}", .mime = "{s}", .bytes = @embedFile("{s}") }},
            \\
        , .{ asset_path, mime, embed_rel });
    }

    try w.writeAll(
        \\};
        \\
    );

    // Write out to disk.
    try std.fs.cwd().writeFile(.{ .sub_path = out_file, .data = out.items });
}

const FileInfo = struct {
    fs_path: []u8,

    fn lessThan(_: void, a: FileInfo, b: FileInfo) bool {
        return std.mem.lessThan(u8, a.fs_path, b.fs_path);
    }
};

fn collectFiles(
    alloc: std.mem.Allocator,
    dist_dir: []const u8,
    out: *std.ArrayListUnmanaged(FileInfo),
) !void {
    var dir = try std.fs.cwd().openDir(dist_dir, .{ .iterate = true });
    defer dir.close();

    var walker = try dir.walk(alloc);
    defer walker.deinit();

    while (try walker.next()) |entry| {
        if (entry.kind != .file) continue;
        const full = try std.fs.path.join(alloc, &.{ dist_dir, entry.path });
        try out.append(alloc, .{ .fs_path = full });
    }
}

fn toAssetPath(alloc: std.mem.Allocator, dist_dir: []const u8, fs_path: []const u8) ![]u8 {
    const rel = try std.fs.path.relative(alloc, dist_dir, fs_path);
    defer alloc.free(rel);
    if (rel.len == 0) return try alloc.dupe(u8, "/");
    if (rel[0] == '/') return try alloc.dupe(u8, rel);
    return try std.mem.concat(alloc, u8, &.{ "/", rel });
}

