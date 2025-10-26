const std = @import("std");
const Gen = @import("Gen.zig");
const InternPool = @import("InternPool.zig");
const Node = @import("Parse.zig").Node;

pub const Instruction = packed struct {
    comptime {
        std.debug.assert(@sizeOf(Instruction) == 4);
        for (&.{ AB, ABC, Ax, ABx, AsBx }) |ty| {
            std.debug.assert(@bitSizeOf(ty) == 26);
        }
    }

    opcode: OpCode,
    ax: u26,

    pub const OpCode = enum(u6) {
        move,
        loadk,
        loadkx,
        loadbool,
        loadnil,
        getupval,
        gettabup,
        gettable,
        settabup,
        setupval,
        settable,
        newtable,
        self,
        add,
        sub,
        mul,
        mod,
        pow,
        div,
        idiv,
        band,
        bor,
        bxor,
        shl,
        shr,
        unm,
        bnot,
        not,
        len,
        concat,
        jmp,
        eq,
        lt,
        le,
        @"test",
        testset,
        call,
        tailcall,
        @"return",
        forloop,
        forprep,
        tforloop,
        tforcall,
        setlist,
        closure,
        vararg,

        pub fn Type(comptime opcode: OpCode) type {
            return switch (opcode) {
                .move,
                .loadnil,
                .getupval,
                .setupval,
                .unm,
                .bnot,
                .not,
                .len,
                .@"return",
                .vararg,
                => AB,

                .loadbool,
                .gettabup,
                .gettable,
                .settabup,
                .settable,
                .newtable,
                .self,
                .add,
                .sub,
                .mul,
                .mod,
                .pow,
                .div,
                .idiv,
                .band,
                .bor,
                .bxor,
                .shl,
                .shr,
                .concat,
                .eq,
                .lt,
                .le,
                .@"test",
                .testset,
                .call,
                .tailcall,
                .tforcall,
                .setlist,
                => ABC,

                .loadk,
                .loadkx,
                .closure,
                => ABx,

                .jmp,
                .forloop,
                .forprep,
                .tforloop,
                => AsBx,
            };
        }

        pub fn fromUnary(comptime op: Node.Expr.Unary.Op) Instruction.OpCode {
            return switch (op) {
                .negation => .unm,
                .bnot => .bnot,
                .not => .not,
                .length => .len,
            };
        }

        pub fn fromBinary(comptime op: Node.Expr.Binary.Op) Instruction.OpCode {
            return switch (op) {
                .add => .add,
                .sub => .sub,
                .mul => .mul,
                .pow => .pow,
                .mod => .mod,
                .div => .div,
                .idiv => .idiv,
                .band => .band,
                .bor => .bor,
                .bxor => .bxor,
                .shl => .shl,
                .shr => .shr,
                .concat => .concat,
                .@"and", .@"or" => unreachable, // .test, .testset
                .lt, .gt => .lt,
                .lt_eq, .gt_eq => .le,
                .eq, .neq => .eq,
            };
        }
    };

    pub const Operand = struct {
        // register
        pub const R = enum(u8) {
            _,

            pub const zero: R = @enumFromInt(0);
            pub const one: R = @enumFromInt(1);

            pub fn offset(r: R, x: anytype) R {
                return @enumFromInt(@intFromEnum(r) + @as(u8, @intCast(x)));
            }

            pub fn fromRK(rk: RK) R {
                std.debug.assert(rk.class() == .register);
                return @enumFromInt(@intFromEnum(rk));
            }

            pub fn format(
                op: R,
                writer: *std.io.Writer,
            ) !void {
                try writer.print("{}", .{@intFromEnum(op)});
            }
        };

        // register or constant
        pub const RK = enum(u9) {
            _,

            pub const zero: RK = @enumFromInt(0);
            pub const one: RK = @enumFromInt(1);
            pub const omit: RK = .zero;

            pub const Class = enum {
                register,
                constant,
            };

            const constant_tag = 0b1_00000000;

            pub fn constant(value: u8) RK {
                return @enumFromInt(constant_tag | @as(u9, value));
            }

            pub fn register(value: R) RK {
                return @enumFromInt(@intFromEnum(value));
            }

            pub fn @"bool"(value: bool) RK {
                return @enumFromInt(@intFromBool(value));
            }

            pub fn class(op: RK) Class {
                return if (@intFromEnum(op) & constant_tag != 0) .constant else .register;
            }

            pub fn format(
                op: RK,
                writer: *std.io.Writer,
            ) !void {
                // Note: Some cases such as RETURN we don't want to render the constant prefix
                // since it actually doesn't refer to the constant table. Need another way of indicating.
                const value: u8 = @truncate(@intFromEnum(op));
                switch (op.class()) {
                    .constant => try writer.print("-{}", .{value}),
                    .register => try writer.print("{}", .{value}),
                }
            }
        };

        // address
        pub const Address = enum(u18) {
            _,

            pub fn from(value: u18) Address {
                return @enumFromInt(value);
            }

            pub fn fromRK(value: RK) Address {
                std.debug.assert(value.class() == .constant);
                const v: u8 = @truncate(@intFromEnum(value));
                return @enumFromInt(v);
            }

            pub fn toRK(value: Address) ?RK {
                const v: u18 = @intFromEnum(value);
                return if (v <= std.math.maxInt(u8)) .constant(@intCast(v)) else null;
            }

            pub fn format(
                op: Address,
                writer: *std.io.Writer,
            ) !void {
                try writer.print("-{}", .{@intFromEnum(op)});
            }
        };

        // relative jump
        pub const Jmp = enum(u18) {
            _,

            pub const excess = std.math.maxInt(u18) / 2;

            pub fn from(value: u18) Jmp {
                return @enumFromInt(value);
            }

            pub fn format(
                op: Jmp,
                writer: *std.io.Writer,
            ) !void {
                const value: i19 = @intFromEnum(op);
                try writer.print("{}", .{value - excess});
            }
        };
    };

    pub const AB = packed struct {
        a: Operand.R,
        b: Operand.RK,
        _: u9 = undefined,

        pub fn render(m: AB, w: *std.io.Writer, f: Gen.Function, ip: InternPool, comptime op: OpCode) !void {
            try w.print("{s:<8}    {f} {f}", .{ @tagName(op), m.a, m.b });

            if (m.b.class() == .constant) {
                try w.print("    ; ", .{});
                const index: u8 = @truncate(@intFromEnum(m.b));
                try f.constants_pool.items[index].emit(w, ip);
            }

            try w.print("\n", .{});
        }
    };

    pub const ABC = packed struct {
        a: Operand.R,
        b: Operand.RK,
        c: Operand.RK,

        pub fn render(m: ABC, w: *std.io.Writer, f: Gen.Function, ip: InternPool, comptime op: OpCode) !void {
            try w.print("{s:<8}    {f} {f} {f}", .{ @tagName(op), m.a, m.b, m.c });

            if (m.b.class() == .constant or m.c.class() == .constant) {
                try w.print("    ;", .{});
                if (m.b.class() == .constant) {
                    const index: u8 = @truncate(@intFromEnum(m.b));
                    try w.print(" ", .{});
                    try f.constants_pool.items[index].emit(w, ip);
                }
                try w.print(" -", .{});
                if (m.c.class() == .constant) {
                    const index: u8 = @truncate(@intFromEnum(m.c));
                    try w.print(" ", .{});
                    try f.constants_pool.items[index].emit(w, ip);
                }
            }

            try w.print("\n", .{});
        }
    };

    pub const Ax = packed struct {
        ax: u26,

        pub fn render(m: Ax, w: *std.io.Writer, f: Gen.Function, ip: InternPool, comptime op: OpCode) !void {
            _ = f;
            _ = ip;
            try w.print("{s:<8}    {f}\n", .{ @tagName(op), m.ax });
        }
    };

    pub const ABx = packed struct {
        a: Operand.R,
        bx: Operand.Address,

        pub fn render(m: ABx, w: *std.io.Writer, f: Gen.Function, ip: InternPool, comptime op: OpCode) !void {
            try w.print("{s:<8}    {f} {f}", .{ @tagName(op), m.a, m.bx });

            if (op == .loadk or op == .loadkx) {
                try w.print("    ; ", .{});
                const index: u18 = @truncate(@intFromEnum(m.bx));
                try f.constants_pool.items[index].emit(w, ip);
            }

            try w.print("\n", .{});
        }
    };

    pub const AsBx = packed struct {
        a: Operand.R,
        sbx: Operand.Jmp,

        pub fn sBx(m: AsBx) i19 {
            const s: i19 = @intCast(m.sbx);
            return s - std.math.maxInt(u18);
        }

        pub fn render(m: AsBx, w: *std.io.Writer, f: Gen.Function, ip: InternPool, comptime op: OpCode) !void {
            _ = f;
            _ = ip;
            try w.print("{s:<8}    {f} {f}\n", .{ @tagName(op), m.a, m.sbx });
        }
    };

    pub fn from(comptime opcode: OpCode, t: OpCode.Type(opcode)) Instruction {
        return .{ .opcode = opcode, .ax = @bitCast(t) };
    }

    pub fn to(i: Instruction, comptime opcode: OpCode) OpCode.Type(opcode) {
        return @bitCast(i.ax);
    }

    pub fn render(in: Instruction, w: *std.io.Writer, f: Gen.Function, ip: InternPool) !void {
        switch (in.opcode) {
            inline else => |op| try in.to(op).render(w, f, ip, op),
        }
    }
};
