//! Layout rules of the main window that need no widgets: when the mixer is shown, which track strips a compact
//! mixer keeps. Pure logic: no allocation, no globals, no UI dependencies.

const std = @import("std");
const testing = std.testing;

/// What the `view` socket command asks for.
pub const ViewCommand = enum { mixer, arrange, toggle };

/// The word after `view`: "mixer", "arrange" or "toggle" (lower case, nothing else).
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
    };
}

/// Whether the docked mixer panel takes room in the main window: the Mixer window shows the strips while it is
/// open, so the dock stays collapsed then whatever is wanted.
pub fn dockVisible(mixer_shown: bool, popped_out: bool) bool {
    return mixer_shown and !popped_out;
}

test "parseViewCommand: mixer, arrange and toggle, nothing else" {
    try testing.expectEqual(@as(?ViewCommand, .mixer), parseViewCommand("mixer"));
    try testing.expectEqual(@as(?ViewCommand, .arrange), parseViewCommand("arrange"));
    try testing.expectEqual(@as(?ViewCommand, .toggle), parseViewCommand("toggle"));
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
