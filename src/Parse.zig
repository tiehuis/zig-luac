const std = @import("std");
const Token = @import("tokenize.zig").Token;
const InternPool = @import("InternPool.zig");
const Parser = @This();

const log = std.log.scoped(.parser);

gpa: std.mem.Allocator,
source: [:0]const u8,
tokens: []const Token,
tok_i: usize,
// Where all nodes are stored. This array may be resized so pointers into this array will
// be invalidated. Use Node.Ref to get stable pointers. Nodes that are inserted will never move.
nodes: std.ArrayListUnmanaged(Node),
// Supplementary data for Node entries. This is used as the backing storage for array-like
// views into nodes. Data that is inserted will never move.
data: std.ArrayListUnmanaged(Node.Ref),
data_ip: std.ArrayListUnmanaged(InternPool.Ref),
// Temporary space for working. Used for unbounded function-local parameters. Typically lists.
stack: std.ArrayListUnmanaged(Node.Ref),
stack_ip: std.ArrayListUnmanaged(InternPool.Ref),
ip: InternPool,

fn trace(p: *const Parser, src: std.builtin.SourceLocation) void {
    if (false) log.debug("{:<4} {s:>25}: {t}", .{ p.tok_i, src.fn_name, p.tokens[p.tok_i].tag });
}

const Error = error{
    ParseError,
    OutOfMemory,
};

pub fn init(gpa: std.mem.Allocator, source: [:0]const u8, tokens: []Token) Parser {
    return .{
        .gpa = gpa,
        .source = source,
        .tokens = tokens,
        .tok_i = 0,
        .nodes = .empty,
        .data = .empty,
        .data_ip = .empty,
        .stack = .empty,
        .stack_ip = .empty,
        .ip = .empty,
    };
}

pub fn deinit(p: *Parser) void {
    p.stack.deinit(p.gpa);
    p.stack_ip.deinit(p.gpa);
    // nodes, data, data_ip and ip could live beyond and we only clear the stack, but currently we don't have the concept
    // of a frozen Parser state so this is not the case, free everything.
    p.nodes.deinit(p.gpa);
    p.data.deinit(p.gpa);
    p.data_ip.deinit(p.gpa);
    p.ip.deinit(p.gpa);
}

// A lightweight stack-like view into a parent ArrayList, enabling efficient scoped
// memory usage while sharing heap allocations across all usages.
//
// When using, it is important to reset once the current scope has completed. Only one
// subarray list per scope should be used.
fn SubArrayListUnmanaged(comptime T: type) type {
    return struct {
        start: usize,
        base: *std.ArrayListUnmanaged(T),

        pub fn init(base: *std.ArrayListUnmanaged(T)) SubArrayListUnmanaged(T) {
            return .{ .base = base, .start = base.items.len };
        }

        pub fn reset(sa: SubArrayListUnmanaged(T)) void {
            sa.base.items.len = sa.start;
        }

        pub fn append(sa: SubArrayListUnmanaged(T), gpa: std.mem.Allocator, item: T) !void {
            return try sa.base.append(gpa, item);
        }

        pub fn slice(sa: SubArrayListUnmanaged(T)) []const T {
            return sa.base.items[sa.start..];
        }
    };
}

