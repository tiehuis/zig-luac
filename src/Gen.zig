// Convert Ast chunk tree into a function.

const std = @import("std");
const Parser = @import("Parse.zig");
const InternPool = @import("InternPool.zig");
const Node = Parser.Node;
const Instruction = @import("instruction.zig").Instruction;
const Operand = Instruction.Operand;
const BoundedArray = @import("bounded_array.zig").BoundedArray;

const Gen = @This();

gpa: std.mem.Allocator,
p: *Parser, // we may modify the intern pool
f: *Function = undefined, // we operate at a function level in lua.
main: Function = .{},

// Size of a table page. Relevant when setting a list.
const fields_per_flush = 50;

pub const Error = error{ OutOfMemory, Unsupported, ExpectedChunk, Overflow };

pub const RegisterAllocator = struct {
    const max_registers = 255;
    const max_locals = 200;

    next: u8 = 0,
    freelist: BoundedArray(Operand.R, max_registers) = .{},
    locals: BoundedArray(Operand.R, max_locals) = .{},

    pub fn allocLocal(ra: *RegisterAllocator) !Operand.R {
        const r = try ra.allocTemp();
        try ra.locals.append(r);
        return r;
    }

    pub fn allocLocalBlock(ra: *RegisterAllocator, count: usize) !Operand.R {
        std.debug.assert(count < max_registers);
        std.debug.assert(count >= 1);
        const r = try ra.allocLocal();
        for (1..count) |_| _ = try ra.allocLocal();
        return r;
    }

    pub fn allocTemp(ra: *RegisterAllocator) !Operand.R {
        if (ra.next >= max_registers) return error.Overflow;
        if (ra.freelist.pop()) |r| return r;
        const l = ra.next;
        ra.next += 1;
        return @enumFromInt(l);
    }

    // Allocate a block of registers. max_registers > count >= 1.
    pub fn allocTempBlock(ra: *RegisterAllocator, count: usize) !Operand.R {
        std.debug.assert(count < max_registers);
        std.debug.assert(count >= 1);
        const r = try ra.allocTemp();
        for (1..count) |_| _ = try ra.allocTemp();
        return r;
    }

    pub fn freeBlock(ra: *RegisterAllocator, base: Operand.R, count: usize) void {
        std.debug.assert(count < max_registers);
        std.debug.assert(count >= 1);
        for (0..count) |i| {
            ra.free(base.offset(count - i - 1)); // free reverse order so freelist is ordered
        }
    }

    pub fn free(ra: *RegisterAllocator, r: Operand.R) void {
        ra.freelist.append(r) catch @panic("register allocation failed");
    }

    pub fn freeOperand(ra: *RegisterAllocator, r: Operand.RK) void {
        if (r.class() == .register) {
            const v: Operand.R = .fromRK(r);
            if (std.mem.indexOfScalar(Operand.R, ra.locals.slice(), v) != null) return;
            ra.free(v);
        }
    }
};

// Represents all possible lua values
pub const Value = union(enum) {
    nil,
    bool: bool,
    integer: i64,
    number: f64,
    string: InternPool.Ref,
    gc_object,
    userdata,
    function,

    pub fn emit(value: Value, w: *std.io.Writer, ip: InternPool) !void {
        switch (value) {
            .nil => try w.print("nil", .{}),
            .bool => |b| try w.print("{}", .{b}), // TODO: Technically, we never need a bool constant using LOADBOOL?
            .integer => |i| try w.print("{}", .{i}),
            .number => |f| try w.print("{}", .{f}),
            .string => |s| try w.print("\"{s}\"", .{ip.get(s).?}),
            else => try w.print("<{t}>", .{value}),
        }
    }

    pub const Ref = enum(u32) {
        _,
    };

    pub const Hash = enum(u32) {
        _,
    };

    // TODO: Replace
    pub fn hash(v: Value) Hash {
        return switch (v) {
            .nil => @enumFromInt(0),
            .bool => |b| @enumFromInt(123408174 + @as(u32, @intCast(@intFromBool(b)))),
            inline .number, .integer => |i| {
                const h: u64 = @bitCast(i);
                return @enumFromInt(@as(u32, @truncate(h)));
            },
            .string => |s| @enumFromInt(@as(u32, @intFromEnum(s)) +% 17893),
            else => @panic("unsupported"),
        };
    }
};

// A value associated with a register. This is primarily for the locals pool.
pub const RegValue = struct {
    value: Value,
    register: Operand.R,
};

pub const Upvalue = struct {
    name: InternPool.Ref,
    in_stack: bool,
    index: u8, // index in the parent register if not in-stack
    kind: usize = 0,
};

