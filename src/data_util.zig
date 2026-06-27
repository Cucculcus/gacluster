const std = @import("std");

pub const Dataset = struct {
    metadata: Metadata,
    warehouses: []Warehouse,
    customers: []Customer,
    roads: []Road,
    transport_matrix: std.json.Value,
};

pub fn parseTransportMatrix(allocator: std.mem.Allocator, transport_matrix: *const std.json.Value, warehouses: []Warehouse, customers: []Customer) !ParsedTransportMatrix {
    var warehouses_map = std.StringHashMap(usize).init(allocator);
    var customers_map = std.StringHashMap(usize).init(allocator);
    var data = try allocator.alloc(f64, warehouses.len * customers.len);
    const obj = transport_matrix.object;

    defer {
        warehouses_map.deinit();
        customers_map.deinit();
    }
    for (warehouses, 0..) |warehouse, idx| {
        try warehouses_map.put(warehouse.id, idx);
    }
    for (customers, 0..) |customer, idx| {
        try customers_map.put(customer.id, idx);
    }
    var it = obj.iterator();
    while (it.next()) |entry| {
        const wh_id = entry.key_ptr.*;
        const wh_value = entry.value_ptr.*;
        const wh_idx = warehouses_map.get(wh_id) orelse return error.KeyNotFound;
        const clients_obj = wh_value.object;
        var cit = clients_obj.iterator();
        while (cit.next()) |cit_entry| {
            const customer_id = cit_entry.key_ptr.*;
            const customer_value = cit_entry.value_ptr.*;
            const customer_idx = customers_map.get(customer_id) orelse return error.KeyNotFound;

            const cost_per_unit = customer_value.object.get("cost_per_unit") orelse return error.KeyNotFound;
            data[wh_idx * customers.len + customer_idx] = cost_per_unit.float;
        }
    }
    return ParsedTransportMatrix{ .rows = warehouses.len, .cols = customers.len, .data = data };
}

pub const ParsedTransportMatrix = struct {
    rows: usize,
    cols: usize,
    data: []f64,
    pub fn deinit(self: ParsedTransportMatrix, allocator: std.mem.Allocator) void {
        allocator.free(self.data);
    }
};

pub const Metadata = struct {
    total_warehouses: u32,
    total_customers_pvz: u32,
    total_demand: u64,
};
pub const Warehouse = struct {
    id: []const u8,
    x: f64,
    y: f64,
    capacity: u32,
    setup_cost: u64,
};

pub const Customer = struct {
    id: []const u8,
    x: f64,
    y: f64,
    demand: u32,
};

pub const Road = struct {
    from: []const u8,
    to: []const u8,
};
