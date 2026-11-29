//! The arrangement ruler in bars and beats: which marks to draw at a zoom level, what to write at them, and the
//! bar and beat of a time. One rule for the ruler and the transport's "Bar N · Beat M" readout (ui_math.ui_bar_beat),
//! tested to agree. Pure logic: no allocation, no globals, no UI dependencies.

const std = @import("std");
const testing = std.testing;
const ui_math = @import("ui_math.zig");

/// The tempo and the bar length the ruler counts in. The tempo is in quarter notes per minute; the beat is the note
/// value of the time signature's denominator, as in the transport readout.
pub const Grid = struct {
    bpm: f64,
    beats_per_bar: u32,
    /// The denominator of the time signature: a bar of `beats_per_bar` beats of 1/`beat_unit` notes. A beat is
    /// 4 / beat_unit quarter notes long (an eighth in 6/8), the tempo counts quarter notes.
    beat_unit: u32 = 4,
};

/// The bar and beat of a time, both counted from 1.
pub const BarBeat = struct {
    bar: u32,
    beat: u32,
};

/// A labelled mark of the ruler: the seconds between two of them and how many small marks each is cut into.
pub const Step = struct {
    seconds: f64,
    minor: u32,
};

/// Pixels the ruler wants between two labels, and at least between two small marks (Raven's own numbers).
pub const label_pixels: f64 = 84.0;
pub const minor_pixels: f64 = 5.0;

/// Used when the tempo or the time signature is not usable.
const fallback = Grid{ .bpm = 120.0, .beats_per_bar = 4 };

/// Whole bars the labelled step can span, after one beat, smallest first.
const bar_ladder = [_]u32{ 1, 2, 4, 8, 16, 32, 64, 128, 256, 512 };

/// Tolerance in beats when a time is read back as a bar and beat: a bar start computed in floating point may land
/// a hair below the whole beat.
const beat_epsilon: f64 = 1e-6;

fn usable(grid: Grid) Grid {
    if (std.math.isFinite(grid.bpm) and grid.bpm > 0.0 and grid.beats_per_bar > 0 and validUnit(grid.beat_unit)) return grid;
    return fallback;
}

fn validUnit(unit: u32) bool {
    return unit == 2 or unit == 4 or unit == 8 or unit == 16;
}

fn secondsPerBeat(grid: Grid) f64 {
    return 60.0 / grid.bpm * 4.0 / @as(f64, @floatFromInt(grid.beat_unit));
}

/// Where bar `bar` (counted from 1) starts, in seconds.
pub fn barStartSeconds(grid: Grid, bar: u32) f64 {
    const g = usable(grid);
    const bars_before: f64 = @floatFromInt(bar -| 1);
    return bars_before * @as(f64, @floatFromInt(g.beats_per_bar)) * secondsPerBeat(g);
}

/// The bar and beat that `seconds` falls in (a negative time counts as 0).
pub fn barBeatAt(grid: Grid, seconds: f64) BarBeat {
    const g = usable(grid);
    const clipped = if (seconds > 0.0) @min(seconds, 1e9) else 0.0;
    const whole: u64 = @intFromFloat(@floor(clipped / secondsPerBeat(g) + beat_epsilon));
    const per_bar: u64 = g.beats_per_bar;
    const bar = whole / per_bar + 1;
    return .{
        .bar = @intCast(@min(bar, std.math.maxInt(u32))),
        .beat = @intCast(whole % per_bar + 1),
    };
}

/// The next smaller number of equal parts a step can be cut into, 1 at the end.
fn coarser(minor: u32) u32 {
    if (minor % 2 == 0) return minor / 2;
    if (minor % 3 == 0) return minor / 3;
    return 1;
}

