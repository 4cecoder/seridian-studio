//! Which items of a row (the header, the transport) stay, shrink to a short form, or move into a "More" menu so
//! that nothing is clipped at the right edge of the window (QA U14). Pure logic: no allocation, no globals, no UI
//! dependencies; the widths come from the caller (measured text), the decision is made here.

const std = @import("std");
const testing = std.testing;

/// Most items one row can hold.
pub const max_items = 16;

/// One item of a row, in the order it appears.
pub const Item = struct {
    /// Width in its normal form.
    full: f32,
    /// Width in its short form (an icon instead of icon and text); equal to `full` when there is no short form.
    compact: f32,
    /// The larger the number the earlier the item shrinks to its short form, and the earlier it moves to the menu.
    shed: u8,
    /// False for what must always be on the row (it may still shrink): the brand, Save, the clock, Play.
    leaves: bool = true,
};

/// What an item shows.
pub const Form = enum { full, compact, overflow };

/// The result of `plan`.
pub const Plan = struct {
    forms: [max_items]Form = @splat(.full),
    /// How many items are in the menu (the menu button takes room when this is not 0).
    overflowed: usize = 0,
    /// False when even the items that never leave do not fit `available`.
    fits: bool = true,
};

/// The width the row needs with the given forms: the visible items, `gap` between neighbours, `extra` for what is
/// not an item (separators, the gaps round a spacer), and `more_width` plus a gap for the menu button when any item
/// is in the menu.
pub fn usedWidth(items: []const Item, forms: []const Form, gap: f32, extra: f32, more_width: f32) f32 {
    var total: f32 = extra;
    var visible: usize = 0;
    var any_overflow = false;
    for (items, 0..) |item, i| {
        switch (forms[i]) {
            .full => {
                total += item.full;
                visible += 1;
            },
            .compact => {
                total += item.compact;
                visible += 1;
            },
            .overflow => any_overflow = true,
        }
    }
    if (any_overflow) visible += 1;
    if (any_overflow) total += more_width;
    if (visible > 1) total += gap * @as(f32, @floatFromInt(visible - 1));
    return total;
}

/// Decides the form of every item so the row fits `available`. One step at a time the item with the highest `shed`
/// that can still give way does: full becomes compact (when it has a short form), then it moves into the menu (when
/// it may leave). Items of low `shed` keep their text and place while the others give way first.
pub fn plan(items: []const Item, available: f32, gap: f32, extra: f32, more_width: f32) Plan {
    var result: Plan = .{};
    const count = @min(items.len, max_items);
    const items_in_play = items[0..count];
    var used = usedWidth(items_in_play, result.forms[0..count], gap, extra, more_width);
    while (used > available) {
        const next = pickShed(items_in_play, result.forms[0..count]) orelse break;
        const stepped = advance(items_in_play[next], result.forms[next]) orelse break;
        result.forms[next] = stepped;
        if (stepped == .overflow) result.overflowed += 1;
        used = usedWidth(items_in_play, result.forms[0..count], gap, extra, more_width);
    }
    result.fits = used <= available;
    return result;
}

/// The next form of an item that has to give way, or null when it cannot.
fn advance(item: Item, form: Form) ?Form {
    return switch (form) {
        .full => if (item.compact < item.full) .compact else if (item.leaves) .overflow else null,
        .compact => if (item.leaves) .overflow else null,
        .overflow => null,
    };
}

/// The index of the item with the highest `shed` that can still give way (the first one on a tie), or null.
fn pickShed(items: []const Item, forms: []const Form) ?usize {
    var best: ?usize = null;
    for (items, 0..) |item, i| {
        if (advance(item, forms[i]) == null) continue;
        if (best == null or item.shed > items[best.?].shed) best = i;
    }
    return best;
}

fn expectPlan(items: []const Item, available: f32, want: []const Form, want_fits: bool) !void {
    const got = plan(items, available, 10.0, 0.0, 50.0);
    try testing.expectEqualSlices(Form, want, got.forms[0..items.len]);
    try testing.expectEqual(want_fits, got.fits);
}

test "plan: everything stays when it fits" {
    const items = [_]Item{ .{ .full = 100, .compact = 40, .shed = 1 }, .{ .full = 100, .compact = 100, .shed = 2 } };
    try expectPlan(&items, 210.0, &.{ .full, .full }, true);
}

