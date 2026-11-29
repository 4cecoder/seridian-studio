//! Limits of the control protocol shared by the `seridian` CLI and the app's command socket, so the two
//! sides check the same range and give the same message. Imports nothing but `std`.

const std = @import("std");
const track_name = @import("utils/track_name.zig");

/// Largest note start, note length and automation beat, in beats.
pub const max_beats: f64 = 1_000_000;

/// True for a plain decimal integer: optional minus, then digits. No plus sign, underscores, hex or spaces.
pub fn isPlainInteger(text: []const u8) bool {
    const digits = if (text.len > 0 and text[0] == '-') text[1..] else text;
    if (digits.len == 0) return false;
    for (digits) |c| if (c < '0' or c > '9') return false;
    return true;
}

/// True for a plain decimal number: optional minus, digits, optional `.digits`, optional exponent
/// (`e` or `E`, optional sign, digits). No plus sign, underscores, hex, inf, nan or bare dots.
pub fn isPlainDecimal(text: []const u8) bool {
    var i: usize = 0;
    if (i < text.len and text[i] == '-') i += 1;
    const int_start = i;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
    if (i == int_start) return false;
    if (i < text.len and text[i] == '.') {
        i += 1;
        const frac_start = i;
        while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
        if (i == frac_start) return false;
    }
    if (i < text.len and (text[i] == 'e' or text[i] == 'E')) {
        i += 1;
        if (i < text.len and (text[i] == '-' or text[i] == '+')) i += 1;
        const exp_start = i;
        while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
        if (i == exp_start) return false;
    }
    return i == text.len;
}

/// Message for an automation beat outside 0..max_beats.
pub const beat_message = std.fmt.comptimePrint("beat must be a number of beats 0..{d}", .{@as(u32, max_beats)});

/// Message for a note start outside 0..max_beats.
pub const start_message = std.fmt.comptimePrint("start must be a number of beats 0..{d}", .{@as(u32, max_beats)});

/// Message for a note length outside (0, max_beats].
pub const length_message = std.fmt.comptimePrint("length must be a number of beats above 0 and up to {d}", .{@as(u32, max_beats)});

/// Longest track name, in bytes (printable ASCII, so also in characters).
pub const max_track_name: usize = track_name.max_len;

/// Most words a track name may have on the wire (a command line holds 8 words; `set N name` uses 3).
pub const max_track_name_words: usize = 5;

/// Message for a track name that is empty, too long or not printable.
pub const name_message = std.fmt.comptimePrint("name must be 1 to {d} printable characters (letters, digits, punctuation, spaces) in at most {d} words", .{ max_track_name, max_track_name_words });

/// True when `text` is a usable track name: 1 to `max_track_name` bytes, each printable ASCII (0x20..0x7e),
/// not starting or ending with a space, with no run of spaces. The wire form joins words with one space.
pub fn isValidTrackName(text: []const u8) bool {
    if (!track_name.isPrintable(text)) return false;
    if (text[0] == ' ' or text[text.len - 1] == ' ') return false;
    var words: usize = 1;
    for (text, 0..) |c, i| {
        if (c == ' ') {
            if (text[i - 1] == ' ') return false;
            words += 1;
        }
    }
    return words <= max_track_name_words;
}

test "track names" {
    try std.testing.expect(isValidTrackName("Bass"));
    try std.testing.expect(isValidTrackName("Lead Synth 2"));
    const long: [25]u8 = @splat('a');
    try std.testing.expect(isValidTrackName(long[0..24]));
    try std.testing.expect(!isValidTrackName(&long));
    try std.testing.expect(!isValidTrackName(""));
    try std.testing.expect(!isValidTrackName(" Bass"));
    try std.testing.expect(!isValidTrackName("Bass "));
    try std.testing.expect(!isValidTrackName("Big  Bass"));
    try std.testing.expect(!isValidTrackName("Ba\tss"));
    try std.testing.expect(!isValidTrackName("Ba\x01ss"));
    try std.testing.expect(!isValidTrackName("Ba\x7fss"));
    try std.testing.expect(!isValidTrackName("Bass\n"));
    try std.testing.expect(!isValidTrackName("Bj\xc3\xb6rn"));
    try std.testing.expect(isValidTrackName("a b c d e"));
    try std.testing.expect(!isValidTrackName("a b c d e f"));
}

test "limits render as whole numbers" {
    try std.testing.expectEqualStrings("start must be a number of beats 0..1000000", start_message);
}

/// Largest time signature numerator (src/project/project.zig MAX_TIME_SIG_NUM keeps the same number).
pub const max_time_sig_num: u8 = 32;

/// Message for a time signature that is not 1..32 over 2, 4, 8 or 16.
pub const time_sig_message = std.fmt.comptimePrint("time signature must be 1..{d} over 2, 4, 8 or 16, for example 6/8", .{max_time_sig_num});

/// A time signature as typed on the wire: `NUM/DEN`.
pub const TimeSig = struct { num: u8, den: u8 };

/// Parses `NUM/DEN` (plain digits on both sides) into a usable time signature: NUM 1..32, DEN 2, 4, 8 or 16.
/// Null for anything else, so the CLI and the app refuse the same texts.
pub fn parseTimeSig(text: []const u8) ?TimeSig {
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse return null;
    const num_text = text[0..slash];
    const den_text = text[slash + 1 ..];
    if (num_text.len == 0 or den_text.len == 0 or num_text.len > 3 or den_text.len > 3) return null;
    for (num_text) |c| if (c < '0' or c > '9') return null;
    for (den_text) |c| if (c < '0' or c > '9') return null;
    const num = std.fmt.parseInt(u8, num_text, 10) catch return null;
    const den = std.fmt.parseInt(u8, den_text, 10) catch return null;
    if (num < 1 or num > max_time_sig_num) return null;
    if (den != 2 and den != 4 and den != 8 and den != 16) return null;
    return .{ .num = num, .den = den };
}

test "parseTimeSig takes NUM/DEN with NUM 1..32 and DEN 2, 4, 8 or 16 only" {
    const ok = parseTimeSig("6/8").?;
    try std.testing.expectEqual(@as(u8, 6), ok.num);
    try std.testing.expectEqual(@as(u8, 8), ok.den);
    try std.testing.expectEqual(@as(u8, 32), parseTimeSig("32/2").?.num);
    try std.testing.expectEqual(@as(u8, 1), parseTimeSig("1/16").?.num);
    for ([_][]const u8{ "", "6", "/8", "6/", "6/8/2", "0/4", "33/4", "4/3", "4/1", "4/32", "-4/4", "+4/4", "4 /4", "4/ 4", "a/b", "06/8x", "4.0/4", "999999999999/4", "4/0x8" }) |bad| {
        try std.testing.expect(parseTimeSig(bad) == null);
    }
}
