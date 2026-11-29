//! Layout rules of the main window that need no widgets: when the mixer is shown, which track strips a compact
//! mixer keeps. Pure logic: no allocation, no globals, no UI dependencies.

const std = @import("std");
const testing = std.testing;

/// How the mixer is shown: not at all, as one slim strip (the compact dock) or as the full channel strips.
pub const MixerMode = enum { hidden, compact, full };

/// Ctrl+M: hidden, then compact, then full, then hidden again.
pub fn nextMixerMode(mode: MixerMode) MixerMode {
    return switch (mode) {
        .hidden => .compact,
        .compact => .full,
        .full => .hidden,
    };
}

/// The tallest window that starts with the compact dock; a taller one has room for the full mixer.
pub const compact_default_max_height: u32 = 1100;

/// The mode at startup: compact when the window is `compact_default_max_height` high or less, else full.
pub fn defaultMixerMode(window_height: u32) MixerMode {
    return if (window_height <= compact_default_max_height) .compact else .full;
}

/// The mode of a mixer that is `shown` or not and slim (one strip) or not.
pub fn modeOf(shown: bool, slim: bool) MixerMode {
    if (!shown) return .hidden;
    return if (slim) .compact else .full;
}

/// Height of one arrangement track lane.
pub const lane_height: f32 = 96.0;
/// What the arrangement panel takes above and below its lanes: tabs, header row, ruler, padding.
pub const arrangement_chrome: f32 = 112.0;
/// Track lanes the arrangement is guaranteed room for (U17: five lanes made the full mixer unreachable below about
/// 1195 px of window height; the lanes scroll, so a lane and three quarters is the floor).
pub const min_arrangement_lanes: f32 = 1.75;
/// The share of the body the arrangement is guaranteed, when that is more than the lanes need.
pub const min_arrangement_share: f32 = 0.40;
/// Natural height of the full mixer panel.
pub const full_mixer_height: f32 = 360.0;
/// Height of the compact dock: one 28 px row and the panel padding.
pub const compact_dock_height: f32 = 44.0;
/// Gap between the arrangement and the mixer.
pub const body_gap: f32 = 10.0;
/// What the window keeps above the arrangement (header, transport, tabs) and below the mixer (status row, padding).
pub const body_reserved: f32 = 233.0;

/// The room the arrangement and the mixer share in a window `window_height` high.
pub fn bodyHeight(window_height: f32) f32 {
    return @max(0.0, window_height - body_reserved);
}

/// The least the arrangement is given: `min_arrangement_lanes` lanes (fewer when the session has fewer tracks) or
/// `min_arrangement_share` of the body, whichever is larger.
pub fn arrangementMin(body: f32, track_count: usize) f32 {
    const lanes = @min(min_arrangement_lanes, @as(f32, @floatFromInt(@max(track_count, 1))));
    return @max(lanes * lane_height + arrangement_chrome, min_arrangement_share * body);
}

/// How the body is split.
pub const BodyPlan = struct {
    /// What is shown: `full` falls back to `compact` when the full mixer would take the arrangement's minimum.
    mode: MixerMode,
    mixer_height: f32,
    arrangement_height: f32,
};

/// Splits `body` between the arrangement and the mixer. The arrangement is guaranteed `arrangementMin`; the mixer
/// gives way first: a full mixer that does not fit becomes the compact dock, and a compact dock is one slim strip.
pub fn planBody(body: f32, wanted: MixerMode, track_count: usize) BodyPlan {
    if (wanted == .hidden) return .{ .mode = .hidden, .mixer_height = 0.0, .arrangement_height = body };
    if (wanted == .full) {
        const left = body - body_gap - full_mixer_height;
        if (left >= arrangementMin(body, track_count)) return .{ .mode = .full, .mixer_height = full_mixer_height, .arrangement_height = left };
    }
    return .{ .mode = .compact, .mixer_height = compact_dock_height, .arrangement_height = @max(0.0, body - body_gap - compact_dock_height) };
}

/// The narrowest window whose compact dock still has room for the master next to the track's controls.
pub const compact_master_min_width: f32 = 1000.0;

/// Whether the compact dock shows the master fader and meter at this window width.
pub fn compactDockShowsMaster(window_width: f32) bool {
    return window_width >= compact_master_min_width;
}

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

/// Whether the docked mixer is the compact dock (one slim strip) after `command`, given whether it is now: `compact`
/// asks for it, `full` for the channel strips, the others leave it.
pub fn applySlim(command: ViewCommand, slim: bool) bool {
    return switch (command) {
        .compact => true,
        .full => false,
        .mixer, .arrange, .toggle => slim,
    };
}

/// The engine state chip (STOPPED, PLAYING, REC) is a small status chip, not a button-sized pill: text size, padding
/// on each side, and the corner radius that rounds it.
pub const chip_text_size: f32 = 11.0;
pub const chip_padding_x: f32 = 8.0;
pub const chip_padding_y: f32 = 3.0;
pub const chip_corner_radius: f32 = 9.0;