pub const Node = union(enum) {
    pub const Ref = enum(u32) {
        _,

        pub fn toInt(this: Ref) u32 {
            return @intFromEnum(this);
        }
    };

    // Reference to an external Node.Ref table (Parser.data).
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

    invalid,
    chunk: Node.Ref,
    block: Block,
    empty_statement,
    label: InternPool.Ref,
    goto: InternPool.Ref,
    @"break",
    @"var": Var,
    @"while": While,
    @"if": If,
    repeat: Repeat,
    var_list_decl: VarListDecl,
    attr_list_decl: AttrListDecl,
    function: Function,
    function_params: FunctionParams,
    function_body: FunctionBody,
    function_name: FunctionName,
    function_call: FunctionCall,
    attr_name: AttributeName,
    attr_name_list: Node.Range, // .attr_name
    table_constructor: ?Node.Range, // .table_field
    table_field: TableField,
    args: Args,
    for_numeric: ForNumeric,
    for_in: ForIn,
    expr: Expr,
    expr_list: Node.Range, // .expr
    prefix_expr: PrefixExpr,
    prefix_expr_suffix: PrefixExpr.Suffix, // .prefix_expr_suffix

    pub const PrefixExpr = struct {
        base: Base,
        suffixes: Node.Range, // prefix_expr_suffix

        pub const Base = union(enum) {
            name: InternPool.Ref,
            expr: Node.Ref, // .expr
        };

        pub const Suffix = union(Tag) {
            indexed: Node.Ref, // .expr
            member: InternPool.Ref,
            args: Node.Ref, // .args
            methodargs: MethodArgs,

            const MethodArgs = struct {
                name: InternPool.Ref,
                args: Node.Ref, // .args
            };

            const Tag = enum {
                indexed,
                member,
                args,
                methodargs,
            };
        };
    };

    // exprs_and_blocks contain alternating expr -> block pairs.
    pub const If = struct {
        exprs_and_blocks: Node.Range, // [.expr, .block]*
        else_block: ?Node.Ref,
    };

    pub const While = struct {
        expr: Node.Ref, // .expr
        block: Node.Ref, // .block
    };

    pub const Repeat = struct {
        expr: Node.Ref, // .expr
        block: Node.Ref, // .block
    };

    pub const Args = union(enum) {
        expr_list: ?Node.Range,
        string: InternPool.Ref,
        table_constructor: Node.Ref,
    };

    pub const MethodCall = struct {
        name: InternPool.Ref,
        args: Node.Ref,
    };

    pub const Var = union(enum) {
        prefix_expr: Node.Ref, // .prefix_expr (final suffix guaranteed to be .expr or .named)
    };

    pub const Expr = union(enum) {
        nil,
        false,
        true,
        integer: i64,
        float: f64,
        string: InternPool.Ref,
        vararg,
        function: Node.Ref, // .function_body
        prefix: Node.Ref, // .prefix_expr
        table: Node.Ref, // .table_constructor
        binary: Expr.Binary,
        unary: Expr.Unary,

        pub const Binary = struct {
            pub const Op = enum {
                add,
                sub,
                mul,
                div,
                idiv,
                pow,
                mod,
                band,
                bor,
                bxor,
                shr,
                shl,
                concat,
                lt,
                lt_eq,
                gt,
                gt_eq,
                eq,
                neq,
                @"and",
                @"or",

                pub const Precedence = struct {
                    min_prec: u8,
                    assoc: enum { left, right } = .left,
                };

                pub fn precedence(op: Op) Precedence {
                    return switch (op) {
                        .@"or" => .{ .min_prec = 1 },
                        .@"and" => .{ .min_prec = 2 },
                        .lt, .gt, .lt_eq, .gt_eq, .neq, .eq => .{ .min_prec = 3 },
                        .bor => .{ .min_prec = 4 },
                        .bxor => .{ .min_prec = 5 },
                        .band => .{ .min_prec = 6 },
                        .shl, .shr => .{ .min_prec = 7 },
                        .concat => .{ .min_prec = 8, .assoc = .right },
                        .add, .sub => .{ .min_prec = 9 },
                        .mul, .div, .idiv, .mod => .{ .min_prec = 10 },
                        // .unary = 12
                        .pow => .{ .min_prec = 12, .assoc = .right },
                    };
                }
            };

            op: Op,
            expr1: Node.Ref, // .expr
            expr2: Node.Ref, // .expr
        };

        pub const Unary = struct {
            pub const Op = enum {
                negation,
                length,
                bnot,
                not,

                pub const min_prec = 12;
            };

            op: Op,
            expr1: Node.Ref, // .expr
        };
    };

    pub const ForNumeric = struct {
        name: InternPool.Ref,
        initial: Node.Ref, // .expr
        limit: Node.Ref, // .expr
        step: ?Node.Ref, // .expr
        block: Node.Ref, // .block
    };

    pub const ForIn = struct {
        names: InternPool.Range,
        exprs: Node.Range, // .expr
        block: Node.Ref,
    };

    pub const TableField = union(enum) {
        indexed: Indexed,
        named: Named,
        bare: Node.Ref, // .expr

        pub const Indexed = struct {
            index: Node.Ref, // .expr
            expr: Node.Ref, // .expr
        };

        pub const Named = struct {
            name: InternPool.Ref,
            expr: Node.Ref, // .expr
        };
    };

    pub const Block = struct {
        statements: Node.Range,
        return_statement: ?Node.Range, // .expr
    };

    pub const FunctionCall = struct {
        prefix_expr: Node.Ref, // .prefix_expr (final suffix guaranteed to be .args or .methodargs)
    };

    pub const FunctionName = struct {
        names: InternPool.Range,
        last: ?InternPool.Ref,
    };

    pub const Function = struct {
        name: ?Node.Ref,
        body: Node.Ref,
        scope: enum { local, global },
    };

    pub const FunctionBody = struct {
        params: ?Node.Ref, // .function_params
        block: Node.Ref, // .block
    };

    pub const FunctionParams = struct {
        names: ?InternPool.Range,
        is_varargs: bool,
    };

    pub const VarListDecl = struct {
        vars: Node.Range, // .var
        exprs: Node.Range, // .expr
    };

    pub const AttrListDecl = struct {
        names: Node.Range, // .attr_name
        exprs: ?Node.Range, // .expr
    };

    pub const AttributeName = struct {
        name: InternPool.Ref,
        attr: ?Attribute,
    };

    pub const Attribute = enum {
        @"const",
        close,
    };
};

pub fn parse(p: *Parser) Error!Node.Ref {
    _ = try p.ip.intern(p.gpa, "_ENV"); // gen assumes this exists

    const chunk = try p.expectChunk();
    _ = try p.expectToken(.eof);
    return chunk;
}

