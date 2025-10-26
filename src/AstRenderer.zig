// Renders a node returned from Parser to a textual form.

const std = @import("std");
const Parser = @import("Parse.zig");
const Node = Parser.Node;
const InternPool = @import("InternPool.zig");

const AstRenderer = @This();

const log = std.log.scoped(.ast);

p: *const Parser,
indent: usize,
node_i: usize,
node_indent_stack: [64]usize,

pub fn init(p: *const Parser) AstRenderer {
    return .{
        .p = p,
        .indent = 0,
        .node_i = 0,
        .node_indent_stack = @splat(0),
    };
}

pub fn render(p: *const Parser, index: Node.Ref) void {
    var r: AstRenderer = .init(p);
    r.renderNode(index);
}

fn getNode(r: *const AstRenderer, index: Node.Ref) Node {
    return r.p.nodes.items[index.toInt()];
}

fn nodeBegin(r: *AstRenderer, name: []const u8) void {
    r.printIndent();
    r.printRaw("┌─{s}\n", .{name});
    if (r.indent >= 64) @panic("too many indents");
    r.indent += 1;
    r.node_i += 1;
    r.node_indent_stack[r.node_i] = r.indent;
}

fn nodeSectionBegin(r: *AstRenderer, name: []const u8) void {
    r.print("•{s}", .{name});
    if (r.indent >= 64) @panic("too many indents");
    r.indent += 1;
}
fn nodeSectionEnd(r: *AstRenderer) void {
    r.indent -= 1;
}

fn nodeEnd(r: *AstRenderer) void {
    r.indent -= 1;
    r.node_i -= 1;
    r.printIndent();
    r.printRaw("└╼\n", .{});
}

fn print(r: *AstRenderer, comptime fmt: []const u8, args: anytype) void {
    const indent = r.node_indent_stack[r.node_i];
    if (indent > 0) for (0..indent - 1) |_| r.printRaw(" ", .{});
    r.printRaw("│", .{});
    for (indent..r.indent) |_| r.printRaw(" ", .{});

    r.printRaw(fmt ++ "\n", args);
}

fn printRaw(r: *const AstRenderer, comptime fmt: []const u8, args: anytype) void {
    _ = r;
    if (false) {
        std.debug.print(fmt, args);
    }
}

fn printIndent(r: *AstRenderer) void {
    for (0..r.indent) |_| r.printRaw(" ", .{});
}

fn printNodeRange(r: *AstRenderer, range: Node.Range) void {
    for (range.start..range.end) |i| {
        r.renderNode(r.p.data.items[i]);
    }
}

fn printIpRange(r: *AstRenderer, range: InternPool.Range) void {
    for (range.start..range.end) |i| {
        const string = r.p.ip.get(r.p.data_ip.items[i]).?;
        r.print("{s}", .{string});
    }
}

