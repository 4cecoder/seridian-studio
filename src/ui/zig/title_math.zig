//! What the window and the header call the session: the folder it lives in, else its project name, else
//! "Untitled Session". Pure logic: no allocation, no globals, no UI dependencies.

const std = @import("std");
const testing = std.testing;

/// Name shown for a session that has neither a folder nor a name.
pub const untitled = "Untitled Session";
/// What follows the session name in the window title.
pub const app_suffix = " \u{2014} Seridian Studio";
/// Most bytes of the session name kept (the window title adds `app_suffix`).
pub const max_name_bytes = 96;

/// Copies `text` into `out`, control bytes as '?', at most `out.len` bytes and never ending inside a UTF-8 character.
fn copyPrintable(out: []u8, text: []const u8) []const u8 {
    var used = @min(text.len, out.len);
    // a cut that lands on a continuation byte (10xxxxxx) is moved back to the start of that character
    while (used > 0 and used < text.len and (text[used] & 0xC0) == 0x80) used -= 1;
    for (text[0..used], out[0..used]) |c, *o| o.* = if (c < 0x20 or c == 0x7f) '?' else c;
    return out[0..used];
}

/// The name to show for a session: the last part of its folder, else the stored project name, else `untitled`.
/// The stored name is not trusted: a session saved under one name and copied to another folder still holds the old
/// name in project.daw, and the folder is what the user sees in the file manager.
pub fn sessionName(out: *[max_name_bytes]u8, project_name: []const u8, folder: ?[]const u8) []const u8 {
    if (folder) |path| {
        const trimmed = std.mem.trimEnd(u8, path, "/");
        const last = if (std.mem.lastIndexOfScalar(u8, trimmed, '/')) |slash| trimmed[slash + 1 ..] else trimmed;
        if (last.len > 0) return copyPrintable(out, last);
    }
    if (project_name.len > 0 and !std.mem.eql(u8, project_name, "Untitled")) return copyPrintable(out, project_name);
    return untitled;
}

/// What goes in front of the name of a session with unsaved changes (U15).
pub const dirty_mark = "\u{2022} ";

/// `name`, with `dirty_mark` in front when the session has unsaved changes.
pub fn markedName(out: *[max_name_bytes + dirty_mark.len]u8, name: []const u8, dirty: bool) []const u8 {
    const prefix: []const u8 = if (dirty) dirty_mark else "";
    @memcpy(out[0..prefix.len], prefix);
    const kept = @min(name.len, max_name_bytes);
    @memcpy(out[prefix.len..][0..kept], name[0..kept]);
    return out[0 .. prefix.len + kept];
}

/// "<name> — Seridian Studio" in `out`, cut when it does not fit.
pub fn windowTitle(out: []u8, name: []const u8) []const u8 {
    var used: usize = 0;
    for ([_][]const u8{ name, app_suffix }) |part| {
        const room = out.len - used;
        const piece = if (part.len <= room) part else copyCut(part, room);
        @memcpy(out[used..][0..piece.len], piece);
        used += piece.len;
        if (piece.len < part.len) break;
    }
    return out[0..used];
}

/// The longest prefix of `text` of at most `room` bytes that does not end inside a UTF-8 character.
fn copyCut(text: []const u8, room: usize) []const u8 {
    var used = @min(text.len, room);
    while (used > 0 and used < text.len and (text[used] & 0xC0) == 0x80) used -= 1;
    return text[0..used];
}

test "sessionName: the folder's last part wins over the stored project name" {
    var buf: [max_name_bytes]u8 = undefined;
    try testing.expectEqualStrings("lofi", sessionName(&buf, "nick-session-backup-20261125", "/home/u/music/lofi"));
    try testing.expectEqualStrings("lofi", sessionName(&buf, "", "/home/u/music/lofi/"));
    try testing.expectEqualStrings("lofi", sessionName(&buf, "Untitled", "lofi"));
}

test "sessionName: without a folder the project name, else Untitled Session" {
    var buf: [max_name_bytes]u8 = undefined;
    try testing.expectEqualStrings("My Song", sessionName(&buf, "My Song", null));
    try testing.expectEqualStrings("My Song", sessionName(&buf, "My Song", ""));
    try testing.expectEqualStrings(untitled, sessionName(&buf, "", null));
    try testing.expectEqualStrings(untitled, sessionName(&buf, "Untitled", null));
    try testing.expectEqualStrings(untitled, sessionName(&buf, "", ""));
}

test "sessionName: a folder with no usable last part falls back to the project name" {
    var buf: [max_name_bytes]u8 = undefined;
    try testing.expectEqualStrings("Song", sessionName(&buf, "Song", "/"));
    try testing.expectEqualStrings("Song", sessionName(&buf, "Song", "///"));
    try testing.expectEqualStrings(untitled, sessionName(&buf, "", "/"));
}

test "sessionName: control bytes become '?', and a long name is cut on a character boundary" {
    var buf: [max_name_bytes]u8 = undefined;
    try testing.expectEqualStrings("a?b?c", sessionName(&buf, "", "/x/a\nb\x7fc"));
    var long: [200]u8 = undefined;
    @memset(&long, 'x');
    try testing.expectEqual(@as(usize, max_name_bytes), sessionName(&buf, "", &long).len);
    // 'é' is two bytes; a cut in the middle of one is moved back
    var accents: [200]u8 = undefined;
    for (0..100) |i| {
        accents[2 * i] = 0xC3;
        accents[2 * i + 1] = 0xA9;
    }
    const cut = sessionName(&buf, "", accents[0..200]);
    try testing.expect(cut.len <= max_name_bytes and cut.len % 2 == 0);
    try testing.expect(std.unicode.utf8ValidateSlice(cut));
}

test "windowTitle: name, a dash, the app name; cut cleanly in a small buffer" {
    var buf: [160]u8 = undefined;
    try testing.expectEqualStrings("lofi \u{2014} Seridian Studio", windowTitle(&buf, "lofi"));
    var small: [8]u8 = undefined;
    const cut = windowTitle(&small, "lofi");
    try testing.expect(cut.len <= small.len);
    try testing.expect(std.unicode.utf8ValidateSlice(cut));
    var none: [0]u8 = undefined;
    try testing.expectEqualStrings("", windowTitle(&none, "lofi"));
}

test "markedName: a clean session keeps its name, a dirty one gets a dot in front" {
    var buf: [max_name_bytes + dirty_mark.len]u8 = undefined;
    try testing.expectEqualStrings("lofi", markedName(&buf, "lofi", false));
    try testing.expectEqualStrings("\u{2022} lofi", markedName(&buf, "lofi", true));
}

test "markedName: the longest name still fits with the dot" {
    var buf: [max_name_bytes + dirty_mark.len]u8 = undefined;
    var name: [max_name_bytes]u8 = undefined;
    @memset(&name, 'n');
    try testing.expectEqual(@as(usize, max_name_bytes + dirty_mark.len), markedName(&buf, &name, true).len);
}

test "windowTitle: a dirty session reads '• name — Seridian Studio'" {
    var name_buf: [max_name_bytes + dirty_mark.len]u8 = undefined;
    var out: [160]u8 = undefined;
    try testing.expectEqualStrings("\u{2022} lofi \u{2014} Seridian Studio", windowTitle(&out, markedName(&name_buf, "lofi", true)));
    try testing.expectEqualStrings("lofi \u{2014} Seridian Studio", windowTitle(&out, markedName(&name_buf, "lofi", false)));
}