// chunk = block
fn expectChunk(p: *Parser) Error!Node.Ref {
    // store base chunk at index 0
    const node = try p.addNode(.invalid);
    // Note: If this is merged into the following line, the assignment will be a no-op and not occur.
    // Perhaps a compiler bug, need to investigate.
    const ref = try p.expectBlock();
    p.nodes.items[node.toInt()] = .{ .chunk = ref };
    return node;
}

// block = statement* retstat?
fn expectBlock(p: *Parser) Error!Node.Ref {
    p.trace(@src());
    var statements: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer statements.reset();

    while (p.peekTokenTag() != .eof) {
        if (try p.parseStatement()) |statement| {
            try statements.append(p.gpa, statement);
        } else break;
    }
    const return_statement = try p.parseRetStat();

    return try p.addNode(.{
        .block = .{
            .statements = try p.addData(statements.slice()),
            .return_statement = return_statement,
        },
    });
}

// statement
//      = ';'
//      / var_list '=' expr_list
//      / functioncall
//      / label
//      / break
//      / goto Name
//      / do block end
//      / while exp do block end
//      / repeat block until exp
//      / if exp then block (elseif exp then block)* (else block)? end
//      / for Name '=' exp ',' exp (',' exp)? do block end
//      / for namelist in explist do block end
//      / function funcname funcbody
//      / local function Name funcbody
//      / local attnamelist ('=' explist)?
fn parseStatement(p: *Parser) Error!?Node.Ref {
    p.trace(@src());

    if (p.peekTokenTag() == .kw_return) return null;

    if (p.eatToken(.semicolon)) |_| {
        p.trace(@src());
        return try p.addNode(.empty_statement);
    } else if (try p.parseVarListDecl()) |var_list_decl| {
        p.trace(@src());
        return var_list_decl;
    } else if (try p.parseFunctionCall()) |funccall| {
        p.trace(@src());
        return funccall;
    } else if (try p.parseLabel()) |label| {
        p.trace(@src());
        return label;
    } else if (p.eatToken(.kw_break)) |_| {
        p.trace(@src());
        return try p.addNode(.@"break");
    } else if (p.eatToken(.kw_goto)) |_| {
        p.trace(@src());
        return try p.addNode(.{
            .goto = try p.expectName(),
        });
    } else if (p.eatToken(.kw_do)) |_| {
        p.trace(@src());
        const block = try p.expectBlock();
        _ = try p.expectToken(.kw_end);
        return block;
    } else if (p.eatToken(.kw_while)) |_| {
        p.trace(@src());
        const expr = try p.expectExpr();
        _ = try p.expectToken(.kw_do);
        const block = try p.expectBlock();
        _ = try p.expectToken(.kw_end);
        return try p.addNode(.{
            .@"while" = .{
                .expr = expr,
                .block = block,
            },
        });
    } else if (p.eatToken(.kw_repeat)) |_| {
        p.trace(@src());
        const block = try p.expectBlock();
        _ = try p.expectToken(.kw_until);
        const expr = try p.expectExpr();
        return try p.addNode(.{
            .repeat = .{
                .expr = expr,
                .block = block,
            },
        });
    } else if (p.eatToken(.kw_if)) |_| {
        p.trace(@src());
        var nodes: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
        defer nodes.reset();

        try nodes.append(p.gpa, try p.expectExpr());
        _ = try p.expectToken(.kw_then);
        try nodes.append(p.gpa, try p.expectBlock());

        while (p.eatToken(.kw_elseif) != null) {
            try nodes.append(p.gpa, try p.expectExpr());
            _ = try p.expectToken(.kw_then);
            try nodes.append(p.gpa, try p.expectBlock());
        }

        const else_block = if (p.eatToken(.kw_else)) |_| try p.expectBlock() else null;
        _ = try p.expectToken(.kw_end);
        return try p.addNode(.{
            .@"if" = .{
                .exprs_and_blocks = try p.addData(nodes.slice()),
                .else_block = else_block,
            },
        });
    } else if (p.eatToken(.kw_for)) |_| {
        // for Name =
        if (p.peekTokenTagOffset(1) == .eq) {
            p.trace(@src());
            const name = try p.expectName();
            _ = try p.expectToken(.eq);
            const initial = try p.expectExpr();
            _ = try p.expectToken(.comma);
            const limit = try p.expectExpr();
            const step = if (p.eatToken(.comma)) |_| try p.expectExpr() else null;
            _ = try p.expectToken(.kw_do);
            const block = try p.expectBlock();
            _ = try p.expectToken(.kw_end);

            return try p.addNode(.{
                .for_numeric = .{
                    .name = name,
                    .initial = initial,
                    .limit = limit,
                    .step = step,
                    .block = block,
                },
            });
        }
        // for in
        else {
            p.trace(@src());
            const names = try p.expectNameList();
            _ = try p.expectToken(.kw_in);
            const exprs = try p.expectExprList();
            _ = try p.expectToken(.kw_do);
            const block2 = try p.expectBlock();
            _ = try p.expectToken(.kw_end);

            return try p.addNode(.{
                .for_in = .{
                    .names = names,
                    .exprs = exprs,
                    .block = block2,
                },
            });
        }
    } else if (p.eatToken(.kw_function)) |_| {
        p.trace(@src());
        const name = try p.expectFuncName();
        const body = try p.expectFuncBody();

        return try p.addNode(.{
            .function = .{
                .name = name,
                .body = body,
                .scope = .global,
            },
        });
    } else if (p.eatToken(.kw_local)) |_| {
        if (p.eatToken(.kw_function)) |_| {
            p.trace(@src());
            const name = try p.expectFuncName();
            const body = try p.expectFuncBody();
            return try p.addNode(.{
                .function = .{
                    .name = name,
                    .body = body,
                    .scope = .local,
                },
            });
        } else {
            p.trace(@src());
            const names = try p.expectAttrNameList();
            const exprs = if (p.eatToken(.eq)) |_| try p.expectExprList() else null;
            return try p.addNode(.{
                .attr_list_decl = .{
                    .names = names,
                    .exprs = exprs,
                },
            });
        }
    } else {
        return null;
    }
}

