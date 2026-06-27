const std = @import("std");
const data_util = @import("data_util.zig");

const tournament_size: usize = 2;

const VectorLenTooSmall = error{VectorLenTooSmall};
const ElitismTooLarge = error{ElitismTooLarge};
const TournamentSizeTooSmall = error{TournamentSizeTooSmall};

pub const GAResult = struct {
    best_individual: []u1,
    best_fitness: f64,
    assignments: []usize,
};

pub const GACallbacks = struct { each_n_iterations: usize, repeated_callback: fn (ctx: GARepeatedCallbackContext) void, final_callback: fn (ctx: GAFinalCallbackContext) void };

pub const GARepeatedCallbackContext = struct {
    i: usize,
    best_fitness: f64,
    best_individual: []u1,
    warehouses: []data_util.Warehouse,
    customers: []data_util.Customer,
};
pub const GAFinalCallbackContext = struct {
    best_fitness: f64,
    best_individual: []u1,
    warehouses: []data_util.Warehouse,
    customers: []data_util.Customer,
    assignments: []usize,
};

const SortContext = struct {
    estimates: []f64,

    pub fn lessThan(ctx: SortContext, a: usize, b: usize) bool {
        return ctx.estimates[a] < ctx.estimates[b];
    }
};

pub fn ga(allocator: std.mem.Allocator, iterations: usize, individuals: usize, data: data_util.Dataset, elitism_count: usize, bit_mutation_chance: f64, callbacks: GACallbacks) !GAResult {
    var prng = std.Random.DefaultPrng.init(12345);
    const rand = prng.random();

    const customers = data.customers;
    const warehouses = data.warehouses;

    const vector_len = warehouses.len;

    const dist_linear_matrix: data_util.ParsedTransportMatrix = try data_util.parseTransportMatrix(allocator, &data.transport_matrix, warehouses, customers);
    defer dist_linear_matrix.deinit(allocator);

    const best_wh_idx_buffer = try allocator.alloc(usize, customers.len);
    const min_cost_per_unit_buffer = try allocator.alloc(f64, customers.len);
    const warehouse_loads_buffer = try allocator.alloc(usize, vector_len);

    defer {
        allocator.free(best_wh_idx_buffer);
        allocator.free(min_cost_per_unit_buffer);
        allocator.free(warehouse_loads_buffer);
    }

    var population = try init(allocator, individuals, vector_len, rand);
    defer allocator.free(population);

    var best_fitness = std.math.inf(f64);
    const best_individual = try allocator.alloc(u1, vector_len);

    for (0..iterations) |i| {
        const new_population = try evolve(allocator, population, individuals, dist_linear_matrix.data, data.warehouses, data.customers, best_wh_idx_buffer, min_cost_per_unit_buffer, warehouse_loads_buffer, rand, elitism_count, bit_mutation_chance);
        allocator.free(population);
        population = new_population;

        for (0..individuals) |idx| {
            const start = idx * vector_len;
            const fitness_value = try fitness(population[start .. start + vector_len], dist_linear_matrix.data, warehouses, customers, best_wh_idx_buffer, min_cost_per_unit_buffer, warehouse_loads_buffer);
            if (fitness_value < best_fitness) {
                best_fitness = fitness_value;
                @memcpy(best_individual, population[start .. start + vector_len]);
            }
        }

        if (i % callbacks.each_n_iterations == 0) {
            const ctx = GARepeatedCallbackContext{
                .i = i,
                .best_fitness = best_fitness,
                .best_individual = best_individual,
                .warehouses = warehouses,
                .customers = customers,
            };
            callbacks.repeated_callback(ctx);
        }
    }
    _ = try fitness(best_individual, dist_linear_matrix.data, warehouses, customers, best_wh_idx_buffer, min_cost_per_unit_buffer, warehouse_loads_buffer);
    const assignments = try allocator.alloc(usize, customers.len);
    for (0..customers.len) |i| {
        assignments[i] = best_wh_idx_buffer[i];
    }

    const final_ctx = GAFinalCallbackContext{
        .best_fitness = best_fitness,
        .best_individual = best_individual,
        .warehouses = warehouses,
        .customers = customers,
        .assignments = assignments,
    };
    callbacks.final_callback(final_ctx);

    return GAResult{
        .best_individual = best_individual,
        .best_fitness = best_fitness,
        .assignments = assignments,
    };
}

