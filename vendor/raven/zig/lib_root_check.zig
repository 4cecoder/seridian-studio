//! Keeps src/lib_root.zig (the root of libraven.a in Seridian's build.zig) in step with ported.txt (the list the
//! CMake build and the porting tools use): both must name the same translated sources.
const std = @import("std");

const ported = @embedFile("ported.txt");
const root = @embedFile("src/lib_root.zig");

/// One `src/x/y.c` line of ported.txt becomes the import path `x/y.zig` (web/src/f.c becomes web/f.zig).
fn importPath(buf: []u8, entry: []const u8) []const u8 {
    var rest = entry;
    var prefix: []const u8 = "";
    if (std.mem.startsWith(u8, rest, "web/src/")) {
        rest = rest["web/src/".len..];
        prefix = "web/";
    } else if (std.mem.startsWith(u8, rest, "src/")) {
        rest = rest["src/".len..];
    }
    const stem = rest[0 .. std.mem.lastIndexOfScalar(u8, rest, '.') orelse rest.len];
    return std.fmt.bufPrint(buf, "@import(\"{s}{s}.zig\")", .{ prefix, stem }) catch unreachable;
}

test "lib_root.zig imports exactly the sources of ported.txt" {
    var listed: usize = 0;
    var lines = std.mem.splitScalar(u8, ported, '\n');
    while (lines.next()) |line| {
        const code = std.mem.trim(u8, line[0 .. std.mem.indexOfScalar(u8, line, '#') orelse line.len], " \t\r");
        if (code.len == 0) continue;
        listed += 1;
        var buf: [256]u8 = undefined;
        const needle = importPath(&buf, code);
        std.testing.expect(std.mem.indexOf(u8, root, needle) != null) catch |err| {
            std.debug.print("lib_root.zig does not import {s} (from ported.txt entry {s})\n", .{ needle, code });
            return err;
        };
    }
    try std.testing.expectEqual(listed, std.mem.count(u8, root, "_ = @import(\""));
}