// var_list '=' expr_list
//
// ambiguous until we reach .eq so might backtrack.
fn parseVarListDecl(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    const i = p.tok_i;

    const vars = try p.parseVarList() orelse return null;
    if (p.eatToken(.eq)) |_| {
        const exprs = try p.expectExprList();
        return try p.addNode(.{
            .var_list_decl = .{
                .vars = vars,
                .exprs = exprs,
            },
        });
    } else {
        p.tok_i = i;
        return null;
    }
}

// attr_name_list = Name attrib? (',' Name attrib?)*
fn expectAttrNameList(p: *Parser) Error!Node.Range {
    p.trace(@src());
    var attr_names: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer attr_names.reset();

    try attr_names.append(p.gpa, try p.addNode(.{
        .attr_name = .{
            .name = try p.expectName(),
            .attr = try p.parseAttrib(),
        },
    }));

    while (p.eatToken(.comma) != null) {
        try attr_names.append(p.gpa, try p.addNode(.{
            .attr_name = .{
                .name = try p.expectName(),
                .attr = try p.parseAttrib(),
            },
        }));
    }

    return try p.addData(attr_names.slice());
}

// attrib = '<' Name '>'
pub fn parseAttrib(p: *Parser) Error!?Node.Attribute {
    p.trace(@src());
    _ = p.eatToken(.lt) orelse return null;

    const token = try p.expectToken(.identifier);
    const slice = p.tokenSlice(token);

    const attrib = std.meta.stringToEnum(Node.Attribute, slice) orelse {
        p.tok_i -= 1;
        return p.addError("attribute must be either 'const' or 'close'", .{});
    };

    _ = try p.expectToken(.gt);
    return attrib;
}

// retstat = return explist? ';'?
pub fn parseRetStat(p: *Parser) Error!?Node.Range {
    p.trace(@src());
    _ = p.eatToken(.kw_return) orelse return null;
    const exprs = try p.parseExprList();
    _ = p.eatToken(.colon);
    return exprs;
}

// Name
pub fn expectName(p: *Parser) Error!InternPool.Ref {
    return try p.parseName() orelse p.addError("failed to match expectName", .{});
}
pub fn parseName(p: *Parser) Error!?InternPool.Ref {
    p.trace(@src());
    const token = p.eatToken(.identifier) orelse return null;
    const slice = p.tokenSlice(token);
    return try p.ip.intern(p.gpa, slice);
}

// label = '::' Name '::'
pub fn expectLabel(p: *Parser) Error!Node.Ref {
    return p.parseLabel() orelse p.addError("failed to match expectLabel", .{});
}
pub fn parseLabel(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    _ = p.eatToken(.colon2) orelse return null;
    const name = try p.expectName();
    _ = try p.expectToken(.colon2);

    return try p.addNode(.{
        .label = name,
    });
}

// funcname = Name ('.' Name)* (':' Name)?
pub fn expectFuncName(p: *Parser) Error!Node.Ref {
    p.trace(@src());
    var names: SubArrayListUnmanaged(InternPool.Ref) = .init(&p.stack_ip);
    defer names.reset();

    try names.append(p.gpa, try p.expectName());
    while (p.eatToken(.dot) != null) {
        try names.append(p.gpa, try p.expectName());
    }

    const funcname = if (p.eatToken(.colon)) |_| try p.expectName() else null;

    return try p.addNode(.{
        .function_name = .{
            .names = try p.addDataIp(names.slice()),
            .last = funcname,
        },
    });
}