/// The width of a chip whose widest text is `widest_text` wide.
pub fn chipWidth(widest_text: f32) f32 {
    return widest_text + 2.0 * chip_padding_x;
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

test "MixerMode: Ctrl+M cycles hidden, compact, full, hidden" {
    try testing.expectEqual(MixerMode.compact, nextMixerMode(.hidden));
    try testing.expectEqual(MixerMode.full, nextMixerMode(.compact));
    try testing.expectEqual(MixerMode.hidden, nextMixerMode(.full));
}

test "MixerMode: the default is compact up to 1100 px of window height, full above" {
    try testing.expectEqual(MixerMode.compact, defaultMixerMode(600));
    try testing.expectEqual(MixerMode.compact, defaultMixerMode(920));
    try testing.expectEqual(MixerMode.compact, defaultMixerMode(1040));
    try testing.expectEqual(MixerMode.compact, defaultMixerMode(1100));
    try testing.expectEqual(MixerMode.full, defaultMixerMode(1101));
    try testing.expectEqual(MixerMode.full, defaultMixerMode(1440));
}

test "MixerMode: hidden or shown, slim or not, name the mode" {
    try testing.expectEqual(MixerMode.hidden, modeOf(false, true));
    try testing.expectEqual(MixerMode.hidden, modeOf(false, false));
    try testing.expectEqual(MixerMode.compact, modeOf(true, true));
    try testing.expectEqual(MixerMode.full, modeOf(true, false));
}

test "planBody: hidden gives the whole body to the arrangement" {
    const plan = planBody(800.0, .hidden, 8);
    try testing.expectEqual(MixerMode.hidden, plan.mode);
    try testing.expectEqual(@as(f32, 0.0), plan.mixer_height);
    try testing.expectEqual(@as(f32, 800.0), plan.arrangement_height);
}

test "planBody: a tall window keeps the full mixer, a short one falls back to the compact dock" {
    const tall = planBody(1208.0, .full, 8);
    try testing.expectEqual(MixerMode.full, tall.mode);
    try testing.expectEqual(full_mixer_height, tall.mixer_height);
    const short = planBody(468.0, .full, 8);
    try testing.expectEqual(MixerMode.compact, short.mode);
    try testing.expectEqual(compact_dock_height, short.mixer_height);
    const at_1040 = planBody(808.0, .full, 8);
    try testing.expectEqual(MixerMode.full, at_1040.mode);
}

test "planBody: the arrangement minimum is 1.75 lanes or 40 percent of the body, whichever is larger" {
    try testing.expectEqual(@as(f32, 1.75 * lane_height + arrangement_chrome), arrangementMin(500.0, 8));
    try testing.expectEqual(@as(f32, 0.40 * 2000.0), arrangementMin(2000.0, 8));
    // a session with one track needs one lane
    try testing.expectEqual(@as(f32, 1.0 * lane_height + arrangement_chrome), arrangementMin(400.0, 1));
}

test "planBody: sweeping window sizes 760..2560 x 600..1440, the arrangement minimum is always respected" {
    var height: f32 = 600.0;
    while (height <= 1440.0) : (height += 20.0) {
        const body = bodyHeight(height);
        var tracks: usize = 1;
        while (tracks <= 8) : (tracks += 1) {
            for ([_]MixerMode{ .hidden, .compact, .full }) |wanted| {
                const plan = planBody(body, wanted, tracks);
                const want_min = arrangementMin(body, tracks);
                try testing.expect(plan.mixer_height >= 0.0);
                try testing.expect(plan.arrangement_height >= 0.0);
                try testing.expect(plan.arrangement_height + plan.mixer_height <= body + 0.001);
                switch (plan.mode) {
                    // the full mixer is only kept while the arrangement still has its minimum
                    .full => try testing.expect(plan.arrangement_height >= want_min),
                    // the compact dock is one slim strip: the arrangement has everything else, or its minimum
                    .compact => try testing.expect(plan.arrangement_height >= @min(want_min, body - body_gap - compact_dock_height) - 0.001),
                    .hidden => try testing.expectEqual(body, plan.arrangement_height),
                }
                // a wanted hidden mixer stays hidden, a wanted compact one never becomes full
                if (wanted == .hidden) try testing.expectEqual(MixerMode.hidden, plan.mode);
                if (wanted == .compact) try testing.expectEqual(MixerMode.compact, plan.mode);
            }
        }
    }
}

test "bodyHeight: the window less the header, transport and status rows" {
    try testing.expectEqual(@as(f32, 700.0 - body_reserved), bodyHeight(700.0));
    try testing.expectEqual(@as(f32, 0.0), bodyHeight(100.0));
}

test "compactDockShowsMaster: the master leaves the compact dock below 1000 px so the track controls are not clipped" {
    try testing.expect(!compactDockShowsMaster(760.0));
    try testing.expect(!compactDockShowsMaster(999.0));
    try testing.expect(compactDockShowsMaster(1000.0));
    try testing.expect(compactDockShowsMaster(2560.0));
}

test "applySlim: compact asks for the dock, full for the strips, the rest leave it" {
    try testing.expect(applySlim(.compact, false));
    try testing.expect(!applySlim(.full, true));
    for ([_]ViewCommand{ .mixer, .arrange, .toggle }) |c| {
        try testing.expect(applySlim(c, true));
        try testing.expect(!applySlim(c, false));
    }
}

test "chipWidth: the text plus the padding on both sides, far less than a transport button" {
    try testing.expectEqual(@as(f32, 56.0 + 16.0), chipWidth(56.0));
    try testing.expect(chip_text_size < 13.0);
    try testing.expect(chipWidth(60.0) < 100.0);
}

test "U17 planBody: Full is reachable at common window heights (900 and 920 px, eight tracks), and a short window still falls back" {
    for ([_]f32{ 900.0, 920.0, 1020.0, 1080.0 }) |height| {
        const plan = planBody(bodyHeight(height), .full, 8);
        try testing.expectEqual(MixerMode.full, plan.mode);
        try testing.expect(plan.arrangement_height >= arrangementMin(bodyHeight(height), 8));
    }
    try testing.expectEqual(MixerMode.compact, planBody(bodyHeight(860.0), .full, 8).mode);
    try testing.expectEqual(MixerMode.compact, planBody(bodyHeight(700.0), .full, 8).mode);
}
