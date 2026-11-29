//! The status bar message: what it says, and when it goes away (docs/QA.md B46). Pure logic: no UI, no clock of
//! its own (the caller passes the time), no allocation.

const std = @import("std");
const testing = std.testing;

/// Bytes of the longest message kept (longer ones are cut on a UTF-8 boundary).
pub const capacity = 200;
/// A message stays this many seconds, then the bar goes back to its hint.
pub const lifetime_seconds: f64 = 4.0;
/// A failure stays longer: it carries a cause the user has to read.
pub const failure_lifetime_seconds: f64 = 10.0;

pub const Status = struct {
    buffer: [capacity + 1]u8 = @splat(0),
    length: usize = 0,
    shown_at: f64 = 0,
    lifetime: f64 = lifetime_seconds,

    /// Replaces the message. An empty text clears it.
    pub fn set(self: *Status, now: f64, text: []const u8) void {
        self.put(now, text, lifetime_seconds);
    }

    /// Replaces the message with a failure, which stays longer.
    pub fn fail(self: *Status, now: f64, text: []const u8) void {
        self.put(now, text, failure_lifetime_seconds);
    }

    /// Removes the message at once.
    pub fn clear(self: *Status) void {
        self.length = 0;
        self.buffer[0] = 0;
    }

    /// The message to show at `now`, or null when there is none (never set, cleared, or expired).
    pub fn visible(self: *const Status, now: f64) ?[:0]const u8 {
        if (self.length == 0) return null;
        if (now - self.shown_at >= self.lifetime) return null;
        return self.buffer[0..self.length :0];
    }

    fn put(self: *Status, now: f64, text: []const u8, lifetime: f64) void {
        var used = @min(text.len, capacity);
        while (used > 0 and used < text.len and (text[used] & 0xC0) == 0x80) used -= 1;
        @memcpy(self.buffer[0..used], text[0..used]);
        self.buffer[used] = 0;
        self.length = used;
        self.shown_at = now;
        self.lifetime = lifetime;
    }
};

/// "<what>: <cause>" in `out`, cut when it does not fit. An empty cause gives `what` alone.
pub fn failureText(out: []u8, what: []const u8, cause: []const u8) []const u8 {
    const text = if (cause.len == 0)
        std.fmt.bufPrint(out, "{s}", .{what})
    else
        std.fmt.bufPrint(out, "{s}: {s}", .{ what, cause });
    return text catch out;
}

test "Status: nothing is shown before a message is set" {
    const status = Status{};
    try testing.expect(status.visible(0) == null);
}

test "Status: a new message replaces the old one" {
    var status = Status{};
    status.set(1, "New session cancelled");
    status.set(2, "Session saved");
    try testing.expectEqualStrings("Session saved", status.visible(2.5).?);
}

test "Status: a message expires after its lifetime" {
    var status = Status{};
    status.set(10, "Window maximized");
    try testing.expect(status.visible(10 + lifetime_seconds - 0.01) != null);
    try testing.expect(status.visible(10 + lifetime_seconds) == null);
}

test "Status: a failure outlives an ordinary message" {
    var status = Status{};
    status.fail(0, "Could not open the session");
    try testing.expect(status.visible(lifetime_seconds + 1) != null);
    try testing.expect(status.visible(failure_lifetime_seconds) == null);
}

test "Status: clear removes the message at once, even a failure" {
    var status = Status{};
    status.fail(0, "Could not open the session");
    status.clear();
    try testing.expect(status.visible(0.1) == null);
}

test "Status: setting an empty text clears" {
    var status = Status{};
    status.set(0, "Tempo updated");
    status.set(1, "");
    try testing.expect(status.visible(1.1) == null);
}

test "Status: a long message is cut on a character boundary and stays terminated" {
    var status = Status{};
    var long: [capacity + 5]u8 = undefined;
    @memset(long[0 .. capacity - 1], 'a');
    @memcpy(long[capacity - 1 ..][0..6], "\u{2014}\u{2014}");
    status.set(0, long[0 .. capacity + 5]);
    const shown = status.visible(0).?;
    try testing.expect(shown.len <= capacity);
    try testing.expect(std.unicode.utf8ValidateSlice(shown));
    try testing.expectEqual(@as(u8, 0), shown[shown.len]);
}

test "failureText: names what failed and the cause" {
    var out: [capacity]u8 = undefined;
    try testing.expectEqualStrings("Could not open the session: no such folder", failureText(&out, "Could not open the session", "no such folder"));
    try testing.expectEqualStrings("Could not open the session", failureText(&out, "Could not open the session", ""));
}
