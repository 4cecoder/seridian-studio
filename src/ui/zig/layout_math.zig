//! Layout rules of the main window that need no widgets: when the mixer is shown, which track strips a compact
//! mixer keeps. Pure logic: no allocation, no globals, no UI dependencies.

const std = @import("std");
const testing = std.testing;

/// What the `view` socket command asks for.
pub const ViewCommand = enum { mixer, arrange, toggle, compact, full };

/// The word after `view`: "mixer", "arrange", "toggle", "compact" or "full" (lower case, nothing else).
pub fn parseViewCommand(text: []const u8) ?ViewCommand {
    inline for (@typeInfo(ViewCommand).@"enum".field_names) |name| {
        if (std.mem.eql(u8, text, name)) return @field(ViewCommand, name);
    }
    return null;
}

/// Whether the mixer is wanted after `command`, given whether it is wanted now.
pub fn applyView(command: ViewCommand, mixer_shown: bool) bool {
    return switch (command) {
        .mixer => true,
        .arrange => false,
        .toggle => !mixer_shown,
        .compact, .full => mixer_shown,
    };
}

/// Whether the mixer is compact (trailing empty tracks hidden) after `command`, given whether it is now.
pub fn applyDensity(command: ViewCommand, compact: bool) bool {
    return switch (command) {
        .compact => true,
        .full => false,
        .mixer, .arrange, .toggle => compact,
    };
}

/// How many tracks, from the first, the mixer strips and the arrangement lanes show. `used` says which tracks hold
/// something (clips, notes, an instrument). A full mixer shows all of them. A compact one drops the empty tracks at
/// the end, but never the track in `keep` (the one being edited) and never below one track; the empty tracks between
/// used ones stay, so a track keeps its place. The track count of the session is not touched.
pub fn visibleTrackCount(used: []const bool, compact: bool, keep: ?usize) usize {
    if (!compact or used.len == 0) return used.len;
    var count: usize = 1;
    for (used, 0..) |is_used, i| {
        if (is_used) count = i + 1;
    }
    if (keep) |kept| {
        if (kept < used.len) count = @max(count, kept + 1);
    }
    return count;
}

/// Whether the docked mixer panel takes room in the main window: the Mixer window shows the strips while it is
/// open, so the dock stays collapsed then whatever is wanted.
pub fn dockVisible(mixer_shown: bool, popped_out: bool) bool {
    return mixer_shown and !popped_out;
}

/// The text after `ok` for a `view` command. While the Mixer window is open the docked panel is collapsed whatever is
/// wanted, so the reply says the mixer is in its own window instead of claiming it was shown or hidden (QA B42).
/// `compact` and `full` also say whether the mixer is shown (QA B41).
pub fn viewReply(command: ViewCommand, mixer_shown: bool, popped_out: bool) []const u8 {
    if (popped_out) return switch (command) {
        .mixer, .arrange, .toggle => "mixer is in its own window",
        .compact => "mixer compact (mixer is in its own window)",
        .full => "mixer full (mixer is in its own window)",
    };
    return switch (command) {
        .mixer, .arrange, .toggle => if (mixer_shown) "mixer shown" else "mixer hidden",
        .compact => if (mixer_shown) "mixer compact (mixer shown)" else "mixer compact (mixer hidden)",
        .full => if (mixer_shown) "mixer full (mixer shown)" else "mixer full (mixer hidden)",
    };
}

/// The track the piano roll shows after the notes of `cleared` were removed from a compact mixer: the cleared track
/// is empty now, so the selection moves to the last track that holds something (track 0 when none does), and the
/// compact mixer can shrink again (QA U13). `used` says which tracks hold something.
pub fn selectionAfterClear(used: []const bool, cleared: usize) usize {
    _ = cleared;
    var last: usize = 0;
    for (used, 0..) |is_used, i| {
        if (is_used) last = i;
    }
    return last;
}

/// A button of a fixed size: the width it gets and the horizontal padding it is given so its text is not clipped.
pub const ButtonFit = struct { width: f32, padding_x: f32 };