/// The step between labelled marks at `seconds_per_pixel` and how many small marks it is cut into: one beat when
/// there is room for its label, else a whole number of bars (1, 2, 4, 8, ...). Small marks too close to tell
/// apart are dropped.
pub fn rulerStep(grid: Grid, seconds_per_pixel: f64) Step {
    const g = usable(grid);
    const per_pixel = if (std.math.isFinite(seconds_per_pixel) and seconds_per_pixel > 1e-9) seconds_per_pixel else 1e-9;
    const wanted = per_pixel * label_pixels;
    const beat = secondsPerBeat(g);
    var seconds = beat;
    var minor: u32 = 4;
    if (beat < wanted) {
        const bar_seconds = beat * @as(f64, @floatFromInt(g.beats_per_bar));
        seconds = bar_seconds * @as(f64, @floatFromInt(bar_ladder[bar_ladder.len - 1]));
        minor = bar_ladder[bar_ladder.len - 1];
        for (bar_ladder) |bars| {
            if (bar_seconds * @as(f64, @floatFromInt(bars)) >= wanted) {
                seconds = bar_seconds * @as(f64, @floatFromInt(bars));
                minor = if (bars == 1) g.beats_per_bar else bars;
                break;
            }
        }
    }
    while (minor > 1 and seconds / @as(f64, @floatFromInt(minor)) < per_pixel * minor_pixels) minor = coarser(minor);
    return .{ .seconds = seconds, .minor = minor };
}

/// Writes the label of the mark at `seconds` into `buffer` and returns it (cut when it does not fit). `step` is the
/// labelled step of the ruler: a bar or more names the bar ("3"); a smaller step names bar and beat ("3.2", and just
/// "3" on beat 1). Also used for the playhead readout with a tiny step.
pub fn formatLabel(buffer: []u8, grid: Grid, seconds: f64, step: f64) []const u8 {
    const g = usable(grid);
    const at = barBeatAt(g, seconds);
    const bar_seconds = secondsPerBeat(g) * @as(f64, @floatFromInt(g.beats_per_bar));
    var text: [24]u8 = undefined;
    const whole_bars = step >= bar_seconds * (1.0 - 1e-9) or at.beat == 1;
    const written = if (whole_bars)
        std.fmt.bufPrint(&text, "{d}", .{at.bar}) catch return ""
    else
        std.fmt.bufPrint(&text, "{d}.{d}", .{ at.bar, at.beat }) catch return "";
    const used = @min(written.len, buffer.len);
    @memcpy(buffer[0..used], written[0..used]);
    return buffer[0..used];
}

test "barBeatAt agrees with the transport readout (ui_bar_beat) away from the boundaries" {
    const tempos = [_]f64{ 20, 60, 90, 120, 133.5, 174, 300 };
    const numerators = [_]u32{ 1, 2, 3, 4, 5, 6, 7, 12 };
    var seed: u64 = 12345;
    for (tempos) |bpm| {
        for (numerators) |num| {
            const grid = Grid{ .bpm = bpm, .beats_per_bar = num };
            var i: usize = 0;
            while (i < 200) : (i += 1) {
                seed = seed *% 6364136223846793005 +% 1442695040888963407;
                const seconds = @as(f64, @floatFromInt(seed >> 40)) / 16777216.0 * 400.0;
                const spb = 60.0 / bpm;
                // stay clear of a beat boundary: the readout uses a plain floor, the ruler a tolerance
                const into_beat = @mod(seconds, spb) / spb;
                if (into_beat < 0.001 or into_beat > 0.999) continue;
                var bar: c_int = 0;
                var beat: c_int = 0;
                ui_math.ui_bar_beat(seconds, @floatCast(bpm), @intCast(num), 4, &bar, &beat);
                const mine = barBeatAt(grid, seconds);
                try testing.expectEqual(@as(u32, @intCast(bar)), mine.bar);
                try testing.expectEqual(@as(u32, @intCast(beat)), mine.beat);
            }
        }
    }
}

test "barStartSeconds: bar 1 is time 0, bars are beats_per_bar beats apart and follow the tempo" {
    const g120 = Grid{ .bpm = 120, .beats_per_bar = 4 };
    try testing.expectEqual(@as(f64, 0.0), barStartSeconds(g120, 1));
    try testing.expectApproxEqAbs(@as(f64, 2.0), barStartSeconds(g120, 2), 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 6.0), barStartSeconds(g120, 4), 1e-12);
    const g60 = Grid{ .bpm = 60, .beats_per_bar = 4 };
    try testing.expectApproxEqAbs(@as(f64, 4.0), barStartSeconds(g60, 2), 1e-12);
    const g3 = Grid{ .bpm = 90, .beats_per_bar = 3 };
    try testing.expectApproxEqAbs(@as(f64, 2.0), barStartSeconds(g3, 2), 1e-12);
}

