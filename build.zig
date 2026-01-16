const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const host_target = b.resolveTargetQuery(.{});

    const run_frontend = b.option(bool, "frontend", "Run Bun install/build and regenerate embedded assets") orelse true;
    const ui = b.option([]const u8, "ui", "UI backend: turf|webui") orelse "webui";

    const webview_mod = b.createModule(.{
        .root_source_file = b.path(
            if (std.mem.eql(u8, ui, "webui")) "src/webview_webui.zig" else "src/webview_stub.zig",
        ),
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
    // Generate into `frontend/` so `@embedFile("dist/...")` paths don't need ".." segments.
    // The repo-root `assets_embed.zig` is a stable stub used when `-Dfrontend=false`.
    run_gen_assets.addArg(b.pathFromRoot("frontend/assets_embed.gen.zig"));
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

    if (std.mem.eql(u8, ui, "turf")) {
        const turf_dep = b.dependency("turf", .{});
        const turf_mod = b.createModule(.{
            .root_source_file = turf_dep.path("src/turf.zig"),
            .target = target,
            .optimize = optimize,
        });
        exe.root_module.addImport("turf", turf_mod);
        webview_mod.addImport("turf", turf_mod);

        // Turf needs platform-specific linking (mirrors vendor/turf/build.zig).
        switch (target.result.os.tag) {
            .macos => {
                exe.linkFramework("Cocoa");
                exe.linkFramework("WebKit");
                exe.addCSourceFile(.{
                    .file = turf_dep.path("src/platforms/macos/cocoa_bridge.m"),
                    .flags = &[_][]const u8{"-fobjc-arc"},
                });
                exe.linkLibC();
            },
            .linux => {
                exe.linkSystemLibrary("gtk4");
                exe.linkSystemLibrary("webkitgtk-6.0");
                exe.linkSystemLibrary("javascriptcoregtk-6.0");
                exe.linkLibC();
            },
            .windows => {
                const arch = target.result.cpu.arch;
                const arch_dir = switch (arch) {
                    .x86_64 => "windows-x86_64",
                    .aarch64 => "windows-aarch64",
                    .x86 => "windows-x86",
                    else => @panic("Unsupported Windows architecture"),
                };
                exe.addLibraryPath(turf_dep.path(b.fmt("src/platforms/windows/lib/{s}", .{arch_dir})));
                exe.linkSystemLibrary("WebView2Loader");
                exe.linkSystemLibrary("ole32");
                exe.linkSystemLibrary("shell32");
                exe.linkSystemLibrary("shlwapi");
                exe.linkSystemLibrary("user32");
                exe.linkSystemLibrary("gdi32");
                exe.linkLibC();

                const dll_path = b.fmt("src/platforms/windows/lib/{s}/WebView2Loader.dll", .{arch_dir});
                const install_dll = b.addInstallBinFile(turf_dep.path(dll_path), "WebView2Loader.dll");
                b.getInstallStep().dependOn(&install_dll.step);
            },
            else => {},
        }
    } else if (std.mem.eql(u8, ui, "webui")) {
        const zig_webui_dep = b.dependency("zig_webui", .{
            .target = target,
            .optimize = optimize,
            .is_static = true,
        });
        const webui_mod_dep = zig_webui_dep.module("webui");
        exe.root_module.addImport("webui", webui_mod_dep);
        webview_mod.addImport("webui", webui_mod_dep);
    } else {
        std.debug.panic("Unknown -Dui={s}. Expected 'turf' or 'webui'.", .{ui});
    }
    exe.root_module.addImport("zinto_webview", webview_mod);
    exe.root_module.addImport("zinto_bridge", bridge_mod);
    exe.root_module.addImport("zinto_async", async_mod);
    exe.root_module.addImport("zinto_assets", assets_mod);

    // Embedded asset map comes from codegen (default) or a committed stub.
    const assets_embed_root = if (run_frontend) b.path("frontend/assets_embed.gen.zig") else b.path("assets_embed.zig");
    const assets_embed_mod = b.createModule(.{
        .root_source_file = assets_embed_root,
        .target = target,
        .optimize = optimize,
    });
    assets_embed_mod.addImport("zinto_webview", webview_mod);
    assets_mod.addImport("zinto_assets_embed", assets_embed_mod);
    webview_mod.addImport("zinto_assets", assets_mod);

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
    codegen_step.dependOn(&run_gen_api.step);
    if (run_frontend) {
        codegen_step.dependOn(&run_gen_assets.step);
    }
}

