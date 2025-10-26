const std = @import("std");

const Writer = std.io.Writer;
const CountingWriter = @This();

count: u64,
writer: Writer,
base_writer: *Writer,

pub fn init(base_writer: *Writer) CountingWriter {
    return .{
        .count = 0,
        .writer = .{
            .vtable = &.{
                .drain = drain,
                .sendFile = sendFile,
            },
            .buffer = &.{},
        },
        .base_writer = base_writer,
    };
}

pub fn drain(w: *Writer, data: []const []const u8, splat: usize) std.io.Writer.Error!usize {
    const cw: *CountingWriter = @alignCast(@fieldParentPtr("writer", w));
    const written = try cw.base_writer.vtable.drain(cw.base_writer, data, splat);
    cw.count += @intCast(written);
    return written;
}

pub fn sendFile(w: *Writer, file_reader: *std.fs.File.Reader, limit: std.io.Limit) std.io.Writer.FileError!usize {
    const cw: *CountingWriter = @alignCast(@fieldParentPtr("writer", w));
    return cw.base_writer.vtable.sendFile(cw.base_writer, file_reader, limit);
}