pub const Function = struct {
    ra: RegisterAllocator = .{},

    num_params: u8 = 0,
    is_varargs: bool = false,
    max_stack_size: u8 = 0,
    should_tailcall: bool = false,

    parent: ?*Function = null,
    // TODO: This is only used for deduping constants. We could get rid of the pool altogether. The
    // only current benefit this is providing is easier lookup for constants by index. Perhaps just
    // store similar to Upvalues, where the key is a node ref or something?
    constants: std.AutoArrayHashMapUnmanaged(Value.Hash, Value.Ref) = .empty,
    constants_pool: std.ArrayListUnmanaged(Value) = .empty,
    code: std.ArrayListUnmanaged(Instruction) = .empty,
    closures: std.ArrayListUnmanaged(Function) = .empty,
    locals: std.AutoArrayHashMapUnmanaged(InternPool.Ref, RegValue) = .empty,
    upvalues: std.AutoArrayHashMapUnmanaged(InternPool.Ref, Upvalue) = .empty,

    pub fn deinit(f: *Function, gpa: std.mem.Allocator) void {
        for (f.closures.items) |*closure| closure.deinit(gpa);
        f.closures.deinit(gpa);

        f.constants.deinit(gpa);
        f.constants_pool.deinit(gpa);
        f.code.deinit(gpa);
        f.locals.deinit(gpa);
        f.upvalues.deinit(gpa);
    }

    pub fn render(f: Function, filename: []const u8, w: *std.io.Writer, ip: InternPool) !void {
        try w.print("function <{s}> ({} instructions)\n", .{ filename, f.code.items.len });
        try w.print("{} params, {} slots, {} upvalue, {} locals, {} constants, {} functions\n", .{
            f.num_params,
            0,
            f.upvalues.count(),
            f.locals.count(),
            f.constants.count(),
            f.closures.items.len,
        });

        for (f.code.items, 0..) |instruction, i| {
            try w.print(" {:<6} ", .{i});
            try instruction.render(w, f, ip);
        }

        try w.print("constants ({})\n", .{f.constants.count()});
        {
            var it = f.constants.iterator();
            var j: usize = 0;
            while (it.next()) |entry| {
                const ref: usize = @intFromEnum(entry.value_ptr.*);
                try w.print(" {:<6} ", .{j});
                try f.constants_pool.items[ref].emit(w, ip);
                try w.print("\n", .{});
                j += 1;
            }
        }

        try w.print("locals ({})\n", .{f.locals.count()});
        {
            var it = f.locals.iterator();
            while (it.next()) |entry| {
                const reg_id = entry.value_ptr.*.register;
                const name = ip.get(entry.key_ptr.*).?;
                // cast instead of using {f} since {f} doesn't handle alignment
                try w.print(" {:<6} {s}\n", .{ @intFromEnum(reg_id), name });
            }
        }

        try w.print("upvalues ({})\n", .{f.upvalues.count()});
        {
            var it = f.upvalues.iterator();
            var j: usize = 0;
            while (it.next()) |entry| {
                try w.print(" {:<6} {s:<6} {:<6} {}\n", .{
                    j,
                    ip.get(entry.key_ptr.*).?,
                    if (entry.value_ptr.in_stack) @as(u8, 1) else 0,
                    entry.value_ptr.index,
                });
                j += 1;
            }
        }

        for (f.closures.items) |closure| {
            try w.print("\n", .{});
            try closure.render(filename, w, ip);
        }
    }
};

pub fn init(gpa: std.mem.Allocator, p: *Parser) Gen {
    return .{
        .gpa = gpa,
        .p = p,
    };
}

pub fn deinit(g: *Gen) void {
    g.main.deinit(g.gpa);
    // Parser lifetime is handled separately.
}

pub fn gen(g: *Gen, index: Node.Ref) Error!Function {
    g.f = &g.main;
    try g.genChunk(index);
    return g.main;
}

fn genChunk(g: *Gen, index: Node.Ref) Error!void {
    const block: Node.Block = switch (g.node(index)) {
        .chunk => |i| g.node(i).block,
        else => return error.ExpectedChunk,
    };
    try g.genBlockClosingReturn(block);
}

fn genBlock(g: *Gen, block: Node.Block) Error!void {
    for (block.statements.start..block.statements.end) |i| {
        try g.genNode(g.data(i));
    }
    try g.genReturn(block.return_statement);
}

// Closures and top-level functions are expected to be terminated with a `return 0 1`.
fn genBlockClosingReturn(g: *Gen, block: Node.Block) Error!void {
    try g.genBlock(block);
    try g.emit(.@"return", .{ .a = .zero, .b = .one });
}

// TODO: Could remove this if the parser PrefixExpr cases are better handled within their context.
fn isFunctionCall(g: *Gen, expr: Node.Expr) bool {
    switch (expr) {
        .prefix => |ref| {
            const pe = g.node(ref).prefix_expr;
            if (pe.suffixes.len() >= 1) {
                const last = pe.suffixes.len() - 1;
                const suffix = g.node(g.data(pe.suffixes.at(last).?)).prefix_expr_suffix;
                return switch (suffix) {
                    .args, .methodargs => true,
                    else => false,
                };
            }
        },
        else => {},
    }

    return false;
}

fn genReturn(g: *Gen, maybe_expr_list: ?Node.Range) Error!void {
    if (maybe_expr_list) |expr_list| {
        const base: Operand.R = @enumFromInt(g.f.ra.next);

        blk: {
            if (expr_list.len() == 1) {
                const first_expr = g.node(g.data(expr_list.at(0).?)).expr;
                if (g.isFunctionCall(first_expr)) {
                    const r = try g.f.ra.allocTemp();
                    // This is ugly, should be able to pass this along in a better manner.
                    g.f.should_tailcall = true;
                    defer g.f.should_tailcall = false;
                    try g.genExprStore(first_expr, r);
                    break :blk;
                }
            }

            for (expr_list.start..expr_list.end) |i| {
                const r = try g.f.ra.allocTemp();
                try g.genExprStore(g.node(g.data(i)).expr, r);
            }
        }

        const count: u8 = @intCast(expr_list.len());
        try g.emit(.@"return", .{ .a = base, .b = @enumFromInt(count) });
    }
}

