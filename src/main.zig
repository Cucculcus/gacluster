const std = @import("std");
const httpz = @import("httpz");
const data_util = @import("data_util.zig");
const ga = @import("ga.zig");

const MAX_FILE_SIZE = 100 * 1024 * 1024;

const App = struct {
    allocator: std.mem.Allocator,
    client: std.http.Client,
    workers: [][]u8,
    worker_count: usize,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var da = std.heap.DebugAllocator(.{}){};
    defer _ = da.deinit();
    const allocator = da.allocator();

    var client = std.http.Client{
        .allocator = allocator,
        .io = io,
    };
    defer client.deinit();

    const MAX_WORKERS = 10;
    var workers: [MAX_WORKERS][]u8 = undefined;
    var count: usize = 0;

    defer {
        for (workers[0..count]) |url| {
            allocator.free(url);
        }
    }

    const env_workers = init.environ_map.get("WORKERS_URLS") orelse "";

    var it = std.mem.splitScalar(u8, env_workers, ',');
    while (it.next()) |url| {
        if (count >= MAX_WORKERS) break;
        const trimmed = std.mem.trim(u8, url, " ");
        workers[count] = try allocator.dupe(u8, trimmed);
        count += 1;
    }

    var app = App{
        .allocator = allocator,
        .client = client,
        .workers = workers[0..count],
        .worker_count = count,
    };

    var server = try httpz.Server(*App).init(io, allocator, .{
        .address = .all(5882),
        .request = .{ .max_body_size = MAX_FILE_SIZE },
    }, &app);

    defer {
        server.stop();
        server.deinit();
    }
    var router = try server.router(.{});
    router.post("/upload", uploadHandler, .{});

    try server.listen();
}

fn uploadHandler(app: *App, req: *httpz.Request, res: *httpz.Response) !void {
    const allocator = app.allocator;
    const client = &app.client;
    const workers = app.workers[0..app.worker_count];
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

    const params_json = try std.fmt.allocPrint(allocator, "{{\"iterations\":{d},\"individuals\":{d},\"elitism_count\":{d},\"bit_mutation_chance\":{d:.2}}}", .{ 300, 300, 3, 0.01 });
    defer allocator.free(params_json);

    const task_json = try std.fmt.allocPrint(allocator, "{{\"dataset\":{s},\"params\":{s}}}", .{ data_slice, params_json });
    defer allocator.free(task_json);

    for (workers) |worker_url| {
        const full_url = try std.fmt.allocPrint(allocator, "{s}/task", .{worker_url});
        defer allocator.free(full_url);

        const uri = try std.Uri.parse(full_url);
        var req_builder = try client.request(.POST, uri, .{});
        defer req_builder.deinit();

        req_builder.transfer_encoding = .{ .content_length = task_json.len };
        req_builder.headers.content_type = .{ .override = "application/json" };

        req_builder.method.safe(.POST);
        var body_writer = try req_builder.sendBody(task_json);
        try body_writer.flush();
    }

    //const parsed = try std.json.parseFromSlice(data_util.Dataset, allocator, data_slice, .{
    //    .ignore_unknown_fields = true,
    //});
    //defer parsed.deinit();

    //const result = try ga.ga(allocator, 300, 300, parsed.value, 3, 0.01, callbacks);
    //defer allocator.free(result.best_individual);
    //defer allocator.free(result.assignments);

    //std.debug.print("Best fitness: {d}\n", .{result.best_fitness});
    //std.debug.print("Chromosome: ", .{});
    //for (result.best_individual) |bit| {
    //    std.debug.print("{}", .{bit});
    //}
    //std.debug.print("\n", .{});

    res.status = 200;
    res.body = "ok";
}

const callbacks = ga.GACallbacks{
    .each_n_iterations = 10,
    .repeated_callback = repeatedCallback,
    .final_callback = finalCallback,
};

fn repeatedCallback(ctx: ga.GARepeatedCallbackContext) void {
    var open_count: usize = 0;
    var total_capacity: usize = 0;
    for (ctx.best_individual, 0..) |bit, idx| {
        if (bit == 1) {
            open_count += 1;
            total_capacity += ctx.warehouses[idx].capacity;
        }
    }
    std.debug.print("Gen {d:4}: best fitness = {d:.2}, open = {d}, capacity = {d}\n", .{ ctx.i, ctx.best_fitness, open_count, total_capacity });
}

fn finalCallback(ctx: ga.GAFinalCallbackContext) void {
    _ = ctx;
}
