//! Where the file choosers start and what Export proposes (docs/QA.md U21). Pure logic: no UI, no allocation.

const std = @import("std");
const testing = std.testing;

/// The name Export proposes for a session that has none yet.
pub const untitled_export_name = "mix.wav";
/// Bytes an export name can take: the session name plus ".wav" and the end marker.
pub const export_name_capacity = 128;

/// The folder the Open and Save As choosers start in: the one that holds the session folder, where its sibling
/// sessions are. Null when the session has no folder yet (the chooser then starts in the last folder used, or the
/// home folder, as Raven does).
pub fn startFolder(session_folder: ?[]const u8) ?[]const u8 {
    const folder = session_folder orelse return null;
    if (folder.len == 0 or folder[0] != '/') return null;
    const trimmed = std.mem.trimEnd(u8, folder, "/");
    const slash = std.mem.lastIndexOfScalar(u8, trimmed, '/') orelse return null;
    if (trimmed.len == 0) return null; // the root itself has no parent
    return if (slash == 0) "/" else trimmed[0..slash];
}

/// The file name Export proposes: "<session name>.wav", or `untitled_export_name` for an unnamed session. A "/" in
/// the name becomes "_" so the proposal stays one file name. The result is in `out`, ended by a 0 byte.
pub fn exportName(out: *[export_name_capacity]u8, session_name: []const u8, named: bool) [:0]const u8 {
    const extension = ".wav";
    if (!named or session_name.len == 0) {
        @memcpy(out[0..untitled_export_name.len], untitled_export_name);
        out[untitled_export_name.len] = 0;
        return out[0..untitled_export_name.len :0];
    }
    var used = @min(session_name.len, export_name_capacity - extension.len - 1);
    while (used > 0 and used < session_name.len and (session_name[used] & 0xC0) == 0x80) used -= 1;
    for (session_name[0..used], out[0..used]) |c, *o| o.* = if (c == '/') '_' else c;
    @memcpy(out[used..][0..extension.len], extension);
    out[used + extension.len] = 0;
    return out[0 .. used + extension.len :0];
}

test "startFolder: the parent of the session folder" {
    try testing.expectEqualStrings("/home/u/music", startFolder("/home/u/music/lofi").?);
    try testing.expectEqualStrings("/home/u/music", startFolder("/home/u/music/lofi/").?);
}

test "startFolder: a session directly under the root starts in the root" {
    try testing.expectEqualStrings("/", startFolder("/lofi").?);
}

test "startFolder: no folder, no start folder (last used or home decide)" {
    try testing.expect(startFolder(null) == null);
    try testing.expect(startFolder("") == null);
    try testing.expect(startFolder("lofi") == null);
    try testing.expect(startFolder("/") == null);
}

test "exportName: the session name plus .wav" {
    var out: [export_name_capacity]u8 = undefined;
    try testing.expectEqualStrings("sess2.wav", exportName(&out, "sess2", true));
}

test "exportName: an unnamed session keeps mix.wav" {
    var out: [export_name_capacity]u8 = undefined;
    try testing.expectEqualStrings("mix.wav", exportName(&out, "Untitled Session", false));
}

test "exportName: a slash cannot split the proposal, and a long name is cut" {
    var out: [export_name_capacity]u8 = undefined;
    try testing.expectEqualStrings("a_b.wav", exportName(&out, "a/b", true));
    var long: [300]u8 = undefined;
    @memset(&long, 'n');
    const text = exportName(&out, &long, true);
    try testing.expect(std.mem.endsWith(u8, text, ".wav"));
    try testing.expect(text.len < export_name_capacity);
    try testing.expectEqual(@as(u8, 0), text[text.len]);
}