// varlist = var (',' var)*
pub fn expectVarList(p: *Parser) Error!Node.Range {
    return p.parseVarList(p) orelse p.addError("failed to match expectVarList", .{});
}
pub fn parseVarList(p: *Parser) Error!?Node.Range {
    p.trace(@src());
    var vars: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer vars.reset();

    try vars.append(p.gpa, try p.parseVar() orelse return null);
    while (p.eatToken(.comma) != null) {
        try vars.append(p.gpa, try p.expectVar());
    }

    return try p.addData(vars.slice());
}

// var = Name
//     / prefixexp '[' exp ']'
//     / prefixexp '.' Name
//
// parsePrefixExpr handles enforcing the trailing case so don't need to match suffix.
pub fn expectVar(p: *Parser) Error!Node.Ref {
    return try p.parseVar() orelse p.addError("failed to match expectVar", .{});
}
pub fn parseVar(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    if (try p.parsePrefixExpr(&.{ .member, .indexed })) |prefix_expr| {
        return try p.addNode(.{
            .@"var" = .{
                .prefix_expr = prefix_expr,
            },
        });
    } else {
        return null;
    }
}

// namelist = Name (',' Name)*
pub fn expectNameList(p: *Parser) Error!InternPool.Range {
    return try p.parseNameList() orelse p.addError("failed to match expectNameList", .{});
}
pub fn parseNameList(p: *Parser) Error!?InternPool.Range {
    p.trace(@src());
    var names: SubArrayListUnmanaged(InternPool.Ref) = .init(&p.stack_ip);
    defer names.reset();

    try names.append(p.gpa, try p.parseName() orelse return null);
    while (p.eatToken(.comma) != null) {
        try names.append(p.gpa, try p.expectName());
    }

    return try p.addDataIp(names.slice());
}

// explist = exp (',' exp)*
pub fn expectExprList(p: *Parser) Error!Node.Range {
    return try p.parseExprList() orelse p.addError("failed to match expectExprList", .{});
}
pub fn parseExprList(p: *Parser) Error!?Node.Range {
    p.trace(@src());
    var exprs: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer exprs.reset();

    const expr = try p.parseExpr() orelse return null;
    try exprs.append(p.gpa, expr);

    while (p.eatToken(.comma) != null) {
        try exprs.append(p.gpa, try p.expectExpr());
    }

    return try p.addData(exprs.slice());
}

// exp = primaryexp
//     / exp binop exp
pub fn expectExpr(p: *Parser) Error!Node.Ref {
    return try p._expectExpr(0);
}
pub fn parseExpr(p: *Parser) Error!?Node.Ref {
    return try p._parseExpr(0);
}

pub fn _expectExpr(p: *Parser, min_prec: u8) Error!Node.Ref {
    return try p._parseExpr(min_prec) orelse p.addError("failed to match expectExpr", .{});
}
pub fn _parseExpr(p: *Parser, min_prec: u8) Error!?Node.Ref {
    p.trace(@src());

    var left = try p.parsePrimaryExpr() orelse return null;
    while (true) {
        const op = p.isBinOp() orelse return left;
        const prec = op.precedence();
        if (prec.min_prec < min_prec) break;
        p.skipToken();

        const next_min_prec = if (prec.assoc == .right) prec.min_prec else prec.min_prec + 1;
        const right = try p._expectExpr(next_min_prec);

        left = try p.addNode(.{
            .expr = .{
                .binary = .{
                    .op = op,
                    .expr1 = left,
                    .expr2 = right,
                },
            },
        });
    }

    return left;
}

// primaryexp = nil
//     / false
//     / true
//     / Numeral
//     / LiteralString
//     / '...'
//     / functiondef
//     / prefixexp
//     / tableconstructor
//     / unop exp
pub fn parsePrimaryExpr(p: *Parser) Error!?Node.Ref {
    switch (p.peekTokenTag()) {
        .kw_nil => {
            p.skipToken();
            return try p.addNode(.{
                .expr = .nil,
            });
        },
        .kw_false => {
            p.skipToken();
            return try p.addNode(.{
                .expr = .false,
            });
        },
        .kw_true => {
            p.skipToken();
            return try p.addNode(.{
                .expr = .true,
            });
        },
        .number => {
            const token = try p.expectToken(.number);
            const string = p.tokenSlice(token);

            if (std.fmt.parseInt(i64, string, 0)) |integer| {
                return try p.addNode(.{
                    .expr = .{
                        .integer = integer,
                    },
                });
            } else |_| {}

            if (std.fmt.parseFloat(f64, string)) |float| {
                return try p.addNode(.{
                    .expr = .{
                        .float = float,
                    },
                });
            } else |_| {}

            p.tok_i -= 1;
            return p.addError("failed to parse number as i64 or f64", .{});
        },
        .string => {
            const token = try p.expectToken(.string);
            const slice = p.source[token.loc.start + 1 .. token.loc.end - 1];

            return try p.addNode(.{
                .expr = .{
                    .string = try p.ip.intern(p.gpa, slice),
                },
            });
        },
        .dot3 => {
            p.skipToken();
            return try p.addNode(.{
                .expr = .vararg,
            });
        },
        else => if (try p.parseFunctionDef()) |function_def| {
            return try p.addNode(.{
                .expr = .{
                    .function = function_def,
                },
            });
        } else if (try p.parsePrefixExpr(&.{})) |prefix_expr| {
            return try p.addNode(.{
                .expr = .{
                    .prefix = prefix_expr,
                },
            });
        } else if (try p.parseTableConstructor()) |table_constructor| {
            return try p.addNode(.{
                .expr = .{
                    .table = table_constructor,
                },
            });
        } else if (p.isUnOp()) |op| {
            p.skipToken();
            return try p.addNode(.{
                .expr = .{
                    .unary = .{
                        .op = op,
                        .expr1 = try p._expectExpr(Node.Expr.Unary.Op.min_prec),
                    },
                },
            });
        } else {
            return null;
        },
    }
}