fn genNode(g: *Gen, index: Node.Ref) Error!void {
    switch (g.node(index)) {
        .chunk, .invalid => unreachable,
        .empty_statement => {},
        .attr_list_decl => |a| try g.genAttrListDecl(a),
        .var_list_decl => |v| try g.genVarListDecl(v),
        .function_call => |f| {
            const r = try g.f.ra.allocTemp();
            defer g.f.ra.free(r);
            _ = try g.genPrefixExpr(g.node(f.prefix_expr).prefix_expr, r);
        },
        .function => |f| {
            const r = try g.f.ra.allocTemp();
            defer g.f.ra.free(r);
            _ = try g.genClosure(f, r);
        },
        .for_numeric => |f| try g.genForNumeric(f),
        .for_in => |f| try g.genForIn(f),
        .@"if" => |f| try g.genIf(f),
        .@"break" => {}, // TODO
        // below items all require inspection, many of these are unreachable except as a sub-node
        .block,
        .label,
        .goto,
        .@"var",
        .@"while",
        .repeat,
        .function_params,
        .function_body,
        .function_name,
        .attr_name,
        .attr_name_list,
        .table_constructor,
        .table_field,
        .args,
        .expr,
        .expr_list,
        .prefix_expr,
        .prefix_expr_suffix,
        => unreachable,
    }
}

fn genIf(g: *Gen, f: Node.If) Error!void {
    var i: usize = 0;
    while (i < f.exprs_and_blocks.len()) : (i += 2) {
        const expr = g.data(f.exprs_and_blocks.at(i).?);
        const block = g.data(f.exprs_and_blocks.at(i + 1).?);

        const target = try g.f.ra.allocTemp();
        defer g.f.ra.free(target);

        const expr_target = try g.f.ra.allocTemp();
        defer g.f.ra.free(expr_target);

        try g.genExprStore(g.node(expr).expr, target);
        try g.genBlock(g.node(block).block);
    }

    if (f.else_block) |block| {
        try g.genBlock(g.node(block).block);
    }
}

// Resolve a function name, storing the result in a register.
fn genFuncName(g: *Gen, f: Node.FunctionName) Error!Operand.RK {
    std.debug.assert(f.names.len() != 0);

    if (f.names.len() == 1) {
        return try g.constant(.{ .string = g.p.data_ip.items[f.names.start] });
    }

    const r = try g.f.ra.allocTemp();

    const first_i = f.names.start;
    const first_name = g.p.data_ip.items[first_i];
    const globals = try g.upval(try g.env());
    try g.emit(.gettabup, .{ .a = r, .b = @enumFromInt(globals.index), .c = try g.constant(.{ .string = first_name }) });

    for (f.names.start + 1..f.names.end) |i| {
        const name = g.p.data_ip.items[i];
        try g.emit(.gettable, .{ .a = r, .b = .register(r), .c = try g.constant(.{ .string = name }) });
    }

    if (f.last) |last| {
        try g.emit(.gettable, .{ .a = r, .b = .register(r), .c = try g.constant(.{ .string = last }) });
    }

    return .register(r);
}

// Note: Rewrite `function a` syntax into `a = function` syntax.
fn genClosure(g: *Gen, f: Node.Function, r: Operand.R) Error!void {
    const index = g.f.closures.items.len;

    try g.emit(.closure, .{ .a = r, .bx = @enumFromInt(@as(u18, @intCast(index))) });
    if (f.name) |name| {
        const fn_name = g.node(name).function_name;

        switch (f.scope) {
            .global => {
                const globals = try g.upval(try g.env());
                const table = try g.genFuncName(fn_name);
                defer g.f.ra.freeOperand(table);
                try g.emit(.settabup, .{ .a = @enumFromInt(globals.index), .b = table, .c = .register(r) });
            },
            .local => {
                const ip_index = fn_name.names.at(0).?;
                const ip = g.p.data_ip.items[ip_index];

                const fr = try g.f.ra.allocLocal();
                try g.f.locals.put(g.gpa, ip, .{ .value = .function, .register = fr });
            },
        }
    }

    try g.f.closures.append(g.gpa, .{ .parent = g.f });
    // do not require stable pointers, as closures is in the context of this function, so the
    // reference will remain valid until we reset back to the parent.
    g.f = &g.f.closures.items[index];
    const fb = g.node(f.body).function_body;
    try g.genBlockClosingReturn(g.node(fb.block).block); // TODO: Handle arguments
    g.f = g.f.parent.?;
}

fn genForIn(g: *Gen, f: Node.ForIn) Error!void {
    const generator = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for generator)"), .{ .value = .nil, .register = generator });

    // TODO: Handle a list of expressions
    const first_expr = g.data(f.exprs.at(0).?);
    const expr = g.node(first_expr).expr;
    try g.genExprStore(expr, generator);

    const state = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for state)"), .{ .value = .nil, .register = state });

    const control = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for control)"), .{ .value = .{ .integer = 1 }, .register = control });

    for (f.names.start..f.names.end) |ref| {
        const name = g.p.data_ip.items[ref];
        // TODO: Ensure we do a move to the required register if the local was an earlier name?
        try g.f.locals.put(g.gpa, name, .{ .value = .nil, .register = try g.f.ra.allocLocal() });
    }

    const tfor_begin = g.pc();
    try g.emit(.jmp, undefined); // back-patch
    try g.genBlock(g.node(f.block).block);
    try g.emit(.tforcall, .{ .a = generator, .b = .omit, .c = @enumFromInt(f.names.len()) });
    const tfor_end = g.pc();
    try g.emit(.tforloop, .{ .a = control, .sbx = .from(Operand.Jmp.excess + tfor_begin - tfor_end) });
    try g.patch(tfor_begin, .jmp, .{ .a = generator, .sbx = .from(Operand.Jmp.excess + tfor_end - tfor_begin - 1) });
}

