const std = @import("std");
const httpz = @import("httpz");
const MAX_FILE_SIZE = 100 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var da = std.heap.DebugAllocator(.{}){};
    defer _ = da.deinit();
    const allocator = da.allocator();

    const args = init.minimal.args;
    var it = std.process.Args.iterate(args);

    var port: u16 = 5883;

    while (it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--port")) {
            if (it.next()) |port_str| {
                port = try std.fmt.parseInt(u16, port_str, 10);
            } else {
                std.debug.print("Error: --port requires a value\n", .{});
                return error.InvalidArgument;
            }
        }
    }
    std.debug.print("Worker starting on port {d}\n", .{port});
    var server = try httpz.Server(void).init(io, allocator, .{
        .address = .all(port),
        .request = .{ .max_body_size = 100 * 1024 * 1024 },
    }, {});

    defer {
        server.stop();
        server.deinit();
    }
    var router = try server.router(.{});
    router.post("/task", compute, .{});
    try server.listen();
}

fn compute(req: *httpz.Request, res: *httpz.Response) !void {
    var da = std.heap.DebugAllocator(.{}){};
    defer _ = da.deinit();
    const allocator = da.allocator();
    var reader = try req.reader(1000 * 60);

    const buffer = try allocator.alloc(u8, MAX_FILE_SIZE);
    defer allocator.free(buffer);

    var total_read: usize = 0;
    while (true) {
        const n = try reader.read(buffer[total_read..]);
        if (n == 0) break;
        total_read += n;
    }
    const data_slice = buffer[0..total_read];

    std.debug.print("Received data: {s}\n", .{data_slice});

    res.body = "ok";
}