// Original rule is:
//
// ```
// prefixexp = var
//           / functioncall
//           / '(' exp ')'
// ```
//
// The issue with this is that it is left-recursive. Expanding these we have:
//
// ```
// prefixexp = Name
//           / prefixexp '[ exp ']'
//           / prefixexp '.' Name
//           / prefixexp args
//           / prefixexp ':' Name args
//           / '(' exp ')'
// ```
//
// We can make this not left-recursive by treating the rules as so:
//
// ```
// prefixexp = prefixexp_base prefixexp_suffix*
// prefixexp_base = Name
//                / '(' exp ')'
// prefiexp_suffix = '[' exp ']'
//                 / '.' Name
//                 / args
//                 / ':' Name args
// ```
//
// The only consideration is that functioncall and var assume we end in a set suffix.
//
// ```
// functioncall = prefixexp args
//              / prefixexp ':' Name args
// var = Name
//     / prefixexp '[' exp ']'
//     / prefixexp '.' Name
// ```
//
// This suffix will be consumed by the prefixexp rule. In order to handle this a caller
// can pass in the last tag allowed and this will enforce this.
pub fn expectPrefixExp(p: *Parser, allowed_tags: []const Node.PrefixExpr.Suffix.Tag) Error!Node.Ref {
    return try p.parsePrefixExpr(allowed_tags) orelse p.addError("failed to match expectPrefixExpr", .{});
}
pub fn parsePrefixExpr(p: *Parser, allowed_tags: []const Node.PrefixExpr.Suffix.Tag) Error!?Node.Ref {
    p.trace(@src());
    var suffixes: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer suffixes.reset();

    const base: Node.PrefixExpr.Base = blk: {
        if (p.eatToken(.lparen)) |_| {
            const expr = try p.expectExpr();
            _ = try p.expectToken(.rparen);
            break :blk .{
                .expr = expr,
            };
        } else if (p.peekTokenTag() == .identifier) {
            break :blk .{
                .name = try p.expectName(),
            };
        } else {
            return null;
        }
    };

    // Handle backtracking in the case we didn't end in the desired tag.
    // Don't bother clearing excess nodes, this shouldn't be likely.
    var last_valid_tag_index: usize = 0;
    var last_valid_tag_token_index: usize = p.tok_i;

    var i: usize = 0;
    outer: while (true) : (i += 1) {
        const prefix_expr_suffix: Node.PrefixExpr.Suffix = blk: {
            switch (p.peekTokenTag()) {
                .lbracket => {
                    _ = try p.expectToken(.lbracket);
                    const expr = try p.expectExpr();
                    _ = try p.expectToken(.rbracket);
                    break :blk .{
                        .indexed = expr,
                    };
                },
                .dot => {
                    p.skipToken();
                    const name = try p.expectName();
                    break :blk .{
                        .member = name,
                    };
                },
                .colon => {
                    p.skipToken();
                    const name = try p.expectName();
                    const args = try p.expectArgs();
                    break :blk .{
                        .methodargs = .{
                            .name = name,
                            .args = args,
                        },
                    };
                },
                else => if (try p.parseArgs()) |args| {
                    break :blk .{
                        .args = args,
                    };
                } else {
                    break :outer;
                },
            }
        };

        try suffixes.append(p.gpa, try p.addNode(.{
            .prefix_expr_suffix = prefix_expr_suffix,
        }));

        for (allowed_tags) |tag| {
            if (prefix_expr_suffix == tag) {
                last_valid_tag_index = i + 1;
                last_valid_tag_token_index = p.tok_i;
                break;
            }
        }
    }

    // both of these are a noop in the standard case
    var slice = suffixes.slice();
    if (allowed_tags.len != 0) {
        p.tok_i = last_valid_tag_token_index;
        slice = slice[0..last_valid_tag_index];
    }

    return try p.addNode(.{ .prefix_expr = .{
        .base = base,
        .suffixes = try p.addData(slice),
    } });
}

// functioncall = prefixexp args
//              / prefixexp ':' Name args
//
// parsePrefixExpr handles enforcing the trailing case so don't need to match suffix.
pub fn parseFunctionCall(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    const prefix_expr = (try p.parsePrefixExpr(&.{ .args, .methodargs })) orelse return null;

    return try p.addNode(.{
        .function_call = .{
            .prefix_expr = prefix_expr,
        },
    });
}