fn genForNumeric(g: *Gen, f: Node.ForNumeric) Error!void {
    const initial = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for index)"), .{ .value = .nil, .register = initial });
    try g.genExprStore(g.node(f.initial).expr, initial);

    const limit = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for limit)"), .{ .value = .nil, .register = limit });
    try g.genExprStore(g.node(f.limit).expr, limit);

    const step = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, try g.p.ip.intern(g.gpa, "(for step)"), .{ .value = .{ .integer = 1 }, .register = step });
    if (f.step) |s| try g.genExprStore(g.node(s).expr, step);

    // NOTE: lexical scoping
    const loop = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, f.name, .{ .value = .nil, .register = loop });

    // back-patched once we know the jmp offset
    const for_begin = g.pc();
    try g.emit(.forprep, undefined);
    try g.genBlock(g.node(f.block).block);
    const for_end = g.pc();
    try g.emit(.forloop, .{ .a = initial, .sbx = .from(Operand.Jmp.excess + for_begin - for_end) });
    try g.patch(for_begin, .forprep, .{ .a = initial, .sbx = .from(Operand.Jmp.excess + for_end - for_begin - 1) });
}

// e.g. a, b = 0, 1, f()
// f() is discarded, but we still want to execute each expression in the case it has side-effects.
fn genAssignExcessExprs(g: *Gen, expr_list: Node.Range, start: usize) Error!void {
    if (start > expr_list.len()) return;

    for (expr_list.start + start..expr_list.end) |i| {
        const r = try g.f.ra.allocTemp();
        defer g.f.ra.free(r);
        const expr = g.data(i);
        try g.genExprStore(g.node(expr).expr, r);
    }
}

fn genAttrListDecl(g: *Gen, attr_list_decl: Node.AttrListDecl) Error!void {
    const names_count = attr_list_decl.names.len();
    const exprs_count = if (attr_list_decl.exprs) |exprs| exprs.len() else 0;

    var name_regs: [32]Operand.R = undefined;
    if (names_count > 32) @panic("max 32 supported local assignment at once");

    // try allocate locals in advance, store base pointer which we iterate over when computing expressions
    // we may have already allocated the local in which case re-use the existing register.
    for (attr_list_decl.names.start..attr_list_decl.names.end, 0..) |i, offset| {
        const an = g.node(g.data(i)).attr_name;
        if (an.attr) |_| {} // TODO: handle const + close

        if (g.f.locals.getEntry(an.name)) |entry| {
            name_regs[offset] = entry.value_ptr.register;
        } else {
            const r = try g.f.ra.allocLocal();
            try g.f.locals.put(g.gpa, an.name, .{ .value = .nil, .register = r });
            name_regs[offset] = r;
        }
    }

    // compute expressions, note that we need to compute all expressions prior to storing, as
    // consider the swap case `a, b = b, a`. TODO
    // We should be able to optimize and see if we alias any of the locals and need to spill.
    var nil_run_len: u8 = 0;
    if (attr_list_decl.exprs) |exprs| {
        const pairs_count = @min(names_count, exprs_count);
        for (0..pairs_count) |offset| {
            const e = g.node(g.data(exprs.at(offset).?)).expr;
            if (e == .nil) {
                nil_run_len += 1;
            } else if (e == .vararg) {
                if (nil_run_len != 0) {
                    try g.emit(.loadnil, .{ .a = name_regs[offset - nil_run_len], .b = @enumFromInt(nil_run_len - 1) });
                    nil_run_len = 0;
                }
                const remaining = names_count - offset;
                try g.emit(.vararg, .{ .a = name_regs[offset], .b = @enumFromInt(remaining + 1) });
                return;
            } else {
                if (nil_run_len != 0) {
                    try g.emit(.loadnil, .{ .a = name_regs[offset - nil_run_len], .b = @enumFromInt(nil_run_len - 1) });
                    nil_run_len = 0;
                }
                try g.genExprStore(e, name_regs[offset]);
            }
        }
        if (nil_run_len != 0) {
            try g.emit(.loadnil, .{ .a = name_regs[pairs_count - nil_run_len], .b = @enumFromInt(nil_run_len - 1) });
            nil_run_len = 0;
        }

        if (names_count < exprs_count) {
            const tmp = try g.f.ra.allocTemp();
            defer g.f.ra.free(tmp);
            for (pairs_count..exprs_count) |offset| {
                const e = g.node(g.data(exprs.at(offset).?)).expr;
                if (e == .nil or e == .vararg) {
                    // ignore, nothing to assign to
                } else {
                    _ = try g.genExpr(e, tmp);
                }
            }
        } else if (exprs_count < names_count) {
            // TODO: if final entry was a function call, need to catch earlier and shouldn't emit this loadnil.
            try g.emit(.loadnil, .{ .a = name_regs[exprs_count], .b = @enumFromInt(names_count - exprs_count - 1) });
        } else {
            // equal
        }
    } else {
        var s: usize = 0;
        var e: usize = 0;

        while (e < names_count) {
            while (e + 1 < names_count and @intFromEnum(name_regs[e]) + 1 == @intFromEnum(name_regs[e + 1])) e += 1;
            try g.emit(.loadnil, .{ .a = name_regs[s], .b = @enumFromInt(e - s) });
            e += 1;
            s = e;
        }
    }
}

fn genVarListDecl(g: *Gen, var_list_decl: Node.VarListDecl) Error!void {
    for (var_list_decl.vars.start..var_list_decl.vars.end, 0..) |i, j| {
        const maybe_expr = if (var_list_decl.exprs.at(j)) |ref| g.data(ref) else null;
        try g.genVar(g.node(g.data(i)).@"var", maybe_expr);
    }
    try g.genAssignExcessExprs(var_list_decl.exprs, var_list_decl.vars.len());
}

