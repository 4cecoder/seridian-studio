//! State snapshot JSON (ported from tests/ui/ui_state_test.c, every assertion kept).

const std = @import("std");
const ui_state = @import("ui_impl").ui_state;
const expect = std.testing.expect;

const UiState = ui_state.UiState;

fn setText(dest: []u8, text: []const u8) void {
    @memcpy(dest[0..text.len], text);
    dest[text.len] = 0;
}

fn expectContains(json: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, json, needle) == null) {
        std.debug.print("missing \"{s}\" in:\n{s}\n", .{ needle, json });
        return error.TestExpectedContains;
    }
}

fn sampleState() UiState {
    var state = std.mem.zeroes(UiState);
    state.playing = 1;
    state.position_seconds = 12.5;
    state.bpm = 120.0;
    state.master_gain = 0.75;
    state.track_count = 2;
    setText(&state.tracks[0].name, "Track 1");
    state.tracks[0].pan_knob_x = 475.0;
    state.tracks[0].pan_knob_y = 770.5;
    state.tracks[0].gain = 0.5;
    state.tracks[0].pan = -0.25;
    state.tracks[0].armed = 1;
    setText(&state.tracks[1].name, "Bass \"Pad\"");
    state.tracks[1].muted = 1;
    setText(&state.tracks[1].instrument, "Wavetable");
    state.tracks[0].midi_notes = 3;
    state.tracks[1].midi_notes = 0;
    state.tracks[1].reverb = 1;
    state.tracks[1].reverb_wet = 0.3;
    setText(&state.audio.output_device, "alsa_output.\"x\"");
    state.audio.sample_rate = 48000;
    state.audio.buffer_size = 512;
    setText(&state.audio.backend, "pulseaudio");
    return state;
}

/// Formats `state` into `json` and returns the written text (empty on failure) with the C return value.
fn format(state: *const UiState, json: *[ui_state.UI_STATE_JSON_CAPACITY]u8) struct { written: c_int, text: []const u8 } {
    const written = ui_state.ui_state_format(state, json, json.len);
    return .{ .written = written, .text = std.mem.sliceTo(json, 0) };
}

test "format writes transport fields" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"playing\":true");
    try expectContains(out.text, "\"position_seconds\":12.500");
    try expectContains(out.text, "\"bpm\":120.000");
}

test "format writes each track" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expectContains(out.text, "\"name\":\"Track 1\"");
    try expectContains(out.text, "\"pan\":-0.250");
    try expectContains(out.text, "\"armed\":true");
    try expectContains(out.text, "\"muted\":true");
    try expectContains(out.text, "\"instrument\":\"Wavetable\"");
}

test "format reports per track whether a reverb is present and its wet value" {
    const state = sampleState();
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const out = format(&state, &json);
    try expectContains(out.text, "\"reverb\":{\"present\":false,\"wet\":0.000}");
    try expectContains(out.text, "\"reverb\":{\"present\":true,\"wet\":0.300}");
}

test "format writes midi note count per track" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expectContains(out.text, "\"midi_notes\":3,\"instrument\":\"\"");
    try expectContains(out.text, "\"midi_notes\":0,\"instrument\":\"Wavetable\"");
}

test "format reports pan knob centre" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expectContains(out.text, "\"pan_knob\":{\"x\":475.0,\"y\":770.5}");
}

test "format escapes quotes in names" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expectContains(out.text, "\"name\":\"Bass \\\"Pad\\\"\"");
}

test "format reports track count only" {
    // Only the first track_count entries are written; unused slots must not appear.
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expectContains(out.text, "\"index\":1");
    try expect(std.mem.indexOf(u8, out.text, "\"index\":2") == null);
    try expect(std.mem.indexOf(u8, out.text, "\"index\":3") == null);
}

test "format rejects small buffer" {
    var tiny: [8]u8 = undefined;
    const state = sampleState();
    try expect(ui_state.ui_state_format(&state, &tiny, tiny.len) < 0);
}

test "format escapes control characters" {
    var state = sampleState();
    setText(&state.tracks[0].name, "a\nb");
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const out = format(&state, &json);
    try expectContains(out.text, "\"name\":\"a\\nb\"");
    try expect(std.mem.indexOfScalar(u8, out.text, '\n') == null);
}