// args = '(' explist? ')'
//      / tableconstructor
//      / LiteralString
pub fn expectArgs(p: *Parser) Error!Node.Ref {
    return try p.parseArgs() orelse p.addError("failed to match expectArgs", .{});
}
pub fn parseArgs(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    if (p.eatToken(.lparen)) |_| {
        if (p.eatToken(.rparen)) |_| {
            return try p.addNode(.{
                .args = .{
                    .expr_list = null,
                },
            });
        } else {
            const expr_list = try p.expectExprList();
            _ = try p.expectToken(.rparen);
            return try p.addNode(.{
                .args = .{
                    .expr_list = expr_list,
                },
            });
        }
    } else if (p.eatToken(.string)) |tok| {
        const ref = try p.ip.intern(p.gpa, p.tokenSlice(tok));
        return try p.addNode(.{
            .args = .{
                .string = ref,
            },
        });
    } else if (try p.parseTableConstructor()) |table| {
        return try p.addNode(.{
            .args = .{
                .table_constructor = table,
            },
        });
    } else {
        return null;
    }
}

// functiondef = function funcbody
pub fn expectFunctionDef(p: *Parser) Error!Node.Ref {
    return try p.parseFunctionDef() orelse p.addError("failed to match expectFunctionDef", .{});
}
pub fn parseFunctionDef(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    _ = p.eatToken(.kw_function) orelse return null;
    return try p.addNode(.{
        .function = .{
            .name = null,
            .body = try p.expectFuncBody(),
            .scope = .local,
        },
    });
}

// funcbody = '(' parlist? ')' block end
pub fn expectFuncBody(p: *Parser) Error!Node.Ref {
    p.trace(@src());
    _ = try p.expectToken(.lparen);
    const par_list = try p.parseParList();
    _ = try p.expectToken(.rparen);

    const block = try p.expectBlock();
    _ = try p.expectToken(.kw_end);

    return try p.addNode(.{
        .function_body = .{
            .params = par_list,
            .block = block,
        },
    });
}

// parlist = namelist (',' '...')?
//         \ '...'
pub fn parseParList(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    if (p.eatToken(.dot3)) |_| {
        return try p.addNode(.{
            .function_params = .{
                .names = null,
                .is_varargs = true,
            },
        });
    } else if (try p.parseNameList()) |names| {
        const is_varargs = blk: {
            if (p.eatToken(.comma)) |_| {
                _ = try p.expectToken(.dot3);
                break :blk true;
            }
            break :blk false;
        };

        return try p.addNode(.{
            .function_params = .{
                .names = names,
                .is_varargs = is_varargs,
            },
        });
    } else {
        return null;
    }
}

// tableconstructor = '{' fieldlist? '}'
pub fn expectTableConstructor(p: *Parser) Error!Node.Ref {
    return try p.parseTableConstructor() orelse p.addError("failed to match expectTableConstructor", .{});
}
pub fn parseTableConstructor(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    _ = p.eatToken(.lbrace) orelse return null;
    const fields = try p.parseFieldList();
    _ = try p.expectToken(.rbrace);

    return try p.addNode(.{
        .table_constructor = fields,
    });
}

// fieldlist = field (fieldsep field)* fieldsep?
// fieldsep = ',' / ';'
pub fn parseFieldList(p: *Parser) Error!?Node.Range {
    p.trace(@src());
    var fields: SubArrayListUnmanaged(Node.Ref) = .init(&p.stack);
    defer fields.reset();

    try fields.append(p.gpa, try p.parseField() orelse return null);

    while (switch (p.peekTokenTag()) {
        .comma, .semicolon => true,
        else => false,
    }) {
        p.skipToken();
        try fields.append(p.gpa, try p.parseField() orelse break);
    }

    return try p.addData(fields.slice());
}

// field = '[' exp ']' '=' exp
//       / Name '=' exp
//       / exp
pub fn expectField(p: *Parser) Error!Node.Ref {
    return try p.parseField() orelse p.addError("failed to match expectField", .{});
}
pub fn parseField(p: *Parser) Error!?Node.Ref {
    p.trace(@src());
    if (p.eatToken(.lbracket)) |_| {
        const index = try p.expectExpr();
        _ = try p.expectToken(.rbracket);
        _ = try p.expectToken(.eq);
        const expr = try p.expectExpr();
        return try p.addNode(.{
            .table_field = .{
                .indexed = .{
                    .index = index,
                    .expr = expr,
                },
            },
        });
    } else if (p.peekTokenTagOffset(1) == .eq) {
        const name = try p.expectName();
        _ = try p.expectToken(.eq);
        const expr = try p.expectExpr();
        return try p.addNode(.{
            .table_field = .{
                .named = .{
                    .name = name,
                    .expr = expr,
                },
            },
        });
    } else if (try p.parseExpr()) |expr| {
        return try p.addNode(.{
            .table_field = .{
                .bare = expr,
            },
        });
    }

    return null;
}

