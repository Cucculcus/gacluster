const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Зависимость httpz
    const httpz_dep = b.dependency("httpz", .{
        .target = target,
        .optimize = optimize,
    });
    const httpz_mod = httpz_dep.module("httpz");

    // ---- МАСТЕР ----
    const master_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    master_mod.addImport("httpz", httpz_mod);

    const master_exe = b.addExecutable(.{
        .name = "master",
        .root_module = master_mod,
    });
    b.installArtifact(master_exe);

    // ---- ВОРКЕР ----
    const worker_mod = b.createModule(.{
        .root_source_file = b.path("src/worker.zig"),
        .target = target,
        .optimize = optimize,
    });
    worker_mod.addImport("httpz", httpz_mod);

    const worker_exe = b.addExecutable(.{
        .name = "worker",
        .root_module = worker_mod,
    });
    b.installArtifact(worker_exe);

    // ---- ЗАПУСК МАСТЕРА через `zig build run` ----
    const run_step = b.step("run", "Run the master server");
    const run_cmd = b.addRunArtifact(master_exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
}