test "the bar start is read back as that bar, beat 1, even when float rounding falls just below it" {
    const tempos = [_]f64{ 37, 93.3, 120, 128, 140.7, 173.9 };
    for (tempos) |bpm| {
        for ([_]u32{ 2, 3, 4, 5, 7 }) |num| {
            const grid = Grid{ .bpm = bpm, .beats_per_bar = num };
            var bar: u32 = 1;
            while (bar <= 300) : (bar += 1) {
                const at = barBeatAt(grid, barStartSeconds(grid, bar));
                try testing.expectEqual(bar, at.bar);
                try testing.expectEqual(@as(u32, 1), at.beat);
            }
        }
    }
}

test "formatLabel: bar steps name the bar, beat steps name bar.beat except on beat 1" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 4 };
    var buf: [24]u8 = undefined;
    const bar_step = 2.0; // one bar
    try testing.expectEqualStrings("1", formatLabel(&buf, g, 0.0, bar_step));
    try testing.expectEqualStrings("3", formatLabel(&buf, g, 4.0, bar_step));
    try testing.expectEqualStrings("12", formatLabel(&buf, g, barStartSeconds(g, 12), 8.0));
    const beat_step = 0.5;
    try testing.expectEqualStrings("3", formatLabel(&buf, g, 4.0, beat_step));
    try testing.expectEqualStrings("3.2", formatLabel(&buf, g, 4.5, beat_step));
    try testing.expectEqualStrings("3.4", formatLabel(&buf, g, 5.5, beat_step));
    // the playhead readout asks with a tiny step: it shows bar.beat
    try testing.expectEqualStrings("1.2", formatLabel(&buf, g, 0.5, 0.01));
}

test "formatLabel: a label that does not fit is cut, never overruns" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 4 };
    var buf: [2]u8 = undefined;
    try testing.expectEqualStrings("1", formatLabel(&buf, g, 0.0, 2.0));
    try testing.expectEqualStrings("12", formatLabel(&buf, g, barStartSeconds(g, 12), 2.0));
    try testing.expectEqualStrings("12", formatLabel(&buf, g, barStartSeconds(g, 123), 2.0));
    var empty: [0]u8 = undefined;
    try testing.expectEqualStrings("", formatLabel(&empty, g, 0.0, 2.0));
}

test "rulerStep: labels are at least 84 pixels apart, a whole number of beats, and widen as you zoom out" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 4 };
    var last: f64 = 0.0;
    var per_pixel: f64 = 0.0005;
    while (per_pixel < 2.0) : (per_pixel *= 1.07) {
        const step = rulerStep(g, per_pixel);
        try testing.expect(step.seconds / per_pixel >= 84.0 - 1e-9);
        const beats = step.seconds / 0.5;
        try testing.expectApproxEqAbs(@round(beats), beats, 1e-9);
        try testing.expect(step.seconds >= last);
        last = step.seconds;
        try testing.expect(step.minor >= 1);
        if (step.minor > 1) try testing.expect(step.seconds / @as(f64, @floatFromInt(step.minor)) / per_pixel >= 5.0 - 1e-9);
    }
}

test "rulerStep: the finest step is one beat, bars are used when beats would crowd, and the tempo scales the step" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 4 };
    // 800 px for 4 s: a beat is 100 px, room enough for a labelled beat cut into sixteenths
    const near = rulerStep(g, 4.0 / 800.0);
    try testing.expectApproxEqAbs(@as(f64, 0.5), near.seconds, 1e-12);
    try testing.expectEqual(@as(u32, 4), near.minor);
    // 24 s over 800 px (the default view): a beat is 17 px, a bar 67 px, two bars 133 px
    const wide = rulerStep(g, 24.0 / 800.0);
    try testing.expectApproxEqAbs(@as(f64, 4.0), wide.seconds, 1e-12);
    try testing.expectEqual(@as(u32, 2), wide.minor);
    // at half the tempo every second is half as many beats: the same pixels per bar need a longer step in beats
    const slow = Grid{ .bpm = 60, .beats_per_bar = 4 };
    const slower = rulerStep(slow, 24.0 / 800.0);
    try testing.expectApproxEqAbs(@as(f64, 4.0), slower.seconds, 1e-12);
    try testing.expectEqual(@as(u32, 4), slower.minor);
}

