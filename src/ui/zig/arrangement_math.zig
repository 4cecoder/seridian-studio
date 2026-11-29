//! What the arrangement draws that needs no widgets: whether the "no clips" hint shows, and the mini piano roll
//! drawn inside a MIDI clip (min-pitch..max-pitch from top to bottom, fractions of the clip). Pure logic.

const std = @import("std");
const testing = std.testing;

/// One note of a clip, in beats and MIDI pitch.
pub const Note = struct {
    start: f64,
    length: f64,
    pitch: u8,
};

/// One note of the preview, as fractions of the clip body: x from the left, y from the top. The layout is the one
/// of Raven's RTimelineNote (x0, y0, x1, y1), so the array can be handed over as it is.
pub const PreviewNote = extern struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
};

/// Preview notes drawn for one clip at most; a clip with more notes is thinned evenly.
pub const max_preview_notes = 512;

/// Rows of the mini piano roll at least, so a clip of one pitch is a thin band in the middle, not a fat bar.
pub const min_rows = 8;

/// The "No clips in this session yet" hint shows only when nothing at all is on the timeline: audio clips and the
/// MIDI clips drawn from notes both count.
pub fn hintVisible(audio_clips: usize, midi_clips: usize) bool {
    return audio_clips == 0 and midi_clips == 0;
}

/// The span in beats and the pitch range of a set of notes, collected one note at a time, so a caller that reads
/// notes from somewhere else needs no copy of them. `rect` then places any one of those notes.
pub const Extent = struct {
    first: f64 = 0.0,
    last: f64 = 0.0,
    low: u8 = 0,
    high: u8 = 0,
    count: usize = 0,

    pub fn add(self: *Extent, n: Note) void {
        if (self.count == 0) {
            self.* = .{ .first = n.start, .last = n.start + n.length, .low = n.pitch, .high = n.pitch, .count = 1 };
            return;
        }
        self.first = @min(self.first, n.start);
        self.last = @max(self.last, n.start + n.length);
        self.low = @min(self.low, n.pitch);
        self.high = @max(self.high, n.pitch);
        self.count += 1;
    }

    /// The preview rectangle of `n`, which must be one of the notes added. Fractions of the clip body.
    pub fn rect(self: Extent, n: Note) PreviewNote {
        const span = self.last - self.first;
        var x0: f32 = 0.0;
        var x1: f32 = 1.0;
        if (span > 0.0) {
            x0 = @floatCast(@min(@max((n.start - self.first) / span, 0.0), 1.0));
            x1 = @floatCast(@min(@max((n.start + n.length - self.first) / span, 0.0), 1.0));
            x1 = @max(x1, x0);
        }
        const used: usize = @as(usize, self.high - self.low) + 1;
        const rows: usize = @max(used, min_rows);
        const top_pad = (rows - used) / 2;
        const row: f32 = @floatFromInt(@as(usize, self.high -| n.pitch) + top_pad);
        const rows_f: f32 = @floatFromInt(rows);
        return .{ .x0 = x0, .y0 = row / rows_f, .x1 = x1, .y1 = (row + 1.0) / rows_f };
    }
};

/// Which of `count` notes the `slot`-th of `room` preview slots shows when there are more notes than room: evenly
/// spread, the first note always slot 0. Needs `room` of 1 or more and `slot` below `room`.
pub fn thinnedIndex(slot: usize, count: usize, room: usize) usize {
    return slot * count / room;
}

/// Fills `out` with the mini piano roll of `notes` and returns how many entries it wrote. The span runs from the
/// first note start to the last note end and the rows from the highest to the lowest pitch (at least `min_rows`
/// rows, the used ones centred). With more notes than room the notes are thinned evenly, the span and the pitch
/// range still taken from all of them.
pub fn previewNotes(notes: []const Note, out: []PreviewNote) usize {
    if (notes.len == 0 or out.len == 0) return 0;
    var extent = Extent{};
    for (notes) |n| extent.add(n);
    const count = @min(notes.len, out.len);
    for (out[0..count], 0..) |*p, slot| p.* = extent.rect(notes[thinnedIndex(slot, notes.len, count)]);
    return count;
}

