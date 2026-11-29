//! The compact dock of the mixer: one slim row with the name, R/M/S, meter and fader of the track the piano roll
//! shows, then the master. It takes the place of the full channel strips when the mixer is compact, and the arrangement
//! keeps the room (layout_math.planBody). Not part of the C translation. The strips stay the source of the sync cache:
//! these handlers only write the engine, and `sync` brings the widgets to it.

const std = @import("std");
const raven = @import("raven");
const st = @import("state.zig");
const ext = @import("externs.zig");
const libc = @import("libc.zig");
const fns = @import("fns.zig");
const ui_math = @import("../ui_math.zig");
const layout_math = @import("../layout_math.zig");

const app = &st.app;

/// The strip's widgets and what they last showed.
const Strip = struct {
    row: raven.Rid = raven.R_INVALID_ID,
    name: raven.Rid = raven.R_INVALID_ID,
    arm: raven.Rid = raven.R_INVALID_ID,
    mute: raven.Rid = raven.R_INVALID_ID,
    solo: raven.Rid = raven.R_INVALID_ID,
    fader: raven.Rid = raven.R_INVALID_ID,
    meter: raven.Rid = raven.R_INVALID_ID,
    readout: raven.Rid = raven.R_INVALID_ID,
    master_group: raven.Rid = raven.R_INVALID_ID,
    master_fader: raven.Rid = raven.R_INVALID_ID,
    master_meter: raven.Rid = raven.R_INVALID_ID,
    master_readout: raven.Rid = raven.R_INVALID_ID,
    track: c_int = -1,
    armed: c_int = -1,
    muted: c_int = -1,
    soloed: c_int = -1,
    gain: f32 = -1.0,
    master: f32 = -1.0,
    name_text: [64]u8 = std.mem.zeroes([64]u8),
    master_shown: bool = true,
};

var strip: Strip = .{};

const NAME_WIDTH: f32 = 84.0;
const BUTTON_WIDTH: f32 = 28.0;
const BUTTON_HEIGHT: f32 = 24.0;
const FADER_WIDTH: f32 = 150.0;
const FADER_HEIGHT: f32 = 24.0;
const METER_WIDTH: f32 = 90.0;
const METER_HEIGHT: f32 = 10.0;
const READOUT_WIDTH: f32 = 64.0;
const MASTER_FADER_WIDTH: f32 = 100.0;
const MASTER_METER_WIDTH: f32 = 60.0;
const ROW_SPACING: f32 = 8.0;
const ROW_PADDING: f32 = 8.0;

fn selectedTrack() c_int {
    if (app.piano_track >= 0 and app.piano_track < st.SERIDIAN_TRACK_COUNT) return app.piano_track;
    return 0;
}

fn onArm(button: raven.Rid, user_data: ?*anyopaque) callconv(.c) void {
    _ = button;
    _ = user_data;
    const track = selectedTrack();
    ext.audio_engine_set_track_arm(app.engine, track, @intFromBool(ext.audio_engine_get_track_arm(app.engine, track) == 0));
}

fn onMute(button: raven.Rid, user_data: ?*anyopaque) callconv(.c) void {
    _ = button;
    _ = user_data;
    const track = selectedTrack();
    ext.audio_engine_set_track_mute(app.engine, track, @intFromBool(ext.audio_engine_get_track_mute(app.engine, track) == 0));
}

fn onSolo(button: raven.Rid, user_data: ?*anyopaque) callconv(.c) void {
    _ = button;
    _ = user_data;
    const track = selectedTrack();
    ext.audio_engine_set_track_solo(app.engine, track, @intFromBool(ext.audio_engine_get_track_solo(app.engine, track) == 0));
}

fn onGain(slider: raven.Rid, value: f32, user_data: ?*anyopaque) callconv(.c) void {
    _ = slider;
    _ = user_data;
    if (st.mixer_syncing != 0) return;
    ext.audio_engine_set_track_gain(app.engine, selectedTrack(), value);
}

fn onMasterGain(slider: raven.Rid, value: f32, user_data: ?*anyopaque) callconv(.c) void {
    _ = slider;
    _ = user_data;
    if (st.mixer_syncing != 0) return;
    app.master_gain = value;
    ext.audio_engine_set_master_gain(app.engine, value);
}

/// A horizontal level bar, green to red, with the peak tick; `meter` is the view it shows.
fn paintBar(painter: ?*raven.RPainter, width: f32, height: f32, meter: *const st.MeterView) void {
    const lit: f32 = if (meter.level < 0.001) 0.25 else 1.0;
    raven.Rdraw_rect(painter, 0.0, 0.0, width, height, 2.0, st.color_fader_track[0], st.color_fader_track[1], st.color_fader_track[2], 1.0);
    const level: f32 = libc.fminf(libc.fmaxf(meter.level, 0.0), 1.0);
    const bands = [3][2]f32{ .{ 0.0, 0.7 }, .{ 0.7, 0.9 }, .{ 0.9, 1.0 } };
    const colors = [3][3]f32{ .{ 0.180, 0.800, 0.443 }, .{ 1.000, 0.820, 0.200 }, .{ 1.000, 0.250, 0.250 } };
    for (bands, colors) |band, color| {
        const top = libc.fminf(level, band[1]);
        if (top <= band[0]) continue;
        raven.Rdraw_rect(painter, width * band[0], 1.0, width * (top - band[0]), height - 2.0, 0.0, color[0], color[1], color[2], lit);
    }
    if (meter.peak > 0.001) {
        const x = width * libc.fminf(meter.peak, 1.0);
        raven.Rdraw_rect(painter, x - 1.0, 0.0, 2.0, height, 0.0, 1.0, 1.0, 1.0, if (meter.level < 0.001) @as(f32, 0.35) else @as(f32, 0.95));
    }
    raven.Rdraw_rect_outline(painter, 0.0, 0.0, width, height, 2.0, 1.0, 0.19, 0.22, 0.25, 1.0);
}