fn foldExpr(g: *Gen, expr: Node.Expr) Error!?Value {
    return switch (expr) {
        .integer => |i| .{ .integer = i },
        .float => |f| .{ .number = f },
        .string => |s| .{ .string = s },
        .true => .{ .bool = true },
        .false => .{ .bool = false },
        .binary => |e| {
            const lhs = g.node(e.expr1).expr;
            const lv = try g.foldExpr(lhs) orelse return null;

            const rhs = g.node(e.expr2).expr;
            const rv = try g.foldExpr(rhs) orelse return null;

            // If e1 or e2 is a float, coerce to a float for working
            if (lv == .integer and rv == .integer and
                e.op != .div) // float division
            {
                const a = lv.integer;
                const b = rv.integer;

                if (switch (e.op) {
                    .add => a + b,
                    .sub => a - b,
                    .mul => a * b,
                    .mod => if (b > 0) @mod(a, b) else null,
                    .pow => std.math.pow(i64, a, b),
                    .idiv => if (b != 0) @divFloor(a, b) else null,
                    .band => a & b,
                    .bor => a | b,
                    .bxor => a ^ b,
                    .shl => std.math.shl(i64, a, b),
                    .shr => std.math.shr(i64, a, b),
                    else => null,
                }) |result| {
                    return .{ .integer = result };
                }
            } else {
                const a: f64 = switch (lv) {
                    .number => |f| f,
                    .integer => |i| @floatFromInt(i),
                    else => return null,
                };
                const b: f64 = switch (rv) {
                    .number => |f| f,
                    .integer => |i| @floatFromInt(i),
                    else => return null,
                };

                if (switch (e.op) {
                    .add => a + b,
                    .sub => a - b,
                    .mul => a * b,
                    .pow => std.math.pow(f64, a, b),
                    .div, .idiv => if (b != 0) a / b else null,
                    else => null,
                }) |result| {
                    return .{ .number = result };
                }
            }

            return null;
        },
        .unary => |e| {
            const lhs = g.node(e.expr1).expr;
            const lv = try g.foldExpr(lhs) orelse return null;

            // If e1 or e2 is a float, coerce to a float for working
            switch (lv) {
                .integer => |a| {
                    if (switch (e.op) {
                        .negation => -a,
                        .bnot => ~a,
                        else => null,
                    }) |result| {
                        return .{ .integer = result };
                    }
                },
                .number => |a| {
                    if (switch (e.op) {
                        .negation => -a,
                        else => null,
                    }) |result| {
                        return .{ .number = result };
                    }
                },
                .bool => |a| if (e.op == .not) return .{ .bool = !a },
                else => {},
            }

            return null;
        },
        .prefix => |pe| {
            const prefix_expr = g.node(pe).prefix_expr;
            if (prefix_expr.suffixes.len() != 0) return null;
            return switch (prefix_expr.base) {
                .expr => |e| (try g.foldExpr(g.node(e).expr)) orelse null,
                .name => null,
            };
        },
        .nil, .vararg, .function, .table => null,
    };
}

// Renders a move appropriate for the given value to the target register.
fn emitMove(g: *Gen, target: Operand.R, value: Value) Error!Operand.RK {
    switch (value) {
        .nil => {
            try g.emit(.loadnil, .{ .a = target, .b = .register(target) });
            return .register(target);
        },
        .bool => |b| {
            try g.emit(.loadbool, .{ .a = target, .b = .bool(b), .c = .zero });
            return .register(target);
        },
        .integer, .number, .string => {
            try g.emit(.loadk, .{ .a = target, .bx = .fromRK(try g.constant(value)) });
            return .register(target);
        },
        else => {
            @panic("unsupported");
        },
    }
}

// Generate an expression, storing the result in the register `target`.
fn genExprStore(g: *Gen, expr: Node.Expr, target: Operand.R) Error!void {
    const store = try g.genExpr(expr, target);
    switch (store.class()) {
        .constant => {
            const index: u8 = @truncate(@intFromEnum(store));
            const value = g.f.constants_pool.items[index];
            _ = try g.emitMove(target, value);
        },
        .register => if (@intFromEnum(store) != @intFromEnum(target)) {
            try g.emit(.move, .{ .a = target, .b = store });
        },
    }
}