test "Extent: adding notes one by one gives the same rects as previewNotes, and thinning picks evenly" {
    const notes = [_]Note{
        .{ .start = 4, .length = 1, .pitch = 60 },
        .{ .start = 6, .length = 2, .pitch = 72 },
        .{ .start = 5, .length = 1, .pitch = 66 },
    };
    var extent = Extent{};
    for (notes) |n| extent.add(n);
    try testing.expectEqual(@as(usize, 3), extent.count);
    var out: [3]PreviewNote = undefined;
    try testing.expectEqual(@as(usize, 3), previewNotes(&notes, &out));
    for (notes, out) |n, expected| {
        const got = extent.rect(n);
        try testing.expectEqual(expected, got);
    }
    try testing.expectEqual(@as(usize, 0), thinnedIndex(0, 10, 5));
    try testing.expectEqual(@as(usize, 2), thinnedIndex(1, 10, 5));
    try testing.expectEqual(@as(usize, 8), thinnedIndex(4, 10, 5));
    try testing.expectEqual(@as(usize, 3), thinnedIndex(3, 4, 4));
}

test "hintVisible: shown only when there is neither an audio clip nor a MIDI clip" {
    try testing.expect(hintVisible(0, 0));
    try testing.expect(!hintVisible(1, 0));
    try testing.expect(!hintVisible(0, 1));
    try testing.expect(!hintVisible(3, 2));
}

test "previewNotes: a session with notes gets one rect per note across the span" {
    const notes = [_]Note{
        .{ .start = 4, .length = 1, .pitch = 60 },
        .{ .start = 6, .length = 2, .pitch = 72 },
    };
    var out: [8]PreviewNote = undefined;
    const n = previewNotes(&notes, &out);
    try testing.expectEqual(@as(usize, 2), n);
    // span 4..8 beats
    try testing.expectApproxEqAbs(@as(f32, 0.0), out[0].x0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.25), out[0].x1, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.5), out[1].x0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1.0), out[1].x1, 1e-6);
    // 13 rows (60..72): the high note is the top row, the low note the bottom row
    try testing.expectApproxEqAbs(@as(f32, 0.0), out[1].y0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1.0 / 13.0), out[1].y1, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 12.0 / 13.0), out[0].y0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1.0), out[0].y1, 1e-6);
}

test "previewNotes: one pitch is a thin band in the middle" {
    const notes = [_]Note{.{ .start = 0, .length = 1, .pitch = 64 }};
    var out: [2]PreviewNote = undefined;
    try testing.expectEqual(@as(usize, 1), previewNotes(&notes, &out));
    try testing.expectApproxEqAbs(@as(f32, 3.0 / 8.0), out[0].y0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 4.0 / 8.0), out[0].y1, 1e-6);
}

test "previewNotes: a narrow range is centred in at least min_rows rows" {
    const notes = [_]Note{
        .{ .start = 0, .length = 1, .pitch = 60 },
        .{ .start = 1, .length = 1, .pitch = 62 },
    };
    var out: [2]PreviewNote = undefined;
    try testing.expectEqual(@as(usize, 2), previewNotes(&notes, &out));
    // 3 rows used of 8: 2 empty rows above (floor of 5/2), pitch 62 is row 2, pitch 60 row 4
    try testing.expectApproxEqAbs(@as(f32, 2.0 / 8.0), out[1].y0, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 4.0 / 8.0), out[0].y0, 1e-6);
}

test "previewNotes: no notes, a full output buffer of zero size, and zero-length spans" {
    var out: [4]PreviewNote = undefined;
    try testing.expectEqual(@as(usize, 0), previewNotes(&.{}, &out));
    const one = [_]Note{.{ .start = 3, .length = 0, .pitch = 60 }};
    try testing.expectEqual(@as(usize, 1), previewNotes(&one, &out));
    try testing.expect(std.math.isFinite(out[0].x0) and std.math.isFinite(out[0].x1));
    try testing.expect(out[0].x1 > out[0].x0 and out[0].x1 <= 1.0);
    try testing.expectEqual(@as(usize, 0), previewNotes(&one, out[0..0]));
}

test "previewNotes: more notes than room are thinned evenly, first and span kept" {
    var notes: [1000]Note = undefined;
    for (&notes, 0..) |*n, i| n.* = .{ .start = @floatFromInt(i), .length = 1, .pitch = @intCast(40 + i % 40) };
    var out: [max_preview_notes]PreviewNote = undefined;
    const n = previewNotes(&notes, &out);
    try testing.expectEqual(@as(usize, max_preview_notes), n);
    try testing.expectApproxEqAbs(@as(f32, 0.0), out[0].x0, 1e-6);
    for (out[0..n]) |p| {
        try testing.expect(p.x0 >= 0 and p.x1 <= 1.0 and p.y0 >= 0 and p.y1 <= 1.0);
    }
}