// binop = '+' / '-' / '*' / '/' / '//' / '^' / '%'
//       / '&' / '~' / '|' / '>>' / '<<' / '..'
//       / '<' / '<=' / '>' / '>=' / '==' / '~='
//       / 'and' / 'or'
pub fn isBinOp(p: *Parser) ?Node.Expr.Binary.Op {
    return switch (p.peekTokenTag()) {
        .plus => .add,
        .minus => .sub,
        .star => .mul,
        .slash => .div,
        .slash2 => .idiv,
        .caret => .pow,
        .percent => .mod,
        .ampersand => .band,
        .tilde => .bxor,
        .pipe => .bor,
        .lt2 => .shr,
        .gt2 => .shl,
        .dot2 => .concat,
        .lt => .lt,
        .lt_eq => .lt_eq,
        .gt => .gt,
        .gt_eq => .gt_eq,
        .eq2 => .eq,
        .tilde_eq => .neq,
        .kw_and => .@"and",
        .kw_or => .@"or",
        else => null,
    };
}

// unop = '-' / 'not' / '#' / '~'
pub fn isUnOp(p: *Parser) ?Node.Expr.Unary.Op {
    return switch (p.peekTokenTag()) {
        .minus => .negation,
        .kw_not => .not,
        .hash => .length,
        .tilde => .bnot,
        else => null,
    };
}

///////////////////////////////////////////////////////////////////////////////

fn nextToken(p: *Parser) Token {
    const i = p.tok_i;
    p.tok_i += 1;
    return p.tokens[i];
}

fn addNode(p: *Parser, n: Node) Error!Node.Ref {
    const i: u32 = @intCast(p.nodes.items.len);
    try p.nodes.append(p.gpa, n);
    return @enumFromInt(i);
}

fn addData(p: *Parser, n: []const Node.Ref) Error!Node.Range {
    const start: u32 = @intCast(p.data.items.len);
    try p.data.appendSlice(p.gpa, n);
    return .{ .start = start, .end = @intCast(start + n.len) };
}

fn addDataIp(p: *Parser, n: []const InternPool.Ref) Error!InternPool.Range {
    const start: u32 = @intCast(p.data_ip.items.len);
    try p.data_ip.appendSlice(p.gpa, n);
    return .{ .start = start, .end = @intCast(start + n.len) };
}

fn eatToken(p: *Parser, tag: Token.Tag) ?Token {
    return if (tag == p.tokens[p.tok_i].tag) p.nextToken() else null;
}

fn addError(p: *Parser, comptime fmt: []const u8, args: anytype) Error {
    const token = p.tokens[p.tok_i];
    p.printPrefix(token);
    std.debug.print(fmt ++ "\n", args);
    p.printErrorContext(token);
    return error.ParseError;
}

fn expectToken(p: *Parser, tag: Token.Tag) Error!Token {
    const token = p.tokens[p.tok_i];
    if (token.tag != tag) {
        return p.addError(" expected {t} but found {t} at index {}", .{ tag, token.tag, p.tok_i });
    }
    return p.nextToken();
}

pub fn printPrefix(p: *Parser, token: Token) void {
    const pos = token.loc.getLineColumn(p.source);
    std.debug.print("{}:{}:", .{ pos.line, pos.col });
}

pub fn printErrorContext(p: *Parser, token: Token) void {
    var s: usize = token.loc.start;
    while (s > 0 and p.source[s - 1] != '\n') s -= 1;
    var e: usize = token.loc.end;
    while (e < p.source.len and p.source[e] != '\n') e += 1;
    const token_line = p.source[s..e];
    std.debug.print("{s}\n", .{token_line});

    const span = token.loc.end - token.loc.start;
    std.debug.assert(span >= 1);
    const offset = token.loc.start - s;
    for (0..offset) |_| std.debug.print(" ", .{});
    std.debug.print("^", .{});
    for (0..span - 1) |_| std.debug.print("~", .{});
    std.debug.print("\n", .{});
}

fn tokenSlice(p: *const Parser, token: Token) []const u8 {
    return p.source[token.loc.start..token.loc.end];
}

fn peekTokenTagOffset(p: *const Parser, offset: usize) ?Token.Tag {
    if (p.tok_i + offset < p.tokens.len) {
        return p.tokens[p.tok_i + offset].tag;
    }
    return null;
}

fn peekTokenTag(p: *const Parser) Token.Tag {
    return p.tokens[p.tok_i].tag;
}

fn peekToken(p: *const Parser) Token {
    return p.tokens[p.tok_i];
}

fn skipToken(p: *Parser) void {
    p.tok_i += 1;
}

fn dumpToken(p: *Parser, loc: std.builtin.SourceLocation) void {
    std.debug.print("[{}:{s}] token={t}, token-index={}\n", .{
        loc.line, loc.fn_name, p.tokens[p.tok_i].tag, p.tok_i,
    });
}