/// Fits `text_width` into a button asked to be `requested_width` wide. The theme's `theme_padding_x` on each side
/// is too much for a narrow button (the glyph of "M" in a 28 px button was clipped to look like "N", QA U14), so the
/// padding shrinks down to `min_padding_x` before the button is widened.
pub fn fitFixedButton(requested_width: f32, text_width: f32, theme_padding_x: f32, min_padding_x: f32) ButtonFit {
    const room = (requested_width - text_width) / 2.0;
    const padding = @min(theme_padding_x, @max(min_padding_x, room));
    return .{ .width = @max(requested_width, text_width + 2.0 * padding), .padding_x = padding };
}

test "viewReply: shown or hidden, or that the mixer is in its own window" {
    try testing.expectEqualStrings("mixer shown", viewReply(.mixer, true, false));
    try testing.expectEqualStrings("mixer hidden", viewReply(.arrange, false, false));
    try testing.expectEqualStrings("mixer shown", viewReply(.toggle, true, false));
    try testing.expectEqualStrings("mixer hidden", viewReply(.toggle, false, false));
    for ([_]ViewCommand{ .mixer, .arrange, .toggle }) |c| {
        try testing.expectEqualStrings("mixer is in its own window", viewReply(c, true, true));
        try testing.expectEqualStrings("mixer is in its own window", viewReply(c, false, true));
    }
}

test "viewReply: compact and full say how the mixer is shown" {
    try testing.expectEqualStrings("mixer compact (mixer shown)", viewReply(.compact, true, false));
    try testing.expectEqualStrings("mixer compact (mixer hidden)", viewReply(.compact, false, false));
    try testing.expectEqualStrings("mixer compact (mixer is in its own window)", viewReply(.compact, true, true));
    try testing.expectEqualStrings("mixer full (mixer shown)", viewReply(.full, true, false));
    try testing.expectEqualStrings("mixer full (mixer hidden)", viewReply(.full, false, false));
    try testing.expectEqualStrings("mixer full (mixer is in its own window)", viewReply(.full, false, true));
}

test "selectionAfterClear: the last track that still holds something, else the first" {
    try testing.expectEqual(@as(usize, 0), selectionAfterClear(&.{ true, false, false, false, false, false, false, false }, 1));
    try testing.expectEqual(@as(usize, 2), selectionAfterClear(&.{ true, false, true, false, false, false, false, false }, 6));
    try testing.expectEqual(@as(usize, 0), selectionAfterClear(&.{ false, false, false, false, false, false, false, false }, 6));
    try testing.expectEqual(@as(usize, 0), selectionAfterClear(&.{}, 0));
}

test "parseViewCommand: mixer, arrange, toggle, compact and full, nothing else" {
    try testing.expectEqual(@as(?ViewCommand, .mixer), parseViewCommand("mixer"));
    try testing.expectEqual(@as(?ViewCommand, .arrange), parseViewCommand("arrange"));
    try testing.expectEqual(@as(?ViewCommand, .toggle), parseViewCommand("toggle"));
    try testing.expectEqual(@as(?ViewCommand, .compact), parseViewCommand("compact"));
    try testing.expectEqual(@as(?ViewCommand, .full), parseViewCommand("full"));
    try testing.expectEqual(@as(?ViewCommand, null), parseViewCommand(""));
    try testing.expectEqual(@as(?ViewCommand, null), parseViewCommand("Mixer"));
    try testing.expectEqual(@as(?ViewCommand, null), parseViewCommand("mixer "));
}

test "applyView: mixer shows, arrange hides, toggle flips" {
    try testing.expect(applyView(.mixer, false));
    try testing.expect(applyView(.mixer, true));
    try testing.expect(!applyView(.arrange, true));
    try testing.expect(!applyView(.arrange, false));
    try testing.expect(!applyView(.toggle, true));
    try testing.expect(applyView(.toggle, false));
}