/// The shortest arrangement, in seconds: an empty session still has room to work in.
pub const min_arrangement_seconds: f64 = 180.0;

/// The longest arrangement the timeline is given, in seconds (one hour). A far note stays in the session, but the
/// window never asks for more than this.
pub const max_arrangement_seconds: f64 = 3600.0;

/// How long the arrangement is: the end of the last clip or note rounded up to a whole bar, plus one bar, never
/// shorter than `min_arrangement_seconds` and never longer than `max_arrangement_seconds`. An unusable end or bar
/// length (not finite, not positive) counts as no content.
pub fn arrangementSeconds(content_end_seconds: f64, bar_seconds: f64) f64 {
    const end = if (std.math.isFinite(content_end_seconds) and content_end_seconds > 0.0) content_end_seconds else 0.0;
    const wanted = if (std.math.isFinite(bar_seconds) and bar_seconds > 0.0)
        (@ceil(end / bar_seconds) + 1.0) * bar_seconds
    else
        end;
    return @min(@max(wanted, min_arrangement_seconds), max_arrangement_seconds);
}

test "arrangementSeconds: an empty or short session keeps the 180 s floor" {
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(0.0, 2.0));
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(100.0, 2.0));
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(std.math.nan(f64), 2.0));
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(-5.0, 2.0));
}

test "arrangementSeconds: the 88-bar demo at 60 bpm (352 s) is reachable" {
    // 4/4 at 60 bpm: a bar is 4 s; 88 bars end at 352 s, which is a whole bar, so one more bar: 356 s.
    try testing.expectEqual(@as(f64, 356.0), arrangementSeconds(352.0, 4.0));
    // an end inside a bar rounds up to the bar's end, then one more bar
    try testing.expectEqual(@as(f64, 364.0), arrangementSeconds(357.5, 4.0));
}

test "arrangementSeconds: slow tempos and long songs follow the music, the cap is one hour" {
    try testing.expectEqual(@as(f64, 608.0), arrangementSeconds(600.5, 4.0)); // 600.5 s rounds up to 604, plus a bar is 608
    try testing.expectEqual(max_arrangement_seconds, arrangementSeconds(1.0e6 * 0.5, 2.0));
    try testing.expectEqual(max_arrangement_seconds, arrangementSeconds(3599.0, 2.0));
}

test "arrangementSeconds: a bad bar length does not break the floor or the cap" {
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(50.0, 0.0));
    try testing.expectEqual(@as(f64, 180.0), arrangementSeconds(50.0, std.math.inf(f64)));
    try testing.expectEqual(max_arrangement_seconds, arrangementSeconds(5000.0, 0.0));
}

/// Where a MIDI clip sits on the timeline, in seconds.
pub const Span = struct {
    start: f64,
    length: f64,
};

/// The shortest MIDI clip drawn, in seconds, so a clip of one tiny note is still a block you can see.
pub const min_clip_seconds: f64 = 0.05;

/// The span of the notes in `extent` at `bpm`, from the same walk that built the extent (the old code read every note
/// once for the span and again for the preview, B38). Null when there are no notes or the tempo is unusable.
pub fn spanSeconds(extent: Extent, bpm: f64) ?Span {
    if (extent.count == 0 or !(std.math.isFinite(bpm) and bpm > 0.0)) return null;
    const seconds_per_beat = 60.0 / bpm;
    return .{
        .start = extent.first * seconds_per_beat,
        .length = @max((extent.last - extent.first) * seconds_per_beat, min_clip_seconds),
    };
}

/// True when the preview of the MIDI clip of `block_track` must be rebuilt after an edit of `dirty_track`; a null
/// `dirty_track` means anything may have changed (open, tempo), so every clip is rebuilt.
pub fn rebuildsBlock(block_track: c_int, dirty_track: ?c_int) bool {
    const dirty = dirty_track orelse return true;
    return block_track == dirty;
}

