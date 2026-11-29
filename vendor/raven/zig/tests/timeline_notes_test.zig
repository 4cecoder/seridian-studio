// Seridian addition (not in upstream Raven): tests of Rtimeline_set_item_notes / Rtimeline_get_item_note_count, the
// mini piano roll inside a timeline clip. Run against a libraven.a of the headless build (null platform, no display):
//
//   zig test tests/timeline_notes_test.zig --dep raven -Mroot=tests/timeline_notes_test.zig -Mraven=src/raven/raven.zig \
//       -lc <build>/libraven.a -lm -lpthread -ldl

const std = @import("std");
const raven = @import("raven");

fn startHeadless() !void {
    var init = std.mem.zeroes(raven.RInitDesc);
    init.backend = raven.R_BACKEND_NULL;
    init.headless = raven.R_TRUE;
    init.app_name = "timeline-notes-test";
    init.ui_scale = 1.0;
    if (raven.Rinit_ex(&init) == 0) return error.RavenDidNotStart;
}

test "Rtimeline_set_item_notes: the notes are copied, replaced and removed" {
    try startHeadless();
    defer raven.Rshutdown();
    const timeline = raven.Rtimeline_create();
    const track = raven.Rtimeline_add_track(timeline, "T");
    const clip = raven.Rtimeline_add_clip(timeline, track, 0.0, 4.0, "clip");
    try std.testing.expect(clip != 0);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_note_count(timeline, clip));

    var notes = [_]raven.RTimelineNote{
        .{ .x0 = 0.0, .y0 = 0.0, .x1 = 0.5, .y1 = 0.1 },
        .{ .x0 = 0.5, .y0 = 0.5, .x1 = 1.0, .y1 = 0.6 },
        .{ .x0 = 0.2, .y0 = 0.9, .x1 = 0.3, .y1 = 1.0 },
    };
    raven.Rtimeline_set_item_notes(timeline, clip, &notes, notes.len);
    try std.testing.expectEqual(@as(c_int, 3), raven.Rtimeline_get_item_note_count(timeline, clip));
    // a copy: changing the caller's array later does not matter
    notes[0].x0 = 9.0;

    raven.Rtimeline_set_item_notes(timeline, clip, &notes, 1);
    try std.testing.expectEqual(@as(c_int, 1), raven.Rtimeline_get_item_note_count(timeline, clip));
    raven.Rtimeline_set_item_notes(timeline, clip, null, 5);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_note_count(timeline, clip));
    raven.Rtimeline_set_item_notes(timeline, clip, &notes, 0);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_note_count(timeline, clip));
    raven.Rtimeline_set_item_notes(timeline, clip, &notes, -2);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_note_count(timeline, clip));
}

test "Rtimeline_set_item_notes: an unknown item is ignored, notes survive removing another item and clearing is safe" {
    try startHeadless();
    defer raven.Rshutdown();
    const timeline = raven.Rtimeline_create();
    const track = raven.Rtimeline_add_track(timeline, "T");
    const first = raven.Rtimeline_add_clip(timeline, track, 0.0, 1.0, "a");
    const second = raven.Rtimeline_add_clip(timeline, track, 2.0, 1.0, "b");
    const note = [_]raven.RTimelineNote{.{ .x0 = 0.0, .y0 = 0.0, .x1 = 1.0, .y1 = 1.0 }};
    raven.Rtimeline_set_item_notes(timeline, 9999, &note, 1);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_note_count(timeline, 9999));
    raven.Rtimeline_set_item_notes(timeline, second, &note, 1);
    raven.Rtimeline_remove_item(timeline, first);
    try std.testing.expectEqual(@as(c_int, 1), raven.Rtimeline_get_item_note_count(timeline, second));
    raven.Rtimeline_clear(timeline);
    try std.testing.expectEqual(@as(c_int, 0), raven.Rtimeline_get_item_count(timeline));
}