test "rulerStep: an invalid tempo or time signature falls back to 120 bpm in 4" {
    const expected = rulerStep(Grid{ .bpm = 120, .beats_per_bar = 4 }, 0.02);
    for ([_]Grid{
        .{ .bpm = 0, .beats_per_bar = 4 },
        .{ .bpm = -3, .beats_per_bar = 4 },
        .{ .bpm = std.math.nan(f64), .beats_per_bar = 4 },
        .{ .bpm = std.math.inf(f64), .beats_per_bar = 4 },
        .{ .bpm = 120, .beats_per_bar = 0 },
    }) |bad| {
        const step = rulerStep(bad, 0.02);
        try testing.expectEqual(expected.seconds, step.seconds);
        try testing.expectEqual(expected.minor, step.minor);
    }
    var buf: [24]u8 = undefined;
    try testing.expectEqualStrings("2", formatLabel(&buf, .{ .bpm = 0, .beats_per_bar = 0 }, 2.0, 2.0));
}

test "rulerStep: huge and tiny zoom levels stay finite" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 4 };
    for ([_]f64{ 0.0, 1e-12, 1e-6, 1e6, 1e12 }) |per_pixel| {
        const step = rulerStep(g, per_pixel);
        try testing.expect(std.math.isFinite(step.seconds) and step.seconds > 0.0);
        try testing.expect(step.minor >= 1);
    }
}

test "a 6/8 bar is six eighths: 1.5 s at 120 bpm, and its beats are eighths (B37)" {
    const g = Grid{ .bpm = 120, .beats_per_bar = 6, .beat_unit = 8 };
    try testing.expectApproxEqAbs(@as(f64, 1.5), barStartSeconds(g, 2), 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 3.0), barStartSeconds(g, 3), 1e-12);
    const second_beat = barBeatAt(g, 0.26);
    try testing.expectEqual(@as(u32, 1), second_beat.bar);
    try testing.expectEqual(@as(u32, 2), second_beat.beat);
    const next_bar = barBeatAt(g, 1.51);
    try testing.expectEqual(@as(u32, 2), next_bar.bar);
    try testing.expectEqual(@as(u32, 1), next_bar.beat);
    // 3/2 is three half notes: 3 s at 120 bpm
    try testing.expectApproxEqAbs(@as(f64, 3.0), barStartSeconds(.{ .bpm = 120, .beats_per_bar = 3, .beat_unit = 2 }, 2), 1e-12);
    // 7/16 is seven sixteenths: 0.875 s
    try testing.expectApproxEqAbs(@as(f64, 0.875), barStartSeconds(.{ .bpm = 120, .beats_per_bar = 7, .beat_unit = 16 }, 2), 1e-12);
    // 4/4 is unchanged
    try testing.expectApproxEqAbs(@as(f64, 2.0), barStartSeconds(.{ .bpm = 120, .beats_per_bar = 4 }, 2), 1e-12);
}

test "barBeatAt and the transport readout agree for every denominator" {
    var seed: u64 = 99;
    for ([_]u32{ 2, 4, 8, 16 }) |den| {
        for ([_]u32{ 1, 3, 6, 7, 12 }) |num| {
            const grid = Grid{ .bpm = 100, .beats_per_bar = num, .beat_unit = den };
            const spb = 60.0 / 100.0 * 4.0 / @as(f64, @floatFromInt(den));
            var i: usize = 0;
            while (i < 100) : (i += 1) {
                seed = seed *% 6364136223846793005 +% 1442695040888963407;
                const seconds = @as(f64, @floatFromInt(seed >> 40)) / 16777216.0 * 200.0;
                const into_beat = @mod(seconds, spb) / spb;
                if (into_beat < 0.001 or into_beat > 0.999) continue;
                var bar: c_int = 0;
                var beat: c_int = 0;
                ui_math.ui_bar_beat(seconds, 100.0, @intCast(num), @intCast(den), &bar, &beat);
                const mine = barBeatAt(grid, seconds);
                try testing.expectEqual(@as(u32, @intCast(bar)), mine.bar);
                try testing.expectEqual(@as(u32, @intCast(beat)), mine.beat);
            }
        }
    }
}

test "an unusable denominator falls back to 4/4 like an unusable numerator" {
    const expected = barStartSeconds(.{ .bpm = 120, .beats_per_bar = 4 }, 2);
    try testing.expectEqual(expected, barStartSeconds(.{ .bpm = 120, .beats_per_bar = 6, .beat_unit = 3 }, 2));
    try testing.expectEqual(expected, barStartSeconds(.{ .bpm = 120, .beats_per_bar = 6, .beat_unit = 0 }, 2));
}
