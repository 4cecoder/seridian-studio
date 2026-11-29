//! The wording of the "Save changes?" prompt (docs/QA.md U20): the session name in the text, buttons named for
//! what they do. Pure logic: no UI.

const std = @import("std");
const testing = std.testing;

/// What the user was about to do when the prompt came up.
pub const Purpose = enum { close_window, new_session, open_session };

pub const save_label = "Save";
pub const discard_label = "Don't Save";
pub const cancel_label = "Cancel";

/// Bytes the prompt text can take: the name (cut at `name_limit`) and the sentence around it.
pub const text_capacity = 320;
const name_limit = 96;

/// The heading: `Save changes to "name"?`.
pub fn title(out: []u8, name: []const u8) []const u8 {
    var used = @min(name.len, name_limit);
    while (used > 0 and used < name.len and (name[used] & 0xC0) == 0x80) used -= 1;
    const cut = if (used < name.len) "..." else "";
    return std.fmt.bufPrint(out, "Save changes to \"{s}{s}\"?", .{ name[0..used], cut }) catch out[0..0];
}

/// The sentence under the heading: what Save and Don't Save do for this purpose.
pub fn body(out: []u8, purpose: Purpose) []const u8 {
    const next = switch (purpose) {
        .close_window => "before closing",
        .new_session => "before starting a new session",
        .open_session => "before opening another session",
    };
    return std.fmt.bufPrint(out, "Your changes will be lost if you don't save them {s}.", .{next}) catch out[0..0];
}

test "title: names the session" {
    var out: [text_capacity]u8 = undefined;
    try testing.expectEqualStrings("Save changes to \"sess2\"?", title(&out, "sess2"));
}

test "title: a long name is cut, never overflowing" {
    var out: [text_capacity]u8 = undefined;
    var name: [200]u8 = undefined;
    @memset(&name, 'n');
    const text = title(&out, &name);
    try testing.expect(text.len > 0 and text.len < text_capacity);
    try testing.expect(std.mem.endsWith(u8, text, "\"?"));
}

test "body: says what happens next for each purpose" {
    var out: [text_capacity]u8 = undefined;
    try testing.expect(std.mem.indexOf(u8, body(&out, .close_window), "closing") != null);
    try testing.expect(std.mem.indexOf(u8, body(&out, .new_session), "new session") != null);
    try testing.expect(std.mem.indexOf(u8, body(&out, .open_session), "another session") != null);
}

test "body: says the changes are lost without Save, and never uses Yes or No" {
    var out: [text_capacity]u8 = undefined;
    for ([_]Purpose{ .close_window, .new_session, .open_session }) |purpose| {
        const text = body(&out, purpose);
        try testing.expect(std.mem.indexOf(u8, text, "lost") != null);
        try testing.expect(std.mem.indexOf(u8, text, "Yes") == null);
        try testing.expect(std.mem.indexOf(u8, text, "No ") == null);
    }
}

test "button labels follow the Mac and Linux convention" {
    try testing.expectEqualStrings("Save", save_label);
    try testing.expectEqualStrings("Don't Save", discard_label);
    try testing.expectEqualStrings("Cancel", cancel_label);
}