// Generate an expression, using `target` as a hint where to store the result.
// The result may be a constant or a register and not be equal to `target`.
// If this is a requirement, use `genExprStore`.
fn genExpr(g: *Gen, expr: Node.Expr, target_hint: Operand.R) Error!Operand.RK {
    return switch (expr) {
        .nil => return g.emitMove(target_hint, .nil),
        .integer, .float, .string => return try g.constant(try g.foldExpr(expr) orelse unreachable),
        .true, .false => return try g.emitMove(target_hint, .{ .bool = expr == .true }),
        .prefix => |e| try g.genPrefixExpr(g.node(e).prefix_expr, target_hint),
        .binary => |e| {
            // TODO: If lhs or rhs folded, get the partial fold result back so we avoid excess work.
            if (try g.foldExpr(expr)) |folded| return try g.emitMove(target_hint, folded);

            const lhs = g.node(e.expr1).expr;
            const ltmp = try g.f.ra.allocTemp();
            const lv = if (try g.foldExpr(lhs)) |folded| try g.constant(folded) else try g.genExpr(lhs, ltmp);
            defer g.f.ra.free(ltmp);

            const rtmp = try g.f.ra.allocTemp();
            const rhs = g.node(e.expr2).expr;
            const rv = if (try g.foldExpr(rhs)) |folded| try g.constant(folded) else try g.genExpr(rhs, rtmp);
            defer g.f.ra.free(rtmp);

            switch (e.op) {
                inline .add, .sub, .mul, .mod, .pow, .div, .idiv, .band, .bor, .bxor, .shl, .shr => |op| {
                    try g.emit(.fromBinary(op), .{ .a = target_hint, .b = lv, .c = rv });
                    return .register(target_hint);
                },
                // concat must operate on registers. Further, it is more efficient to provide a range of registers
                // and collapse, this should be done during parse.
                .concat => {
                    try g.emit(.concat, .{ .a = target_hint, .b = try g.emitLoadReg(lv), .c = try g.emitLoadReg(rv) });
                    return .register(target_hint);
                },
                inline .gt, .gt_eq, .lt, .lt_eq, .eq, .neq => |op| {
                    // TODO: invert op if gt, ge, etc.
                    // TODO: Handle this in the same way for if
                    try g.emit(.fromBinary(op), .{ .a = .one, .b = lv, .c = rv });
                    try g.emit(.jmp, .{ .a = .zero, .sbx = .from(Operand.Jmp.excess + 1) }); // TODO .zero
                    try g.emit(.loadbool, .{ .a = target_hint, .b = .zero, .c = .one });
                    try g.emit(.loadbool, .{ .a = target_hint, .b = .one, .c = .zero });
                    return .register(target_hint);
                },
                .@"and", .@"or" => |op| {
                    const ev: u1 = if (op == .@"and") 0 else 1;

                    if (@intFromEnum(target_hint) == @intFromEnum(lv)) {
                        try g.emit(.@"test", .{ .a = target_hint, .b = .zero, .c = @enumFromInt(ev) });
                    } else {
                        try g.emit(.testset, .{ .a = target_hint, .b = lv, .c = @enumFromInt(ev) });
                    }

                    try g.emit(.jmp, .{ .a = .zero, .sbx = .from(Operand.Jmp.excess + 1) });
                    try g.emit(.move, .{ .a = target_hint, .b = rv });
                    return .register(target_hint);
                },
            }
        },
        .unary => |e| {
            if (try g.foldExpr(expr)) |folded| return try g.emitMove(target_hint, folded);

            const lhs = g.node(e.expr1).expr;
            const lv = if (try g.foldExpr(lhs)) |folded| try g.constant(folded) else try g.genExpr(lhs, target_hint);

            switch (e.op) {
                inline .negation, .bnot, .not, .length => |op| {
                    // TODO: not requires loadbool, not loadk
                    try g.emit(.fromUnary(op), .{ .a = target_hint, .b = try g.emitLoadReg(lv) });
                    return .register(target_hint);
                },
            }
        },
        .table => |ref| {
            const maybe_tc = g.node(ref).table_constructor;
            const tc_counts = g.countTableConstructor(maybe_tc);
            try g.emit(.newtable, .{
                .a = target_hint,
                .b = @enumFromInt(fpbFromInt(tc_counts.array)),
                .c = @enumFromInt(fpbFromInt(tc_counts.hash)),
            });

            if (maybe_tc) |tc| {
                try g.genTableConstructor(target_hint, tc);
            }
            return .register(target_hint);
        },
        .function => |f| {
            try g.genClosure(g.node(f).function, target_hint);
            return .register(target_hint);
        },
        // TODO: May need special handling or require a target
        .vararg => {
            try g.emit(.vararg, .{ .a = target_hint, .b = .register(target_hint.offset(1)) });
            return .register(target_hint);
        },
    };
}

// eeeeexxx
//
// 1xxx*2^(eeeee-1) if eeeee > 0
// xxx if eeeee = 0
pub fn intFromFpb(n: u8) usize {
    if (n < 8) return n;
    const shift: u3 = @intCast((n / 8) - 1);
    return ((n % 8) + 8) << shift;
}
test intFromFpb {
    try std.testing.expectEqual(56, intFromFpb(30));
}
pub fn fpbFromInt(n: usize) u8 {
    if (n < 8) return @intCast(n);
    var x = n;
    var e: usize = 0;
    while (x >= (8 << 4)) {
        x = (x + 0xf) >> 4;
        e += 4;
    }
    while (x >= (8 << 1)) {
        x = (x + 1) >> 1;
        e += 1;
    }

    // ugly
    const l: u8 = @intCast((e + 1) << 3);
    const r0: isize = @as(isize, @intCast(x)) - 8;
    const r1: usize = @bitCast(r0);
    return l | @as(u8, @truncate(r1));
}
test fpbFromInt {
    try std.testing.expectEqual(8, fpbFromInt(8));
    try std.testing.expectEqual(30, fpbFromInt(55));
}

const TableConstructorCount = struct {
    array: usize = 0,
    hash: usize = 0,
};

fn countTableConstructor(g: *Gen, maybe_tc: ?Node.Range) TableConstructorCount {
    var count: TableConstructorCount = .{};
    if (maybe_tc) |tc| {
        for (tc.start..tc.end) |i| {
            switch (g.node(g.data(i)).table_field) {
                .bare => count.array += 1,
                .named => count.hash += 1,
                else => unreachable,
            }
        }
    }
    return count;
}