fn renderNode(r: *AstRenderer, index: Node.Ref) void {
    const node = r.getNode(index);

    r.nodeBegin(@tagName(node));
    defer r.nodeEnd();

    switch (node) {
        .invalid => unreachable,
        .chunk => |n| r.renderNode(n),
        .block => |n| {
            r.printNodeRange(n.statements);
            if (n.return_statement) |retstat| {
                r.nodeSectionBegin("return");
                defer r.nodeSectionEnd();
                r.printNodeRange(retstat);
            }
        },
        .empty_statement,
        .@"break",
        => {},
        .label,
        .goto,
        => |n| {
            r.print("{s}", .{r.p.ip.get(n).?});
        },
        .@"var" => |v| r.renderNode(v.prefix_expr),
        .@"while" => |n| {
            {
                r.nodeSectionBegin("expr");
                defer r.nodeSectionEnd();
                r.renderNode(n.expr);
            }
            {
                r.nodeSectionBegin("block");
                defer r.nodeSectionEnd();
                r.renderNode(n.block);
            }
        },
        .@"if" => |n| {
            const len = n.exprs_and_blocks.len();
            var i: usize = 0;
            while (i < len) : (i += 2) {
                const offset = n.exprs_and_blocks.start + i;
                const expr = r.p.data.items[offset];
                const block = r.p.data.items[offset + 1];

                {
                    r.nodeSectionBegin("conditions");
                    defer r.nodeSectionEnd();
                    r.renderNode(expr);
                }

                {
                    r.nodeSectionBegin("blocks");
                    defer r.nodeSectionEnd();
                    r.renderNode(block);
                }
            }

            if (n.else_block) |e| {
                r.nodeSectionBegin("else");
                defer r.nodeSectionEnd();
                r.renderNode(e);
            }
        },
        .repeat => |n| {
            {
                r.nodeSectionBegin("expr");
                defer r.nodeSectionEnd();
                r.renderNode(n.expr);
            }
            {
                r.nodeSectionBegin("block");
                defer r.nodeSectionEnd();
                r.renderNode(n.block);
            }
        },
        .var_list_decl => |n| {
            {
                r.nodeSectionBegin("vars");
                defer r.nodeSectionEnd();
                r.printNodeRange(n.vars);
            }
            {
                r.nodeSectionBegin("exprs");
                defer r.nodeSectionEnd();
                r.printNodeRange(n.exprs);
            }
        },
        .attr_list_decl => |n| {
            {
                r.nodeSectionBegin("names");
                defer r.nodeSectionEnd();
                r.printNodeRange(n.names);
            }

            if (n.exprs) |exprs| {
                r.nodeSectionBegin("exprs");
                defer r.nodeSectionEnd();
                r.printNodeRange(exprs);
            }
        },
        .function => |n| {
            if (n.name) |name| {
                r.nodeSectionBegin("name");
                defer r.nodeSectionEnd();
                r.renderNode(name);
            }
            {
                r.nodeSectionBegin("body");
                defer r.nodeSectionEnd();
                r.renderNode(n.body);
            }
        },
        .function_body => |n| {
            if (n.params) |params| {
                r.nodeSectionBegin("params");
                defer r.nodeSectionEnd();
                r.renderNode(params);
            }
            {
                r.nodeSectionBegin("block");
                defer r.nodeSectionEnd();
                r.renderNode(n.block);
            }
        },
        .function_params => |n| {
            if (n.names) |names| {
                r.nodeSectionBegin("names");
                defer r.nodeSectionEnd();
                r.printIpRange(names);

                if (n.is_varargs) {
                    r.print("...", .{});
                }
            }
        },
        .function_name => |n| {
            {
                r.nodeSectionBegin("names");
                defer r.nodeSectionEnd();
                r.printIpRange(n.names);

                if (n.last) |last| {
                    r.print("{s}", .{r.p.ip.get(last).?});
                }
            }
        },
        .function_call => |n| {
            r.renderNode(n.prefix_expr);
        },
        .attr_name => |n| {
            {
                r.nodeSectionBegin("name");
                defer r.nodeSectionEnd();
                r.print("{s}", .{r.p.ip.get(n.name).?});
            }
            if (n.attr) |attr| {
                r.nodeSectionBegin("attr");
                defer r.nodeSectionEnd();
                r.print("{t}", .{attr});
            }
        },
        .attr_name_list => |n| {
            r.printNodeRange(n);
        },
        .table_constructor => |mn| {
            if (mn) |n| r.printNodeRange(n);
        },
        .table_field => |n| {
            switch (n) {
                .bare => |o| {
                    r.renderNode(o);
                },
                .indexed => |o| {
                    r.nodeSectionBegin("indexed");
                    defer r.nodeSectionEnd();

                    {
                        r.nodeSectionBegin("index");
                        defer r.nodeSectionEnd();
                        r.renderNode(o.index);
                    }
                    {
                        r.nodeSectionBegin("expr");
                        defer r.nodeSectionEnd();
                        r.renderNode(o.expr);
                    }
                },
                .named => |o| {
                    r.nodeSectionBegin("named");
                    defer r.nodeSectionEnd();

                    {
                        r.nodeSectionBegin("name");
                        defer r.nodeSectionEnd();
                        r.print("{s}", .{r.p.ip.get(o.name).?});
                    }
                    {
                        r.nodeSectionBegin("expr");
                        defer r.nodeSectionEnd();
                        r.renderNode(o.expr);
                    }
                },
            }
        },
        .args => |n| {
            switch (n) {
                .expr_list => |mo| if (mo) |o| {
                    r.printNodeRange(o);
                },
                .string => |o| {
                    r.print("{s}", .{r.p.ip.get(o).?});
                },
                .table_constructor => |o| {
                    r.renderNode(o);
                },
            }
        },
        .for_numeric => |n| {
            {
                r.nodeSectionBegin("name");
                defer r.nodeSectionEnd();
                r.print("{s}", .{r.p.ip.get(n.name).?});
            }
            {
                r.nodeSectionBegin("initial");
                defer r.nodeSectionEnd();
                r.renderNode(n.initial);
            }
            {
                r.nodeSectionBegin("limit");
                defer r.nodeSectionEnd();
                r.renderNode(n.limit);
            }
            if (n.step) |step| {
                r.nodeSectionBegin("step");
                defer r.nodeSectionEnd();
                r.renderNode(step);
            }
            {
                r.nodeSectionBegin("block");
                defer r.nodeSectionEnd();
                r.renderNode(n.block);
            }
        },
        .for_in => |n| {
            {
                r.nodeSectionBegin("names");
                defer r.nodeSectionEnd();
                r.printIpRange(n.names);
            }
            {
                r.nodeSectionBegin("names");
                defer r.nodeSectionEnd();
                r.printNodeRange(n.exprs);
            }
            {
                r.nodeSectionBegin("block");
                defer r.nodeSectionEnd();
                r.renderNode(n.block);
            }
        },
        .expr => |n| {
            switch (n) {
                .nil,
                .false,
                .true,
                .vararg,
                => r.print("{t}", .{n}),

                inline .integer,
                .float,
                => |e| r.print("{}", .{e}),

                .string => |e| r.print("{s}", .{r.p.ip.get(e).?}),

                .function,
                .prefix,
                .table,
                => |e| r.renderNode(e),

                .unary => |e| {
                    {
                        r.nodeSectionBegin("unary");
                        defer r.nodeSectionEnd();
                    }
                    {
                        r.nodeSectionBegin("op");
                        defer r.nodeSectionEnd();
                        r.print("{t}", .{e.op});
                    }
                    {
                        r.nodeSectionBegin("arg1");
                        defer r.nodeSectionEnd();
                        r.renderNode(e.expr1);
                    }
                },

                .binary => |e| {
                    {
                        r.nodeSectionBegin("binary");
                        defer r.nodeSectionEnd();
                    }
                    {
                        r.nodeSectionBegin("op");
                        defer r.nodeSectionEnd();
                        r.print("{t}", .{e.op});
                    }
                    {
                        r.nodeSectionBegin("arg1");
                        defer r.nodeSectionEnd();
                        r.renderNode(e.expr1);
                    }
                    {
                        r.nodeSectionBegin("arg1");
                        defer r.nodeSectionEnd();
                        r.renderNode(e.expr2);
                    }
                },
            }
        },
        .expr_list => |n| {
            r.printNodeRange(n);
        },
        .prefix_expr => |n| {
            switch (n.base) {
                .name => |e| {
                    r.nodeSectionBegin("name");
                    defer r.nodeSectionEnd();
                    r.print("{s}", .{r.p.ip.get(e).?});
                },
                .expr => |e| {
                    r.nodeSectionBegin("expr");
                    defer r.nodeSectionEnd();
                    r.renderNode(e);
                },
            }

            if (n.suffixes.len() != 0) {
                r.nodeSectionBegin("suffixes");
                defer r.nodeSectionEnd();
                r.printNodeRange(n.suffixes);
            }
        },
        .prefix_expr_suffix => |n| {
            switch (n) {
                .indexed => |o| {
                    r.nodeSectionBegin("indexed");
                    defer r.nodeSectionEnd();
                    r.renderNode(o);
                },
                .member => |o| {
                    r.nodeSectionBegin("member");
                    defer r.nodeSectionEnd();
                    r.print("{s}", .{r.p.ip.get(o).?});
                },
                .args => |o| {
                    r.nodeSectionBegin("args");
                    defer r.nodeSectionEnd();
                    r.renderNode(o);
                },
                .methodargs => |o| {
                    r.nodeSectionBegin("methodargs");
                    defer r.nodeSectionEnd();

                    {
                        r.nodeSectionBegin("name");
                        defer r.nodeSectionEnd();
                        r.print("{s}", .{r.p.ip.get(o.name).?});
                    }
                    {
                        r.nodeSectionBegin("args");
                        defer r.nodeSectionEnd();
                        r.renderNode(o.args);
                    }
                },
            }
        },
    }
}
