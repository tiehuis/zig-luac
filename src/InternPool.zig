const std = @import("std");

const InternPool = @This();

pub const Ref = enum(u32) {
    _,
};

// Reference to an external InternPool.Ref table (Parser.).
pub const Range = struct {
    start: u32 = 0,
    end: u32 = 0,

    pub fn len(range: Range) usize {
        return range.end - range.start;
    }

    pub fn at(range: Range, i: usize) ?usize {
        if (i >= range.len()) return null;
        return range.start + i;
    }
};

str_to_id: std.StringHashMapUnmanaged(Ref),
id_to_str: std.ArrayListUnmanaged([]const u8),
count: usize,

pub const empty: InternPool = .{
    .str_to_id = .empty,
    .id_to_str = .empty,
    .count = 0,
};

pub fn deinit(ip: *InternPool, gpa: std.mem.Allocator) void {
    ip.str_to_id.deinit(gpa);
    ip.id_to_str.deinit(gpa);
}

pub fn intern(ip: *InternPool, gpa: std.mem.Allocator, str: []const u8) !Ref {
    if (ip.str_to_id.get(str)) |found| {
        return found;
    }

    std.debug.assert(ip.id_to_str.items.len == ip.count);
    const id: Ref = @enumFromInt(ip.count);
    try ip.id_to_str.append(gpa, str);
    try ip.str_to_id.put(gpa, str, id);
    ip.count += 1;
    return id;
}

pub fn get(ip: *const InternPool, ref: Ref) ?[]const u8 {
    const index = @intFromEnum(ref);
    return if (index < ip.id_to_str.items.len) ip.id_to_str.items[index] else null;
}

pub fn dump(ip: *const InternPool) void {
    for (ip.id_to_str.items, 0..) |s, i| {
        std.debug.print("{}: '{s}'\n", .{ i, s });
    }
}
