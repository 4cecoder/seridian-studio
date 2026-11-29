// Seridian addition (not in upstream Raven): tests of Rtimeline_set_ruler, the replaceable ruler scale of the
// timeline (bars and beats). Run against a libraven.a of the headless build (null platform, no display):
//
//   zig test --dep raven -Mroot=tests/timeline_ruler_test.zig -Mraven=src/raven/raven.zig \
//       -lc <build>/libraven.a -lm -lpthread -ldl

const std = @import("std");
const raven = @import("raven");

var step_calls: usize = 0;
var label_calls: usize = 0;
var last_label_step: f64 = 0.0;
var user_seen: ?*anyopaque = null;

fn ruleStep(seconds_per_pixel: f64, minor: [*c]c_int, user_data: ?*anyopaque) callconv(.c) f64 {
    _ = seconds_per_pixel;
    step_calls += 1;
    user_seen = user_data;
    minor.* = 4;
    return 2.0;
}

fn ruleLabel(seconds: f64, step: f64, buffer: [*c]u8, size: c_int, user_data: ?*anyopaque) callconv(.c) void {
    _ = seconds;
    _ = user_data;
    label_calls += 1;
    last_label_step = step;
    const text = "bar";
    var i: usize = 0;
    while (i < text.len and i + 1 < @as(usize, @intCast(size))) : (i += 1) buffer[i] = text[i];
    buffer[i] = 0;
}

fn startHeadless() !void {
    var init = std.mem.zeroes(raven.RInitDesc);
    init.backend = raven.R_BACKEND_NULL;
    init.headless = raven.R_TRUE;
    init.app_name = "timeline-ruler-test";
    init.ui_scale = 1.0;
    if (raven.Rinit_ex(&init) == 0) return error.RavenDidNotStart;
}

fn paintFrames(timeline: raven.Rid) !void {
    const window = raven.Rwindow_create("t", 640, 240, raven.R_WINDOW_DEFAULT);
    try std.testing.expect(window != raven.R_INVALID_ID);
    raven.Rwindow_set_content(window, timeline);
    raven.Rwindow_show(window);
    var frame: usize = 0;
    while (frame < 6) : (frame += 1) _ = raven.Rwait_frame(0.0);
}

test "Rtimeline_set_ruler: a custom scale is asked for the steps and the labels when the timeline paints" {
    try startHeadless();
    defer raven.Rshutdown();
    step_calls = 0;
    label_calls = 0;
    var marker: u8 = 0;
    const timeline = raven.Rtimeline_create();
    _ = raven.Rtimeline_add_track(timeline, "T");
    raven.Rtimeline_set_duration(timeline, 30.0);
    raven.Rtimeline_set_view(timeline, 0.0, 10.0);
    raven.Rtimeline_set_ruler(timeline, &ruleStep, &ruleLabel, &marker);
    try paintFrames(timeline);
    try std.testing.expect(step_calls > 0);
    try std.testing.expect(label_calls > 0);
    try std.testing.expectEqual(@as(?*anyopaque, &marker), user_seen);
    try std.testing.expectEqual(@as(f64, 2.0), last_label_step);
}

test "Rtimeline_set_ruler: both callbacks are needed; one alone, or none, restores the default" {
    try startHeadless();
    defer raven.Rshutdown();
    step_calls = 0;
    label_calls = 0;
    const timeline = raven.Rtimeline_create();
    _ = raven.Rtimeline_add_track(timeline, "T");
    raven.Rtimeline_set_duration(timeline, 30.0);
    raven.Rtimeline_set_ruler(timeline, &ruleStep, null, null);
    try paintFrames(timeline);
    try std.testing.expectEqual(@as(usize, 0), step_calls);
    raven.Rtimeline_set_ruler(timeline, &ruleStep, &ruleLabel, null);
    raven.Rtimeline_set_ruler(timeline, null, null, null);
    raven.Rtimeline_set_view(timeline, 0.0, 12.0);
    var frame: usize = 0;
    while (frame < 4) : (frame += 1) _ = raven.Rwait_frame(0.0);
    try std.testing.expectEqual(@as(usize, 0), step_calls);
    try std.testing.expectEqual(@as(usize, 0), label_calls);
}