fn genTableConstructor(g: *Gen, table: Operand.R, tc: Node.Range) !void {
    var offset: usize = 0;
    while (offset < tc.len()) {
        const batch_count = @min(tc.end - (tc.start + offset), fields_per_flush);
        const batch_block = offset / fields_per_flush;
        const base = try g.f.ra.allocTempBlock(batch_count);

        var is_setlist = false;
        var is_final_varargs = false;
        for (0..batch_count) |i| {
            const index = tc.at(i + offset).?;
            switch (g.node(g.data(index)).table_field) {
                .bare => |e| {
                    const expr = g.node(e).expr;
                    try g.genExprStore(expr, base.offset(i));
                    is_setlist = true;

                    // if last argument is a function-call or varargs operator, setlist should be set to read from
                    // top of the stack.
                    // TODO: support varargs `...` here as well
                    if (offset + i + 1 == tc.len()) is_final_varargs = g.isFunctionCall(expr);
                },
                .named => |e| {
                    try g.emit(.settable, .{
                        .a = table,
                        .b = try g.constant(.{ .string = e.name }),
                        .c = try g.genExpr(g.node(e.expr).expr, base),
                    });
                },
                else => @panic("unsupported"),
            }
        }

        if (is_setlist) {
            try g.emit(.setlist, .{
                .a = table,
                .b = if (is_final_varargs) @enumFromInt(0) else @enumFromInt(batch_count),
                .c = @enumFromInt(batch_block + 1),
            });
        }

        g.f.ra.freeBlock(base, batch_count);
        offset += batch_count;
    }
}

fn emitLoadReg(g: *Gen, op: Operand.RK) !Operand.RK {
    switch (op.class()) {
        .constant => {
            const r = try g.f.ra.allocTemp();
            try g.emit(.loadk, .{ .a = r, .bx = .fromRK(op) });
            return .register(r);
        },
        .register => return op,
    }
}

// Find an upvalue by name in a parent scope. Recurse up parents if not found in current scope.
fn getUpvalParent(g: *Gen, f: *Function, name: InternPool.Ref) Error!?Upvalue {
    if (f.locals.getEntry(name)) |entry| {
        return .{
            .name = name,
            .in_stack = false,
            .index = @intFromEnum(entry.value_ptr.register),
        };
    } else if (f.upvalues.get(name)) |entry| {
        return entry;
    } else if (f.parent) |parent| {
        if (try g.getUpvalParent(parent, name)) |entry| {
            return try g.upval(entry);
        }
    }
    return null;
}

// Find an upval by name. Recurse up parents if not found in current scope,
// creating upval records as needed along the chain.
//
// TODO: Return the actual upval and not just a reg.
// TODO: Intermediate upvals are not stored.
fn getUpval(g: *Gen, f: *Function, name: InternPool.Ref) Error!?Upvalue {
    if (f.upvalues.get(name)) |entry| {
        return entry;
    } else if (f.parent) |parent| {
        if (try g.getUpvalParent(parent, name)) |entry| {
            return try g.upval(entry);
        }
    }
    return null;
}

fn genPrefixExpr(g: *Gen, pe: Node.PrefixExpr, target_hint: Operand.R) Error!Operand.RK {
    const nr: Operand.RK = blk: switch (pe.base) {
        .expr => |expr| {
            const n = g.node(expr).expr;
            break :blk try g.genExpr(n, target_hint);
        },
        .name => |ref| {
            if (g.f.locals.getEntry(ref)) |entry| {
                break :blk .register(entry.value_ptr.register);
            } else if (try g.getUpval(g.f, ref)) |entry| {
                try g.emit(.getupval, .{ .a = target_hint, .b = @enumFromInt(entry.index) });
                break :blk .register(target_hint);
            } else {
                const globals = try g.upval(try g.env());
                try g.emit(.gettabup, .{ .a = target_hint, .b = @enumFromInt(globals.index), .c = try g.constant(.{ .string = ref }) });
                break :blk .register(target_hint);
            }
        },
    };

    // RK
    for (pe.suffixes.start..pe.suffixes.end) |i| {
        const suffix = g.node(g.data(i)).prefix_expr_suffix;
        switch (suffix) {
            .indexed => |expr| {
                const tmp = try g.f.ra.allocTemp();
                defer g.f.ra.free(tmp);

                const ie = g.node(expr).expr;
                const id = try g.genExpr(ie, tmp);
                try g.emit(.gettable, .{ .a = .fromRK(nr), .b = nr, .c = id });
            },
            .member => |s| {
                try g.emit(.gettable, .{ .a = .fromRK(nr), .b = nr, .c = try g.constant(.{ .string = s }) });
            },
            .args => |args| try g.genCallArgs(nr, g.node(args).args),
            .methodargs => |mc| {
                // TODO: May need to adjust nr
                try g.emit(.self, .{ .a = .fromRK(nr), .b = nr, .c = try g.constant(.{ .string = mc.name }) });
                try g.genCallArgs(nr, g.node(mc.args).args);
            },
        }
    }

    return nr;
}

fn emitCall(g: *Gen, a: Operand.R, b: Operand.RK, c: Operand.RK) !void {
    if (g.f.should_tailcall) {
        std.debug.assert(@intFromEnum(c) == 0);
        try g.emit(.tailcall, .{ .a = a, .b = b, .c = .zero });
    } else {
        try g.emit(.call, .{ .a = a, .b = b, .c = c });
    }
}

fn genCallArgs(g: *Gen, nr: Operand.RK, args: Node.Args) !void {
    switch (args) {
        .expr_list => |maybe_expr_list| {
            if (maybe_expr_list) |expr_list| {
                // Reserve caller arguments
                const arg_count: u8 = @intCast(expr_list.len());
                const base = try g.f.ra.allocTempBlock(arg_count);

                for (expr_list.start..expr_list.end, 0..) |e, offset| {
                    const rl = base.offset(offset);
                    const expr = g.node(g.data(e)).expr;
                    try g.genExprStore(expr, rl);
                }

                // TODO: How to know how many return values we need to capture here?
                // Should know that this prefix_expr results in the values stored on the
                // stack and can just call a successive call.
                //
                // How to handle multiple return.
                try g.emitCall(.fromRK(nr), @enumFromInt(arg_count + 1), .zero);
                g.f.ra.freeBlock(base, arg_count);
            } else {
                try g.emitCall(.fromRK(nr), .one, .zero);
            }
        },
        .string => |s| {
            try g.emitCall(.fromRK(nr), try g.constant(.{ .string = s }), .zero);
        },
        .table_constructor => unreachable,
    }
}

