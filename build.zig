const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const host_target = b.resolveTargetQuery(.{});

    const run_frontend = b.option(bool, "frontend", "Run Bun install/build and regenerate embedded assets") orelse true;

    const webview_mod = b.createModule(.{
        .root_source_file = b.path("src/webview_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
    const bridge_mod = b.createModule(.{
        .root_source_file = b.path("src/bridge.zig"),
        .target = target,
        .optimize = optimize,
    });
    const async_mod = b.createModule(.{
        .root_source_file = b.path("src/async.zig"),
        .target = target,
        .optimize = optimize,
    });
    const assets_mod = b.createModule(.{
        .root_source_file = b.path("src/assets.zig"),
        .target = target,
        .optimize = optimize,
    });
    assets_mod.addImport("zinto_webview", webview_mod);

    // --- Codegen: assets.zig from frontend/dist
    const gen_assets = b.addExecutable(.{
        .name = "gen_assets",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/gen_assets.zig"),
            .target = host_target,
            .optimize = .ReleaseSafe,
        }),
    });
    const gen_api = b.addExecutable(.{
        .name = "gen_api_dts",
        .root_module = blk: {
            const m = b.createModule(.{
                .root_source_file = b.path("tools/gen_api_dts.zig"),
                .target = host_target,
                .optimize = .ReleaseSafe,
            });
            // Tool needs to reflect `src/bridge.zig`.
            const bridge_host_mod = b.createModule(.{
                .root_source_file = b.path("src/bridge.zig"),
                .target = host_target,
                .optimize = .ReleaseSafe,
            });
            m.addImport("zinto_bridge", bridge_host_mod);
            break :blk m;
        },
    });

    const bun_install = b.addSystemCommand(&.{ "bun", "install" });
    bun_install.setCwd(b.path("frontend"));

    const bun_build = b.addSystemCommand(&.{ "bun", "run", "build" });
    bun_build.setCwd(b.path("frontend"));
    bun_build.step.dependOn(&bun_install.step);

    const run_gen_assets = b.addRunArtifact(gen_assets);
    run_gen_assets.addArg(b.pathFromRoot("frontend/dist"));
    run_gen_assets.addArg(b.pathFromRoot("src/assets.zig"));
    run_gen_assets.step.dependOn(&bun_build.step);

    const run_gen_api = b.addRunArtifact(gen_api);
    run_gen_api.addArg(b.pathFromRoot("frontend/src/lib/api.d.ts"));
    // gen_api imports src/bridge.zig, so it doesn't need frontend output.

    // --- App binary
    const exe = b.addExecutable(.{
        .name = "zinto",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("zinto_webview", webview_mod);
    exe.root_module.addImport("zinto_bridge", bridge_mod);
    exe.root_module.addImport("zinto_async", async_mod);
    exe.root_module.addImport("zinto_assets", assets_mod);

    if (run_frontend) {
        exe.step.dependOn(&run_gen_assets.step);
        exe.step.dependOn(&run_gen_api.step);
    }

    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    if (b.args) |args| run_cmd.addArgs(args);
    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const codegen_step = b.step("codegen", "Regenerate frontend build, embedded assets, and api.d.ts");
    codegen_step.dependOn(&run_gen_assets.step);
    codegen_step.dependOn(&run_gen_api.step);
}