test "dockVisible: the docked panel shows only while wanted and not popped out" {
    try testing.expect(dockVisible(true, false));
    try testing.expect(!dockVisible(false, false));
    try testing.expect(!dockVisible(true, true));
    try testing.expect(!dockVisible(false, true));
}

test "L6: applyView leaves the mixer's visibility alone for compact and full, applyDensity does the rest" {
    try testing.expect(applyView(.compact, true));
    try testing.expect(!applyView(.full, false));
    try testing.expect(applyDensity(.compact, false));
    try testing.expect(!applyDensity(.full, true));
    try testing.expect(applyDensity(.compact, true));
    try testing.expect(!applyDensity(.full, false));
    // the other words do not touch the density
    try testing.expect(applyDensity(.mixer, true));
    try testing.expect(!applyDensity(.arrange, false));
    try testing.expect(applyDensity(.toggle, true));
}

test "L6: a full mixer shows every track, a compact one drops the trailing empty ones" {
    const used = [_]bool{ true, false, true, false, false, false, false, false };
    try testing.expectEqual(@as(usize, 8), visibleTrackCount(&used, false, null));
    try testing.expectEqual(@as(usize, 3), visibleTrackCount(&used, true, null));
    // an empty track between used ones stays
    try testing.expectEqual(@as(usize, 8), visibleTrackCount(&[_]bool{ true, false, false, false, false, false, false, true }, true, null));
}

test "L6: a compact mixer keeps at least one track and the track being edited" {
    const none: [8]bool = @splat(false);
    try testing.expectEqual(@as(usize, 1), visibleTrackCount(&none, true, null));
    try testing.expectEqual(@as(usize, 5), visibleTrackCount(&none, true, 4));
    const some = [_]bool{ true, true, false, false, false, false, false, false };
    try testing.expectEqual(@as(usize, 2), visibleTrackCount(&some, true, 1));
    try testing.expectEqual(@as(usize, 2), visibleTrackCount(&some, true, 0));
    // a track to keep outside the list is ignored
    try testing.expectEqual(@as(usize, 2), visibleTrackCount(&some, true, 20));
    try testing.expectEqual(@as(usize, 0), visibleTrackCount(&[_]bool{}, true, null));
}

test "L6: with every track used, compact is the same as full" {
    const all: [8]bool = @splat(true);
    try testing.expectEqual(@as(usize, 8), visibleTrackCount(&all, true, null));
}

test "U14: the padding shrinks before a fixed button is widened" {
    // "M" is about 13 px wide at 14 px; the theme pads 12 px a side, so a 28 px button left 4 px for it
    const m = fitFixedButton(28.0, 13.0, 12.0, 3.0);
    try testing.expectEqual(@as(f32, 28.0), m.width);
    try testing.expectEqual(@as(f32, 7.5), m.padding_x);
    try testing.expect(m.width - 2.0 * m.padding_x >= 13.0);
}

test "U14: a button that fits with the theme padding keeps it" {
    const fit = fitFixedButton(104.0, 40.0, 12.0, 3.0);
    try testing.expectEqual(@as(f32, 104.0), fit.width);
    try testing.expectEqual(@as(f32, 12.0), fit.padding_x);
}

test "U14: a text wider than the button at minimum padding widens the button" {
    const fit = fitFixedButton(28.0, 40.0, 12.0, 3.0);
    try testing.expectEqual(@as(f32, 46.0), fit.width);
    try testing.expectEqual(@as(f32, 3.0), fit.padding_x);
}

test "U14: the text always fits inside the button, over a sweep of widths" {
    var w: f32 = 4.0;
    while (w < 120.0) : (w += 3.5) {
        var requested: f32 = 16.0;
        while (requested < 140.0) : (requested += 7.0) {
            const fit = fitFixedButton(requested, w, 12.0, 3.0);
            try testing.expect(fit.width >= requested);
            try testing.expect(fit.width - 2.0 * fit.padding_x >= w);
            try testing.expect(fit.padding_x <= 12.0 and fit.padding_x >= 3.0);
        }
    }
}
