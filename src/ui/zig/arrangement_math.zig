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