fn evolve(allocator: std.mem.Allocator, population: []u1, individuals: usize, dist_linear_matrix: []f64, warehouses: []data_util.Warehouse, customers: []data_util.Customer, best_wh_idx_buffer: []usize, min_cost_per_unit_buffer: []f64, warehouse_loads_buffer: []usize, rand: std.Random, elitism_count: usize, bit_mutation_chance: f64) ![]u1 {
    const vector_len = population.len / individuals;

    if (vector_len <= 1) {
        return error.VectorLenTooSmall;
    }

    var population_estimates = try allocator.alloc(f64, individuals);
    defer allocator.free(population_estimates);

    for (0..individuals) |idx| {
        population_estimates[idx] = try fitness(population[idx * vector_len .. idx * vector_len + vector_len], dist_linear_matrix, warehouses, customers, best_wh_idx_buffer, min_cost_per_unit_buffer, warehouse_loads_buffer);
    }

    var indices = try allocator.alloc(usize, individuals);
    defer allocator.free(indices);
    for (0..individuals) |i| indices[i] = i;
    std.sort.heap(usize, indices, SortContext{ .estimates = population_estimates }, SortContext.lessThan);

    if (elitism_count > individuals) {
        return error.ElitismTooLarge;
    }

    var new_population = try allocator.alloc(u1, population.len);
    errdefer allocator.free(new_population);

    for (0..elitism_count) |e| {
        const src_idx = indices[e];
        const dst_start = e * vector_len;
        const src_start = src_idx * vector_len;
        @memcpy(new_population[dst_start .. dst_start + vector_len], population[src_start .. src_start + vector_len]);
    }

    var new_idx = elitism_count;

    while (new_idx < individuals) {
        const first_parent_idx = try tournamentSelection(population_estimates, tournament_size, rand);
        const second_parent_idx = try tournamentSelection(population_estimates, tournament_size, rand);

        const cross_point = rand.intRangeLessThan(usize, 1, vector_len);

        const child_start = new_idx * vector_len;
        const first_start = first_parent_idx * vector_len;
        const second_start = second_parent_idx * vector_len;

        @memcpy(new_population[child_start .. child_start + cross_point], population[first_start .. first_start + cross_point]);

        @memcpy(new_population[child_start + cross_point .. child_start + vector_len], population[second_start + cross_point .. second_start + vector_len]);

        mutate(new_population[child_start .. child_start + vector_len], bit_mutation_chance, rand);

        new_idx += 1;
    }

    return new_population;
}

fn mutate(individual: []u1, bit_mutation_chance: f64, rand: std.Random) void {
    for (individual) |*bit| {
        if (rand.float(f64) < bit_mutation_chance) {
            bit.* ^= 1;
        }
    }
}

fn tournamentSelection(population_estimates: []f64, selection_size: usize, rand: std.Random) !usize {
    if (selection_size < 2) {
        return error.TournamentSizeTooSmall;
    }
    var best_idx = rand.intRangeLessThan(usize, 0, population_estimates.len);
    var best_fitness = population_estimates[best_idx];
    for (1..selection_size) |_| {
        const candidate_idx = rand.intRangeLessThan(usize, 0, population_estimates.len);
        const candidate_fitness = population_estimates[candidate_idx];
        if (candidate_fitness < best_fitness) {
            best_idx = candidate_idx;
            best_fitness = candidate_fitness;
        }
    }
    return best_idx;
}

fn fitness(individual: []u1, dist_linear_matrix: []f64, warehouses: []data_util.Warehouse, customers: []data_util.Customer, best_wh_idx_buffer: []usize, min_cost_per_unit_buffer: []f64, warehouse_loads_buffer: []usize) !f64 {
    @memset(best_wh_idx_buffer, 0);
    @memset(warehouse_loads_buffer, 0);
    for (min_cost_per_unit_buffer) |*cost_per_unit| {
        cost_per_unit.* = std.math.floatMax(f64);
    }

    var setup_sum: f64 = 0;
    var any_warehouse_open = false;

    for (individual, 0..) |individual_bit, wh_idx| {
        if (individual_bit == 0) continue;
        any_warehouse_open = true;
        setup_sum += @as(f64, @floatFromInt(warehouses[wh_idx].setup_cost));
        for (0..customers.len) |c_idx| {
            const linear_idx = wh_idx * customers.len + c_idx;
            if (dist_linear_matrix[linear_idx] < min_cost_per_unit_buffer[c_idx]) {
                best_wh_idx_buffer[c_idx] = wh_idx;
                min_cost_per_unit_buffer[c_idx] = dist_linear_matrix[linear_idx];
            }
        }
    }

    if (!any_warehouse_open) {
        return std.math.inf(f64);
    }

    for (0..customers.len) |c_idx| {
        const demand = customers[c_idx].demand;
        const preferred_wh = best_wh_idx_buffer[c_idx];

        if (warehouse_loads_buffer[preferred_wh] + demand <= warehouses[preferred_wh].capacity) {
            warehouse_loads_buffer[preferred_wh] += demand;
            const linear_idx = preferred_wh * customers.len + c_idx;
            setup_sum += dist_linear_matrix[linear_idx] * @as(f64, @floatFromInt(demand));
        } else {
            var best_alt_wh: ?usize = null;
            var best_alt_cost = std.math.floatMax(f64);
            for (individual, 0..) |bit, alt_wh_idx| {
                if (bit == 0) continue;
                if (warehouse_loads_buffer[alt_wh_idx] + demand <= warehouses[alt_wh_idx].capacity) {
                    const cost = dist_linear_matrix[alt_wh_idx * customers.len + c_idx];
                    if (cost < best_alt_cost) {
                        best_alt_cost = cost;
                        best_alt_wh = alt_wh_idx;
                    }
                }
            }
            if (best_alt_wh) |alt_wh_idx| {
                warehouse_loads_buffer[alt_wh_idx] += demand;
                setup_sum += best_alt_cost * @as(f64, @floatFromInt(demand));
                best_wh_idx_buffer[c_idx] = alt_wh_idx;
            } else {
                return std.math.inf(f64);
            }
        }
    }

    return setup_sum;
}

fn init(allocator: std.mem.Allocator, individuals: usize, vector_len: usize, rand: std.Random) ![]u1 {
    var population = try allocator.alloc(u1, individuals * vector_len);
    for (0..individuals) |individual_idx| {
        for (0..vector_len) |bit_pos| {
            population[individual_idx * vector_len + bit_pos] = rand.int(u1);
        }
    }
    return population;
}