test "spanSeconds: beats become seconds at the tempo, the clip is never thinner than min_clip_seconds" {
    var e = Extent{};
    e.add(.{ .start = 2.0, .length = 1.0, .pitch = 60 });
    e.add(.{ .start = 6.0, .length = 2.0, .pitch = 64 });
    const span = spanSeconds(e, 120.0).?;
    try testing.expectApproxEqAbs(@as(f64, 1.0), span.start, 1e-9); // beat 2 at 120 bpm
    try testing.expectApproxEqAbs(@as(f64, 3.0), span.length, 1e-9); // beats 2 to 8
    var tiny = Extent{};
    tiny.add(.{ .start = 0.0, .length = 0.001, .pitch = 60 });
    try testing.expectEqual(min_clip_seconds, spanSeconds(tiny, 120.0).?.length);
}

test "spanSeconds: no notes or an unusable tempo give no span" {
    try testing.expect(spanSeconds(Extent{}, 120.0) == null);
    var e = Extent{};
    e.add(.{ .start = 0.0, .length = 1.0, .pitch = 60 });
    try testing.expect(spanSeconds(e, 0.0) == null);
    try testing.expect(spanSeconds(e, std.math.nan(f64)) == null);
}

test "rebuildsBlock: an edit rebuilds the clip of its track only, an unknown change rebuilds all" {
    var rebuilt: usize = 0;
    var track: c_int = 0;
    while (track < 8) : (track += 1) {
        if (rebuildsBlock(track, 5)) rebuilt += 1;
    }
    try testing.expectEqual(@as(usize, 1), rebuilt);
    try testing.expect(rebuildsBlock(5, 5));
    try testing.expect(!rebuildsBlock(4, 5));
    rebuilt = 0;
    track = 0;
    while (track < 8) : (track += 1) {
        if (rebuildsBlock(track, null)) rebuilt += 1;
    }
    try testing.expectEqual(@as(usize, 8), rebuilt);
}

/// The seconds from the first clip start to the last clip end (audio clips and MIDI clips alike).
pub const Range = struct { start: f64, end: f64 };

/// The part of the arrangement on screen, in seconds.
pub const View = struct { start: f64, end: f64 };

/// What Fit and the view on open show when the session has no content: the first 24 s.
pub const empty_view_seconds: f64 = 24.0;
/// The margin Fit leaves on each side of the content, in bars.
pub const fit_margin_bars: f64 = 0.25;
/// Fit never zooms in closer than this many bars (a one-bar clip would otherwise fill the window).
pub const fit_min_bars: f64 = 4.0;
/// Opening a session shows at most this many bars from the first clip; a longer song scrolls.
pub const open_max_bars: f64 = 32.0;

/// Fit: the view from the first clip start to the last clip end, a margin of `fit_margin_bars` on each side, at least
/// `fit_min_bars` wide, inside `0 .. duration`. No content (null) or an unusable bar length shows the first
/// `empty_view_seconds` (never past `duration`).
pub fn fitView(content: ?Range, bar_seconds: f64, duration: f64) View {
    const empty: View = .{ .start = 0.0, .end = @min(empty_view_seconds, duration) };
    const range = content orelse return empty;
    if (!(std.math.isFinite(bar_seconds) and bar_seconds > 0.0)) return empty;
    if (!(std.math.isFinite(range.start) and std.math.isFinite(range.end) and std.math.isFinite(duration))) return empty;
    const margin = fit_margin_bars * bar_seconds;
    const min_width = fit_min_bars * bar_seconds;
    const start = @max(range.start - margin, 0.0);
    const width = @max(range.end + margin - start, min_width);
    if (width >= duration) return .{ .start = 0.0, .end = duration };
    // Past the end of the arrangement the view moves back, so the content stays inside it.
    const moved = @min(start, duration - width);
    return .{ .start = moved, .end = moved + width };
}

/// The view a session opens with: `fitView`, but at most `open_max_bars` wide from its start.
pub fn openView(content: ?Range, bar_seconds: f64, duration: f64) View {
    const fit = fitView(content, bar_seconds, duration);
    const widest = open_max_bars * bar_seconds;
    if (content == null or !(widest > 0.0) or fit.end - fit.start <= widest) return fit;
    return .{ .start = fit.start, .end = fit.start + widest };
}