fn genVar(g: *Gen, @"var": Node.Var, maybe_expr: ?Node.Ref) !void {
    const pe = g.node(@"var".prefix_expr).prefix_expr;

    if (maybe_expr == null) return;
    const expr = maybe_expr.?;

    // if no suffixes, store directly into the name
    if (pe.suffixes.len() == 0) {
        switch (pe.base) {
            .expr => @panic("unsupported"),
            .name => |ref| {
                if (g.f.locals.getEntry(ref)) |entry| {
                    const target = entry.value_ptr.register;
                    const e = g.node(expr).expr;
                    try g.genExprStore(e, target);
                } else if (try g.getUpval(g.f, ref)) |entry| {
                    const tmp = try g.f.ra.allocTemp();
                    defer g.f.ra.free(tmp);
                    const e = g.node(expr).expr;
                    try g.genExprStore(e, tmp);
                    try g.emit(.setupval, .{
                        .a = @enumFromInt(entry.index),
                        .b = .register(tmp),
                    });
                } else {
                    const pei = try g.constant(.{ .string = ref });
                    const tmp = try g.f.ra.allocTemp();
                    defer g.f.ra.free(tmp);

                    const e = g.node(expr).expr;
                    try g.genExprStore(e, tmp);
                    const globals = try g.upval(try g.env());
                    try g.emit(.settabup, .{ .a = @enumFromInt(globals.index), .b = pei, .c = .register(tmp) });
                }
            },
        }

        return;
    }

    // if we have suffixes, we want to perform a load of everything but the last suffix, and then a store once
    // we have the final location.
    const base_pe_target = try g.f.ra.allocTemp();
    defer g.f.ra.free(base_pe_target);

    const base_pe: Node.PrefixExpr = .{
        .base = pe.base,
        .suffixes = .{
            .start = pe.suffixes.start,
            .end = pe.suffixes.end - 1,
        },
    };

    // TODO: assume we always just to a gettable/settable.
    const r = try g.genPrefixExpr(base_pe, base_pe_target);
    std.debug.assert(r.class() == .register);

    const last_suffix = g.node(g.data(pe.suffixes.end - 1)).prefix_expr_suffix;
    switch (last_suffix) {
        .indexed => |index_expr| {
            const index_tmp = try g.f.ra.allocTemp();
            defer g.f.ra.free(index_tmp);
            const index_r = try g.genExpr(g.node(index_expr).expr, index_tmp);

            const tmp = try g.f.ra.allocTemp();
            defer g.f.ra.free(tmp);
            const tmp_r = try g.genExpr(g.node(expr).expr, tmp);
            try g.emit(.settable, .{ .a = .fromRK(r), .b = index_r, .c = tmp_r });
        },
        .member => |name| {
            const tmp = try g.f.ra.allocTemp();
            defer g.f.ra.free(tmp);
            const tmp_r = try g.genExpr(g.node(expr).expr, tmp);
            try g.emit(.settable, .{ .a = .fromRK(r), .b = try g.constant(.{ .string = name }), .c = tmp_r });
        },
        // i think we can't have a function-call as an lvalue but probably wrong
        .args, .methodargs => unreachable,
    }
}

fn genVarLocal(g: *Gen, an: Node.AttributeName, maybe_expr: ?Node.Ref) !void {
    if (an.attr) |_| {} // TODO: handle const + close

    const r = try g.f.ra.allocLocal();
    try g.f.locals.put(g.gpa, an.name, .{ .value = .nil, .register = r });

    if (maybe_expr) |expr| {
        const e = g.node(expr).expr;
        try g.genExprStore(e, r);
    }
}

fn env(g: *Gen) !Upvalue {
    return .{
        .name = try g.p.ip.intern(g.gpa, "_ENV"),
        .in_stack = true,
        .index = 0,
    };
}

fn upval(g: *Gen, upvalue: Upvalue) !Upvalue {
    const entry = try g.f.upvalues.getOrPut(g.gpa, upvalue.name);
    entry.value_ptr.* = upvalue;
    return entry.value_ptr.*;
}

fn constant(g: *Gen, value: Value) !Operand.RK {
    const entry = try g.f.constants.getOrPut(g.gpa, value.hash());
    if (!entry.found_existing) {
        const index: Value.Ref = @enumFromInt(g.f.constants_pool.items.len);
        try g.f.constants_pool.append(g.gpa, value);
        entry.value_ptr.* = index;
    }

    const kst: Operand.Address = .from(@intCast(entry.index));
    if (kst.toRK()) |rk| {
        return rk;
    } else {
        const r = try g.f.ra.allocTemp();
        try g.emit(.loadk, .{ .a = r, .bx = kst });
        return .register(r);
    }
}

fn node(g: *Gen, index: Node.Ref) Node {
    return g.p.nodes.items[index.toInt()];
}

fn data(g: *Gen, index: usize) Node.Ref {
    return g.p.data.items[index];
}

fn pc(g: *Gen) u18 {
    return @intCast(g.f.code.items.len);
}

fn emit(g: *Gen, comptime opcode: Instruction.OpCode, t: Instruction.OpCode.Type(opcode)) !void {
    try g.f.code.append(g.gpa, .from(opcode, t));
}
fn patch(g: *Gen, index: usize, comptime opcode: Instruction.OpCode, t: Instruction.OpCode.Type(opcode)) !void {
    g.f.code.items[index] = .from(opcode, t);
}