fn paintTrackMeter(widget: raven.Rid, painter: ?*raven.RPainter, width: f32, height: f32, user_data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = user_data;
    paintBar(painter, width, height, &st.meter_views[@intCast(selectedTrack())]);
}

fn paintMasterMeter(widget: raven.Rid, painter: ?*raven.RPainter, width: f32, height: f32, user_data: ?*anyopaque) callconv(.c) void {
    _ = widget;
    _ = user_data;
    paintBar(painter, width, height, &st.meter_views[st.SERIDIAN_TRACK_COUNT]);
}

fn makeBar(width: f32, callback: raven.RPaintCallback) raven.Rid {
    const bar = raven.Rwidget_create(raven.R_WIDGET_CUSTOM);
    raven.Rcustom_set_paint_callback(bar, callback, null);
    raven.Rwidget_set_size(bar, width, METER_HEIGHT);
    raven.Rslot_set_valign(bar, raven.R_VALIGN_CENTER);
    return bar;
}

fn makeFader(width: f32, callback: raven.RSliderChangedCallback, value: f32, tooltip: [*c]const u8) raven.Rid {
    const slider = raven.Rwidget_create(raven.R_WIDGET_SLIDER);
    raven.Rslider_set_orientation(slider, raven.R_HORIZONTAL);
    raven.Rslider_set_range(slider, 0.0, 1.0);
    raven.Rslider_set_step(slider, 0.01);
    raven.Rslider_set_value(slider, value);
    raven.Rslider_set_changed_callback(slider, callback, null);
    raven.Rwidget_set_size(slider, width, FADER_HEIGHT);
    raven.Rwidget_set_tooltip(slider, tooltip);
    return slider;
}

fn makeReadout(tooltip: [*c]const u8) raven.Rid {
    const label = fns.make_label("", 12.0, &st.color_readout);
    raven.Rwidget_set_size(label, READOUT_WIDTH, -1.0);
    raven.Rslot_set_valign(label, raven.R_VALIGN_CENTER);
    raven.Rwidget_set_tooltip(label, tooltip);
    return label;
}

fn addToggle(row: raven.Rid, text: [*c]const u8, callback: raven.RButtonClickedCallback) raven.Rid {
    const button = fns.make_fixed_button(text, BUTTON_WIDTH, BUTTON_HEIGHT);
    raven.Rbutton_set_clicked_callback(button, callback, null);
    raven.Rslot_set_valign(button, raven.R_VALIGN_CENTER);
    _ = raven.Rwidget_add_child(row, button);
    return button;
}