test "U16 fitView: spans first clip start to last clip end plus a margin, not zoomed in on the first bars" {
    // 2 s bars, content bar 1 to bar 28 (0 .. 54 s) of a 180 s arrangement
    const v = fitView(.{ .start = 0.0, .end = 54.0 }, 2.0, 180.0);
    try testing.expectEqual(@as(f64, 0.0), v.start);
    try testing.expectApproxEqAbs(@as(f64, 54.5), v.end, 1e-9);
    // content that starts at bar 9 (16 s): the view starts just before it
    const w = fitView(.{ .start = 16.0, .end = 30.0 }, 2.0, 180.0);
    try testing.expectApproxEqAbs(@as(f64, 15.5), w.start, 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 30.5), w.end, 1e-9);
}

test "U16 fitView: a tiny clip keeps the minimum width, the end stays inside the arrangement" {
    const v = fitView(.{ .start = 0.0, .end = 1.0 }, 2.0, 180.0);
    try testing.expectApproxEqAbs(@as(f64, 8.0), v.end - v.start, 1e-9);
    const edge = fitView(.{ .start = 176.0, .end = 179.0 }, 2.0, 180.0);
    try testing.expect(edge.end <= 180.0);
    try testing.expectApproxEqAbs(@as(f64, 8.0), edge.end - edge.start, 1e-9);
    try testing.expect(edge.start <= 176.0);
}

test "U16 fitView: no content, or a bad bar length, shows the first 24 s inside the arrangement" {
    const none = fitView(null, 2.0, 180.0);
    try testing.expectEqual(@as(f64, 0.0), none.start);
    try testing.expectEqual(empty_view_seconds, none.end);
    const bad = fitView(.{ .start = 0.0, .end = 10.0 }, 0.0, 180.0);
    try testing.expectEqual(empty_view_seconds, bad.end);
    const short = fitView(null, 2.0, 10.0);
    try testing.expectEqual(@as(f64, 10.0), short.end);
}

test "U16 openView: content wider than 32 bars shows 32 bars from the first clip, shorter content is fitted" {
    // 88 bars of song, clips from bar 1 to bar 60 (0 .. 118 s)
    const long = openView(.{ .start = 0.0, .end = 118.0 }, 2.0, 180.0);
    try testing.expectEqual(@as(f64, 0.0), long.start);
    try testing.expectApproxEqAbs(@as(f64, 64.0), long.end - long.start, 1e-9);
    const short = openView(.{ .start = 0.0, .end = 20.0 }, 2.0, 180.0);
    try testing.expectApproxEqAbs(@as(f64, 20.5), short.end, 1e-9);
}

/// What the Session tab of the right panel shows at its top (U25).
pub const RightCard = enum {
    /// The selected clip: name, track, start, length, notes.
    clip_info,
    /// "Build your session": only while nothing is selected and the session has no clips and no notes.
    quick_start,
    /// Neither: a session that has content and nothing selected.
    none,
};

/// A selected clip always shows its info. The quick start card is for an empty session only, so it never says
/// "Open a saved session" over a loaded one.
pub fn rightCard(clip_selected: bool, session_is_empty: bool) RightCard {
    if (clip_selected) return .clip_info;
    return if (session_is_empty) .quick_start else .none;
}

/// The bar (1 based, fractional) a clip starting at `start_seconds` starts in; 1.0 for an unusable bar length.
pub fn startBar(start_seconds: f64, bar_seconds: f64) f64 {
    if (!(std.math.isFinite(start_seconds) and std.math.isFinite(bar_seconds) and bar_seconds > 0.0)) return 1.0;
    return @max(start_seconds, 0.0) / bar_seconds + 1.0;
}

test "U25 rightCard: clip info whenever a clip is selected, the quick start only for an empty session" {
    try testing.expectEqual(RightCard.clip_info, rightCard(true, false));
    try testing.expectEqual(RightCard.clip_info, rightCard(true, true));
    try testing.expectEqual(RightCard.quick_start, rightCard(false, true));
    try testing.expectEqual(RightCard.none, rightCard(false, false));
}

test "U25 startBar: bar 1 is the start, bar 9 is 16 s at 120 bpm, a bad bar length gives bar 1" {
    try testing.expectEqual(@as(f64, 1.0), startBar(0.0, 2.0));
    try testing.expectEqual(@as(f64, 9.0), startBar(16.0, 2.0));
    try testing.expectEqual(@as(f64, 9.5), startBar(17.0, 2.0));
    try testing.expectEqual(@as(f64, 1.0), startBar(16.0, 0.0));
    try testing.expectEqual(@as(f64, 1.0), startBar(std.math.nan(f64), 2.0));
}