test "format writes audio object" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"audio\":{");
    try expectContains(out.text, "\"sample_rate\":48000");
    try expectContains(out.text, "\"buffer_size\":512");
    try expectContains(out.text, "\"backend\":\"pulseaudio\"");
    try expectContains(out.text, "\"output_device\":\"alsa_output.\\\"x\\\"\"");
}

test "format audio default device is empty string" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.audio = std.mem.zeroes(ui_state.UiAudioState);
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"output_device\":\"\"");
}

test "format fits worst case audio" {
    // 127 quote characters escape to 254 bytes, the longest device name the engine can report.
    // Eight tracks with 63-quote names and instruments add their own worst-case escaping.
    var state = sampleState();
    @memset(state.audio.output_device[0..127], '"');
    state.audio.output_device[127] = 0;
    state.track_count = ui_state.UI_STATE_MAX_TRACKS;
    for (0..ui_state.UI_STATE_MAX_TRACKS) |i| {
        @memset(state.tracks[i].name[0..63], '"');
        state.tracks[i].name[63] = 0;
        @memset(state.tracks[i].instrument[0..63], '"');
        state.tracks[i].instrument[63] = 0;
    }

    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"audio\":{");
}

test "format writes piano roll notes" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.piano_track = 1;
    state.piano_note_count = 2;
    state.piano_notes[0] = .{ .pitch = 60, .start_beat = 1.5, .length_beats = 0.5, .selected = 1 };
    state.piano_notes[1] = .{ .pitch = 64, .start_beat = 2.0, .length_beats = 1.0, .selected = 0 };
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"piano_roll\":{\"track\":1,\"note_count\":2,\"notes\":[" ++
        "{\"pitch\":60,\"start_beat\":1.500,\"length_beats\":0.500,\"selected\":true}," ++
        "{\"pitch\":64,\"start_beat\":2.000,\"length_beats\":1.000,\"selected\":false}]," ++
        "\"view\":{\"start_beat\":0.000,\"px_per_beat\":0.000,\"top_pitch\":0}}");
}

test "format piano roll empty track" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    const state = sampleState();
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"piano_roll\":{\"track\":0,\"note_count\":0,\"notes\":[],\"view\":{\"start_beat\":0.000,\"px_per_beat\":0.000,\"top_pitch\":0}}");
}

test "format caps piano roll notes" {
    // The array holds at most UI_STATE_MAX_NOTES entries, while note_count reports the full total.
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.piano_note_count = ui_state.UI_STATE_MAX_NOTES + 10;
    for (0..ui_state.UI_STATE_MAX_NOTES) |i| {
        state.piano_notes[i] = .{ .pitch = 60, .start_beat = 0.0, .length_beats = 1.0, .selected = 0 };
    }
    const out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"note_count\":266");
    try expect(std.mem.count(u8, out.text, "\"pitch\":") == ui_state.UI_STATE_MAX_NOTES);
}

test "write file replaces the file atomically" {
    // Not in the C suite: ui_state_write_file had no test. Writes, overwrites, and leaves no temp file behind.
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // tmpDir lives at .zig-cache/tmp/<sub_path> relative to the working directory.
    var path_buf: [256]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&path_buf, ".zig-cache/tmp/{s}/state.json", .{tmp.sub_path}, 0);
    try expect(ui_state.ui_state_write_file(path.ptr, "{\"a\":1}") == 0);
    try expect(ui_state.ui_state_write_file(path.ptr, "{\"b\":2}") == 0);
    var read_buf: [64]u8 = undefined;
    const contents = try tmp.dir.readFile(io, "state.json", &read_buf);
    try std.testing.expectEqualStrings("{\"b\":2}", contents);
    try expect(ui_state.ui_state_write_file(null, "x") == -1);
    try expect(ui_state.ui_state_write_file(path.ptr, null) == -1);
    var probe: [8]u8 = undefined;
    try std.testing.expectError(error.FileNotFound, tmp.dir.readFile(io, "state.json.tmp", &probe));
}

test "L1: format reports whether the mixer is shown" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.view.mixer_shown = 1;
    var out = format(&state, &json);
    try expect(out.written > 0);
    try expectContains(out.text, "\"mixer\":true");
    state.view.mixer_shown = 0;
    out = format(&state, &json);
    try expectContains(out.text, "\"mixer\":false");
}