test "plan: an item with a short form shrinks before it leaves, the highest shed first" {
    const items = [_]Item{
        .{ .full = 100, .compact = 40, .shed = 2 },
        .{ .full = 100, .compact = 40, .shed = 1 },
    };
    // 210 does not fit 150; the shrink of the shed 2 item saves 60
    try expectPlan(&items, 150.0, &.{ .compact, .full }, true);
}

test "plan: when shrinking is not enough, items move to the menu, the highest shed first" {
    const items = [_]Item{
        .{ .full = 100, .compact = 100, .shed = 3 },
        .{ .full = 100, .compact = 100, .shed = 1 },
        .{ .full = 100, .compact = 100, .shed = 0, .leaves = false },
        .{ .full = 100, .compact = 100, .shed = 2 },
    };
    // all: 430. Menu for shed 3: 100+100+100 + 3 gaps(30) + 50 = 380
    try expectPlan(&items, 380.0, &.{ .overflow, .full, .full, .full }, true);
    // then shed 2 too: 100+100 + 2 gaps(20) + 50 = 270
    try expectPlan(&items, 270.0, &.{ .overflow, .full, .full, .overflow }, true);
    try expectPlan(&items, 100.0, &.{ .overflow, .overflow, .full, .overflow }, false);
}

test "plan: a shrunk item leaves when shrinking is not enough" {
    const items = [_]Item{
        .{ .full = 100, .compact = 50, .shed = 5 },
        .{ .full = 100, .compact = 100, .shed = 4 },
        .{ .full = 100, .compact = 100, .shed = 0, .leaves = false },
    };
    try expectPlan(&items, 270.0, &.{ .compact, .full, .full }, true);
    try expectPlan(&items, 200.0, &.{ .overflow, .overflow, .full }, true);
}

test "plan: the lowest priority item is gone before a higher one shrinks" {
    const items = [_]Item{
        .{ .full = 100, .compact = 40, .shed = 9 },
        .{ .full = 100, .compact = 40, .shed = 1 },
    };
    try expectPlan(&items, 140.0, &.{ .overflow, .compact }, true);
}

test "plan: a row that fits nothing reports it" {
    const items = [_]Item{ .{ .full = 300, .compact = 300, .shed = 0, .leaves = false }, .{ .full = 100, .compact = 100, .shed = 1 } };
    try expectPlan(&items, 200.0, &.{ .full, .overflow }, false);
}

test "usedWidth: gaps between visible items, the menu button counts as one" {
    const items = [_]Item{ .{ .full = 100, .compact = 40, .shed = 1 }, .{ .full = 60, .compact = 60, .shed = 2 } };
    try testing.expectEqual(@as(f32, 170.0), usedWidth(&items, &.{ .full, .full }, 10.0, 0.0, 50.0));
    try testing.expectEqual(@as(f32, 110.0), usedWidth(&items, &.{ .compact, .full }, 10.0, 0.0, 50.0));
    try testing.expectEqual(@as(f32, 160.0), usedWidth(&items, &.{ .full, .overflow }, 10.0, 0.0, 50.0));
    try testing.expectEqual(@as(f32, 175.0), usedWidth(&items, &.{ .full, .full }, 10.0, 5.0, 50.0));
}

/// Upper bounds of the real item widths (measured text in the app), in the order the app builds the rows. Used by the
/// sweep tests below; the app measures the real widths.
const header_nominal = [_]Item{
    .{ .full = 140, .compact = 140, .shed = 0, .leaves = false }, // brand
    .{ .full = 160, .compact = 160, .shed = 7 }, // session name
    .{ .full = 330, .compact = 330, .shed = 9 }, // MIDI input text
    .{ .full = 52, .compact = 52, .shed = 2 }, // New
    .{ .full = 112, .compact = 112, .shed = 3 }, // Open session
    .{ .full = 58, .compact = 58, .shed = 0, .leaves = false }, // Save
    .{ .full = 80, .compact = 80, .shed = 5 }, // Save As
    .{ .full = 100, .compact = 100, .shed = 6 }, // Export WAV
    .{ .full = 78, .compact = 78, .shed = 4 }, // Settings
    .{ .full = 190, .compact = 190, .shed = 8 }, // system check
};
const header_gap: f32 = 18.0;
const header_extra: f32 = 20.0; // the divider
const header_more: f32 = 70.0;
/// Window width minus the window padding (14 + 14) and the panel padding (12 + 12).
fn headerAvailable(window_width: f32) f32 {
    return window_width - 28.0 - 24.0;
}