/// Builds the strip: name, R M S, volume, level and readout of the selected track, then the master (dropped on a
/// narrow window), then the "Pop out" and "Full" buttons. Starts collapsed.
pub fn build(dock: [*c]st.MixerView) raven.Rid {
    _ = dock;
    const row = fns.make_row(ROW_SPACING);
    strip.name = fns.make_label("Track 1", 13.0, &st.color_readout);
    raven.Rwidget_set_size(strip.name, NAME_WIDTH, -1.0);
    raven.Rslot_set_valign(strip.name, raven.R_VALIGN_CENTER);
    raven.Rwidget_set_tooltip(strip.name, "The track the piano roll shows; click a track's lane or strip to change it");
    _ = raven.Rwidget_add_child(row, strip.name);
    strip.arm = addToggle(row, "R", &onArm);
    raven.Rwidget_set_tooltip(strip.arm, "Arm this track for recording");
    strip.mute = addToggle(row, "M", &onMute);
    raven.Rwidget_set_tooltip(strip.mute, "Mute this track");
    strip.solo = addToggle(row, "S", &onSolo);
    raven.Rwidget_set_tooltip(strip.solo, "Solo this track");
    strip.fader = makeFader(FADER_WIDTH, &onGain, 0.0, "Track volume");
    raven.Rslot_set_valign(strip.fader, raven.R_VALIGN_CENTER);
    _ = raven.Rwidget_add_child(row, strip.fader);
    strip.meter = makeBar(METER_WIDTH, &paintTrackMeter);
    raven.Rwidget_set_tooltip(strip.meter, "Track output level");
    _ = raven.Rwidget_add_child(row, strip.meter);
    strip.readout = makeReadout("Track volume in dB");
    _ = raven.Rwidget_add_child(row, strip.readout);

    const spacer = raven.Rwidget_create(raven.R_WIDGET_SPACER);
    raven.Rslot_set_fill(spacer, 1.0);
    _ = raven.Rwidget_add_child(row, spacer);

    const master = fns.make_row(ROW_SPACING);
    const master_label = fns.make_label("MASTER", 12.0, &st.accent_magenta);
    raven.Rslot_set_valign(master_label, raven.R_VALIGN_CENTER);
    _ = raven.Rwidget_add_child(master, master_label);
    strip.master_fader = makeFader(MASTER_FADER_WIDTH, &onMasterGain, app.master_gain, "Master output volume");
    raven.Rslot_set_valign(strip.master_fader, raven.R_VALIGN_CENTER);
    _ = raven.Rwidget_add_child(master, strip.master_fader);
    strip.master_meter = makeBar(MASTER_METER_WIDTH, &paintMasterMeter);
    raven.Rwidget_set_tooltip(strip.master_meter, "Master output level");
    _ = raven.Rwidget_add_child(master, strip.master_meter);
    strip.master_readout = makeReadout("Master volume in dB");
    _ = raven.Rwidget_add_child(master, strip.master_readout);
    strip.master_group = master;
    _ = raven.Rwidget_add_child(row, master);

    const pop = fns.add_button(row, "Pop out", &fns.on_mixer_toggle_button, null, raven.R_BUTTON_FLAT);
    raven.Rwidget_set_tooltip(pop, "Open the mixer in its own window (Ctrl+Shift+M)");
    raven.Rslot_set_valign(pop, raven.R_VALIGN_CENTER);
    const full = fns.add_button(row, "Full", &fns.on_mixer_compact_button, null, raven.R_BUTTON_FLAT);
    raven.Rwidget_set_tooltip(full, "Show the full channel strips (Ctrl+M cycles hidden, compact, full)");
    raven.Rslot_set_valign(full, raven.R_VALIGN_CENTER);

    const panel = fns.make_panel(row, ROW_PADDING);
    strip.row = panel;
    raven.Rwidget_set_visibility(panel, raven.R_COLLAPSED);
    return panel;
}

/// Brings the strip in line with the engine and the window width: follows the track the piano roll shows, restyles
/// the toggles and moves the faders and readouts that changed. Cheap when nothing did.
pub fn sync(window_width: f32) void {
    if (strip.row == raven.R_INVALID_ID) return;
    if (raven.Rwidget_get_visibility(strip.row) != raven.R_VISIBLE) return;
    const track = selectedTrack();
    st.mixer_syncing += 1;
    defer st.mixer_syncing -= 1;

    var fallback: [16]u8 = undefined;
    const name = fns.track_display_name(track, &fallback, fallback.len);
    if (track != strip.track or libc.strcmp(&strip.name_text, name) != 0) {
        _ = libc.snprintf(&strip.name_text, strip.name_text.len, "%s", name);
        raven.Rlabel_set_text(strip.name, &strip.name_text);
    }
    const armed: c_int = @intFromBool(ext.audio_engine_get_track_arm(app.engine, track) != 0);
    if (track != strip.track or armed != strip.armed) {
        strip.armed = armed;
        fns.style_toggle_button(strip.arm, armed, &st.color_record_red);
    }
    const muted: c_int = @intFromBool(ext.audio_engine_get_track_mute(app.engine, track) != 0);
    if (track != strip.track or muted != strip.muted) {
        strip.muted = muted;
        fns.style_toggle_button(strip.mute, muted, &st.color_mute_amber);
    }
    const soloed: c_int = @intFromBool(ext.audio_engine_get_track_solo(app.engine, track) != 0);
    if (track != strip.track or soloed != strip.soloed) {
        strip.soloed = soloed;
        fns.style_toggle_button(strip.solo, soloed, &st.color_solo_lime);
    }
    const gain = ext.audio_engine_get_track_gain(app.engine, track);
    if (track != strip.track or gain != strip.gain) {
        strip.gain = gain;
        raven.Rslider_set_value(strip.fader, gain);
        var text: [24]u8 = undefined;
        ui_math.ui_format_gain(gain, &text, text.len);
        raven.Rlabel_set_text(strip.readout, &text);
    }
    if (app.master_gain != strip.master) {
        strip.master = app.master_gain;
        raven.Rslider_set_value(strip.master_fader, app.master_gain);
        var text: [24]u8 = undefined;
        ui_math.ui_format_gain(app.master_gain, &text, text.len);
        raven.Rlabel_set_text(strip.master_readout, &text);
    }
    strip.track = track;

    const wants_master = layout_math.compactDockShowsMaster(window_width);
    if (wants_master != strip.master_shown) {
        strip.master_shown = wants_master;
        raven.Rwidget_set_visibility(strip.master_group, if (wants_master) raven.R_VISIBLE else raven.R_COLLAPSED);
    }
    raven.Rwidget_invalidate(strip.meter);
    raven.Rwidget_invalidate(strip.master_meter);
}

/// The root widget of the strip, collapsed unless the compact dock is shown.
pub fn root() raven.Rid {
    return strip.row;
}
