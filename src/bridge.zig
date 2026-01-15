const std = @import("std");

/// JSON envelope expected from the frontend:
/// { "id": 1, "cmd": "ping", "args": { ... } }
///
/// Response:
/// { "id": 1, "ok": true, "result": ... }
/// { "id": 1, "ok": false, "error": { "code": "...", "message": "..." } }

pub const api = struct {
    /// Simple sanity check command.
    pub fn ping(alloc: std.mem.Allocator) ![]const u8 {
        _ = alloc;
        return "pong";
    }

    /// Example command with args.
    pub fn echo(alloc: std.mem.Allocator, msg: []const u8) ![]const u8 {
        return try alloc.dupe(u8, msg);
    }
};

pub fn dispatchJson(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();

    const root = parsed.value;
    if (root != .object) return error.BadRequest;

    const obj = root.object;
    const id_val = obj.get("id") orelse return error.BadRequest;
    const cmd_val = obj.get("cmd") orelse return error.BadRequest;
    const args_val = obj.get("args") orelse std.json.Value{ .null = {} };

    const id = try asU64(id_val);
    const cmd = try asString(cmd_val);

    // Dispatch (comptime-reflected over api namespace)
    const result_json = dispatchApi(alloc, cmd, args_val) catch |err| {
        return try stringifyError(alloc, id, err);
    };
    return try stringifyOk(alloc, id, result_json);
}

fn dispatchApi(alloc: std.mem.Allocator, cmd: []const u8, args: std.json.Value) !std.json.Value {
    const decls = comptime @typeInfo(api).@"struct".decls;
    inline for (decls) |d| {
        const func = @field(api, d.name);
        const Fn = @TypeOf(func);
        if (@typeInfo(Fn) != .@"fn") continue;
        if (std.mem.eql(u8, cmd, d.name)) {
            return try callJson(alloc, func, Fn, args);
        }
    }
    return error.UnknownCommand;
}

fn callJson(
    alloc: std.mem.Allocator,
    comptime func: anytype,
    comptime Fn: type,
    args: std.json.Value,
) !std.json.Value {
    const ti = @typeInfo(Fn);
    if (ti != .@"fn") @compileError("expected function");

    const params = ti.@"fn".params;
    // We support:
    // - (alloc)
    // - (alloc, one-arg)
    if (params.len == 0) @compileError("API functions must accept allocator as first param");
    if (params[0].type == null or params[0].type.? != std.mem.Allocator)
        @compileError("First param must be std.mem.Allocator");

    if (params.len == 1) {
        const out = try func(alloc);
        return try toJson(alloc, out);
    }

    if (params.len == 2) {
        const T = params[1].type orelse @compileError("param type missing");
        const val = try decodeSingleArg(T, args);
        const out = try func(alloc, val);
        return try toJson(alloc, out);
    }

    return error.UnsupportedSignature;
}

fn decodeSingleArg(comptime T: type, args: std.json.Value) !T {
    // Accept either {"value": ...} or direct primitive.
    var v = args;
    if (v == .object) {
        if (v.object.get("value")) |inner| v = inner;
    }

    if (T == []const u8) return try asString(v);
    if (T == u64) return try asU64(v);
    if (T == i64) return @as(i64, @intCast(try asU64(v)));
    if (T == bool) return try asBool(v);

    return error.UnsupportedArgType;
}

fn toJson(alloc: std.mem.Allocator, value: anytype) !std.json.Value {
    _ = alloc;
    const T = @TypeOf(value);

    if (T == []const u8) return .{ .string = value };
    if (T == u64) return .{ .integer = @as(i64, @intCast(value)) };
    if (T == i64) return .{ .integer = value };
    if (T == bool) return .{ .bool = value };

    // `![]const u8` returning owned strings is common; treat `[]u8` similarly.
    if (T == []u8) return .{ .string = @as([]const u8, value) };

    return error.UnsupportedReturnType;
}

fn stringifyOk(alloc: std.mem.Allocator, id: u64, result: std.json.Value) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();

    try std.json.Stringify.value(.{ .id = id, .ok = true, .result = result }, .{}, &out.writer);
    return try out.toOwnedSlice();
}

fn stringifyError(alloc: std.mem.Allocator, id: u64, err: anyerror) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();

    const msg = @errorName(err);

    try std.json.Stringify.value(
        .{
            .id = id,
            .ok = false,
            .@"error" = .{ .code = msg, .message = msg },
        },
        .{},
        &out.writer,
    );
    return try out.toOwnedSlice();
}

fn asString(v: std.json.Value) ![]const u8 {
    return switch (v) {
        .string => |s| s,
        else => error.BadRequest,
    };
}

fn asU64(v: std.json.Value) !u64 {
    return switch (v) {
        .integer => |i| if (i < 0) error.BadRequest else @as(u64, @intCast(i)),
        .number_string => |s| try std.fmt.parseInt(u64, s, 10),
        else => error.BadRequest,
    };
}

fn asBool(v: std.json.Value) !bool {
    return switch (v) {
        .bool => |b| b,
        else => error.BadRequest,
    };
}

