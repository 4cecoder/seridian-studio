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
