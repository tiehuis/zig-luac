const std = @import("std");
const tokenize = @import("tokenize.zig");
const Tokenizer = tokenize.Tokenizer;
const Token = tokenize.Token;
const Parser = @import("Parse.zig");
const AstRenderer = @import("AstRenderer.zig");
const Gen = @import("Gen.zig");
const CountingWriter = @import("CountingWriter.zig");

const log = std.log.scoped(.main);

pub const std_options: std.Options = .{
    .log_level = .info,
};

pub fn main() !void {
    var allocator: std.heap.GeneralPurposeAllocator(.{}) = .init;
    var gpa = allocator.allocator();

    const args = try std.process.argsAlloc(gpa);
    defer std.process.argsFree(gpa, args);
    if (args.len < 2) return error.ExpectedFilename;

    const filename = args[1];
    var file = try std.fs.cwd().openFile(filename, .{});
    const source = try file.readToEndAllocOptions(gpa, 8 * 1024 * 1024, null, .@"64", 0);
    defer gpa.free(source);

    var buffer: [4096]u8 = undefined;
    var stdout = std.fs.File.stdout().writer(&buffer);

    _ = try compile(gpa, filename, &stdout.interface, source);
}

// Source -> Tokens -> Parse -> Bytecode generation
pub fn compile(gpa: std.mem.Allocator, filename: []const u8, w: *std.io.Writer, source: [:0]const u8) !usize {
    const tokens = try Tokenizer.tokenize(gpa, source);
    defer gpa.free(tokens);

    for (tokens, 0..) |tok, i| {
        log.debug("{:>4}: {t:<11}: {s:<5}", .{ i, tok.tag, source[tok.loc.start..tok.loc.end] });
    }

    var parser: Parser = .init(gpa, source, tokens);
    defer parser.deinit();
    const root = try parser.parse();

    AstRenderer.render(&parser, root);

    var gen: Gen = .init(gpa, &parser);
    defer gen.deinit();

    const f = try gen.gen(root);

    var cw: CountingWriter = .init(w);
    try f.render(filename, &cw.writer, parser.ip);
    return cw.count;
}

comptime {
    _ = &@import("test.zig");
}