test "L6: format reports the mixer density and how many tracks are shown" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.view.mixer_compact = 1;
    state.view.visible_tracks = 3;
    state.view.right_card = 1;
    var out = format(&state, &json);
    try expectContains(out.text, "\"compact\":true,\"visible_tracks\":3,\"right_card\":\"quick_start\"}}");
    state.view.right_card = 0;
    out = format(&state, &json);
    try expectContains(out.text, "\"right_card\":\"clip_info\"");
    state.view.right_card = 2;
    out = format(&state, &json);
    try expectContains(out.text, "\"right_card\":\"none\"");
    state.view.mixer_compact = 0;
    state.view.visible_tracks = 8;
    out = format(&state, &json);
    try expectContains(out.text, "\"compact\":false,\"visible_tracks\":8,\"right_card\":\"none\"}}");
}

test "format reports the mixer mode wanted and the layout shown (hidden, compact, full)" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.view.mixer_mode = 2;
    state.view.mixer_layout = 1;
    var out = format(&state, &json);
    try expectContains(out.text, "\"mixer_mode\":\"full\",\"mixer_layout\":\"compact\"");
    state.view.mixer_mode = 0;
    state.view.mixer_layout = 0;
    out = format(&state, &json);
    try expectContains(out.text, "\"mixer_mode\":\"hidden\",\"mixer_layout\":\"hidden\"");
    state.view.mixer_mode = 1;
    state.view.mixer_layout = 1;
    out = format(&state, &json);
    try expectContains(out.text, "\"mixer_mode\":\"compact\",\"mixer_layout\":\"compact\"");
}

test "L4: format reports the window title, escaped" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    setText(&state.view.title, "lofi \"v2\" \u{2014} Seridian Studio");
    const out = format(&state, &json);
    try expectContains(out.text, "\"title\":\"lofi \\\"v2\\\" \u{2014} Seridian Studio\"");
}

test "L3: format reports the bar length the ruler counts in" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.view.ruler_bar_seconds = 2.0;
    state.view.beats_per_bar = 4;
    state.view.beat_unit = 4;
    var out = format(&state, &json);
    try expectContains(out.text, "\"ruler\":{\"bar_seconds\":2.000,\"beats_per_bar\":4,\"beat_unit\":4}");
    state.view.ruler_bar_seconds = 1.5;
    state.view.beats_per_bar = 6;
    state.view.beat_unit = 8;
    out = format(&state, &json);
    try expectContains(out.text, "\"ruler\":{\"bar_seconds\":1.500,\"beats_per_bar\":6,\"beat_unit\":8}");
}

test "L2: format reports what the arrangement shows" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    state.view.empty_hint = 1;
    var out = format(&state, &json);
    try expectContains(out.text, "\"mixer\":false,\"arrangement\":{\"empty_hint\":true,\"midi_clips\":0,\"preview_notes\":0,\"seconds\":0.000,\"preview_rebuilds\":0,\"visible_start\":0.000,\"visible_end\":0.000},");
    state.view.empty_hint = 0;
    state.view.midi_clips = 2;
    state.view.preview_notes = 791;
    state.view.arrangement_seconds = 356.0;
    state.view.preview_rebuilds = 5;
    out = format(&state, &json);
    try expectContains(out.text, "\"arrangement\":{\"empty_hint\":false,\"midi_clips\":2,\"preview_notes\":791,\"seconds\":356.000,\"preview_rebuilds\":5,\"visible_start\":0.000,\"visible_end\":0.000}");
}

test "format writes the status bar text" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    setText(&state.view.status, "Could not open the session: \"x\"");
    const out = format(&state, &json);
    try expectContains(out.text, "\"status\":\"Could not open the session: \\\"x\\\"\"");
}

test "format writes whether the session has unsaved changes" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    try expectContains(format(&state, &json).text, "\"dirty\":false");
    state.view.dirty = 1;
    try expectContains(format(&state, &json).text, "\"dirty\":true");
}

test "format writes the chooser defaults" {
    var json: [ui_state.UI_STATE_JSON_CAPACITY]u8 = undefined;
    var state = sampleState();
    setText(&state.view.chooser_folder, "/home/u/music");
    setText(&state.view.export_folder, "/home/u/music/sess2");
    setText(&state.view.export_name, "sess2.wav");
    const text = format(&state, &json).text;
    try expectContains(text, "\"chooser_folder\":\"/home/u/music\"");
    try expectContains(text, "\"export_folder\":\"/home/u/music/sess2\"");
    try expectContains(text, "\"export_name\":\"sess2.wav\"");
}