const transport_nominal = [_]Item{
    .{ .full = 104, .compact = 44, .shed = 4, .leaves = false }, // Play
    .{ .full = 104, .compact = 44, .shed = 3, .leaves = false }, // Stop
    .{ .full = 44, .compact = 44, .shed = 0, .leaves = false }, // Record
    .{ .full = 104, .compact = 44, .shed = 6 }, // Split
    .{ .full = 72, .compact = 44, .shed = 8 }, // Loop
    .{ .full = 72, .compact = 44, .shed = 7 }, // Metronome
    .{ .full = 72, .compact = 44, .shed = 9 }, // Count-in
    .{ .full = 220, .compact = 160, .shed = 1, .leaves = false }, // clock and Bar/Beat
    .{ .full = 250, .compact = 130, .shed = 2, .leaves = false }, // tempo
    .{ .full = 110, .compact = 110, .shed = 10 }, // engine state
};
const transport_gap: f32 = 12.0;
const transport_extra: f32 = 12.0; // the spacer before the engine state
const transport_more: f32 = 70.0;
fn transportAvailable(window_width: f32) f32 {
    return window_width - 28.0 - 20.0;
}

test "U14: the header never needs more than the window, 760 to 2560 wide" {
    var width: f32 = 760.0;
    while (width <= 2560.0) : (width += 1.0) {
        const p = plan(&header_nominal, headerAvailable(width), header_gap, header_extra, header_more);
        try testing.expect(p.fits);
        const used = usedWidth(&header_nominal, p.forms[0..header_nominal.len], header_gap, header_extra, header_more);
        try testing.expect(used <= headerAvailable(width));
    }
}

test "U14: the transport never needs more than the window, 760 to 2560 wide" {
    var width: f32 = 760.0;
    while (width <= 2560.0) : (width += 1.0) {
        const p = plan(&transport_nominal, transportAvailable(width), transport_gap, transport_extra, transport_more);
        try testing.expect(p.fits);
        const used = usedWidth(&transport_nominal, p.forms[0..transport_nominal.len], transport_gap, transport_extra, transport_more);
        try testing.expect(used <= transportAvailable(width));
    }
}

test "U14: a wider window never hides more than a narrower one" {
    var last_header: usize = std.math.maxInt(usize);
    var last_transport: usize = std.math.maxInt(usize);
    var width: f32 = 760.0;
    while (width <= 2560.0) : (width += 1.0) {
        const h = plan(&header_nominal, headerAvailable(width), header_gap, header_extra, header_more);
        const t = plan(&transport_nominal, transportAvailable(width), transport_gap, transport_extra, transport_more);
        try testing.expect(h.overflowed <= last_header);
        try testing.expect(t.overflowed <= last_transport);
        last_header = h.overflowed;
        last_transport = t.overflowed;
    }
}

test "U14: a wide window shows everything, the default 942 does not clip the header" {
    const wide = plan(&header_nominal, headerAvailable(1920.0), header_gap, header_extra, header_more);
    try testing.expectEqual(@as(usize, 0), wide.overflowed);
    const wide_transport = plan(&transport_nominal, transportAvailable(1920.0), transport_gap, transport_extra, transport_more);
    try testing.expectEqual(@as(usize, 0), wide_transport.overflowed);
    const narrow = plan(&header_nominal, headerAvailable(942.0), header_gap, header_extra, header_more);
    try testing.expect(narrow.overflowed > 0);
    try testing.expect(narrow.fits);
}

test "U14: Save and the brand are on the header at every width, Play and Stop on the transport" {
    var width: f32 = 760.0;
    while (width <= 2560.0) : (width += 20.0) {
        const h = plan(&header_nominal, headerAvailable(width), header_gap, header_extra, header_more);
        try testing.expect(h.forms[0] != .overflow);
        try testing.expect(h.forms[5] != .overflow);
        const t = plan(&transport_nominal, transportAvailable(width), transport_gap, transport_extra, transport_more);
        try testing.expect(t.forms[0] != .overflow);
        try testing.expect(t.forms[1] != .overflow);
    }
}
