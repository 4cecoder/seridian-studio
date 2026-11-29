// Translated to Zig from vendor/raven/examples/studio/main.c (Raven, Apache-2.0). Modified by Seridian: C11 → Zig translation.
//
// Raven example - studio
// The widgets of creative tools: NodeGraph, Timeline, ColorPicker.
//
//   Rnode_graph_set_connect_callback   the application decides which links are allowed
//                                      (here: none that makes a loop)
//   Rnode_graph_set_selection_callback what is selected, to show it elsewhere
//   Rnode_graph_add_node / add_input   nodes built from code, with any widget inside
//   Rtimeline_set_time_callback        the playhead, scrubbed or playing
//   Rcolor_picker_...                  a color, given to the selected nodes
//
// studio.xml is watched while the example runs (live reload): edit it, save,
// and the window follows.

const std = @import("std");
const raven = @import("raven");
const example = @import("example");

pub const panic = example.panic;

// (#ifndef RAVEN_EXAMPLE_DIR / #define RAVEN_EXAMPLE_DIR ".": the module `example` always defines it.)

var app = std.mem.zeroes(struct {
    window: raven.Rid,
    graph: raven.Rid,
    timeline: raven.Rid,
    tint: raven.Rid,
    selected: raven.Rid,
    time: raven.Rid,
    play: raven.Rid,
    added: c_int,
});

// Widgets are found again after a reload: the file may have replaced them.
fn find_widgets() void {
    app.graph = raven.Rwidget_find(app.window, "graph");
    app.timeline = raven.Rwidget_find(app.window, "timeline");
    app.tint = raven.Rwidget_find(app.window, "tint");
    app.selected = raven.Rwidget_find(app.window, "selected");
    app.time = raven.Rwidget_find(app.window, "time");
    app.play = raven.Rwidget_find(app.window, "play");
}

// ---- the graph ----

// Does a path of links lead from `node` to `target`?
fn reaches(graph: raven.Rid, node: c_int, target: c_int, depth: c_int) c_int {
    if (node == target) return raven.R_TRUE;
    if (depth > 64) return raven.R_FALSE;
    var i: c_int = 0;
    while (true) : (i += 1) {
        const output = raven.Rnode_graph_get_output(graph, node, i);
        if (output == 0) break;
        var k: c_int = 0;
        while (k < raven.Rnode_graph_get_link_count(graph)) : (k += 1) {
            const link = raven.Rnode_graph_get_link(graph, k);
            if (raven.Rnode_graph_get_link_output(graph, link) != output) continue;
            if (reaches(graph, raven.Rnode_graph_get_pin_node(graph, raven.Rnode_graph_get_link_input(graph, link)), target, depth + 1) != 0) return raven.R_TRUE;
        }
    }
    return raven.R_FALSE;
}

// A link is allowed unless what it feeds already feeds where it comes from.
fn on_connect(graph: raven.Rid, output_pin: c_int, input_pin: c_int, user_data: ?*anyopaque) callconv(.c) c_int {
    _ = user_data;
    return @intFromBool(reaches(graph, raven.Rnode_graph_get_pin_node(graph, input_pin), raven.Rnode_graph_get_pin_node(graph, output_pin), 0) == 0);
}

fn on_selection(graph: raven.Rid, node: c_int, user_data: ?*anyopaque) callconv(.c) void {
    var text: [160]u8 = undefined;
    const count = raven.Rnode_graph_get_selection_count(graph);
    _ = node;
    _ = user_data;
    if (count == 0) {
        _ = example.snprintf(&text, text.len, "No node selected");
    } else if (count == 1) {
        _ = example.snprintf(&text, text.len, "%.100s", raven.Rnode_graph_get_node_title(graph, raven.Rnode_graph_get_selected_node(graph, 0)));
    } else {
        _ = example.snprintf(&text, text.len, "%d nodes selected", count);
    }
    raven.Rlabel_set_text(app.selected, &text);
}

// Without this callback the Delete key would only remove links.
fn on_removed(graph: raven.Rid, node: c_int, user_data: ?*anyopaque) callconv(.c) void {
    _ = graph;
    _ = node;
    _ = user_data;
}

fn action_tint(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    var r: f32 = undefined;
    var g: f32 = undefined;
    var b: f32 = undefined;
    var a: f32 = undefined;
    _ = action;
    _ = user_data;
    raven.Rcolor_picker_get_color(sender, &r, &g, &b, &a);
    var i: c_int = 0;
    while (i < raven.Rnode_graph_get_selection_count(app.graph)) : (i += 1) {
        raven.Rnode_graph_set_node_color(app.graph, raven.Rnode_graph_get_selected_node(app.graph, i), r, g, b);
    }
}

// A node made from code: pins, and a widget inside it.
fn action_add(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    var title: [32]u8 = undefined;
    var x: f32 = undefined;
    var y: f32 = undefined;
    var zoom: f32 = undefined;
    _ = sender;
    _ = action;
    _ = user_data;
    raven.Rnode_graph_get_view(app.graph, &x, &y, &zoom);
    app.added += 1;
    _ = example.snprintf(&title, title.len, "Remap %d", app.added);
    const offset: f32 = @floatFromInt(@rem(app.added, 5));
    const node = raven.Rnode_graph_add_node(app.graph, &title, x - 70.0 + offset * 24.0, y - 50.0 + offset * 24.0);
    _ = raven.Rnode_graph_add_input(app.graph, node, "Value", "number");
    _ = raven.Rnode_graph_add_output(app.graph, node, "Result", "number");
    raven.Rnode_graph_set_node_color(app.graph, node, 0.39, 0.82, 1.0);
    const knob = raven.Rwidget_create(raven.R_WIDGET_SLIDER);
    raven.Rslider_set_value(knob, 0.5);
    raven.Rwidget_set_size(knob, 150.0, -1.0);
    raven.Rnode_graph_set_node_content(app.graph, node, knob);
    raven.Rnode_graph_select_node(app.graph, node, raven.R_FALSE);
    on_selection(app.graph, node, null);
}

fn action_frame(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    _ = sender;
    _ = action;
    _ = user_data;
    raven.Rnode_graph_frame_all(app.graph);
}

// ---- the timeline ----

fn on_time(timeline: raven.Rid, seconds: f64, user_data: ?*anyopaque) callconv(.c) void {
    var text: [32]u8 = undefined;
    const whole: c_int = @intFromFloat(seconds);
    const frame: c_int = @intFromFloat((seconds - @as(f64, @floatFromInt(whole))) * raven.Rtimeline_get_frame_rate(timeline) + 0.5);
    _ = user_data;
    _ = example.snprintf(&text, text.len, "%d:%02d:%02d", @divTrunc(whole, 60), @rem(whole, 60), frame);
    raven.Rlabel_set_text(app.time, &text);
}

fn action_play(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    const playing: c_int = @intFromBool(raven.Rtimeline_is_playing(app.timeline) == 0);
    _ = sender;
    _ = action;
    _ = user_data;
    if (playing != 0 and raven.Rtimeline_get_time(app.timeline) >= raven.Rtimeline_get_duration(app.timeline)) raven.Rtimeline_set_time(app.timeline, 0.0);
    raven.Rtimeline_set_playing(app.timeline, playing);
    raven.Rbutton_set_text(app.play, if (playing != 0) "Pause" else "Play");
}

// ---- the rest ----

fn action_theme(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    const themes = [4]raven.RTheme{ raven.R_THEME_DARK, raven.R_THEME_LIGHT, raven.R_THEME_GLASS_DARK, raven.R_THEME_GLASS_LIGHT };
    const index = raven.Rcombo_box_get_selected(sender);
    _ = action;
    _ = user_data;
    if (index >= 0 and index < 4) raven.Rtheme_apply(themes[@intCast(index)]);
}

fn connect_widgets() void {
    find_widgets();
    raven.Rnode_graph_set_connect_callback(app.graph, on_connect, null);
    raven.Rnode_graph_set_selection_callback(app.graph, on_selection, null);
    raven.Rnode_graph_set_removed_callback(app.graph, on_removed, null);
    raven.Rtimeline_set_time_callback(app.timeline, on_time, null);
    raven.Rtimeline_set_loop(app.timeline, raven.R_TRUE);
    on_time(app.timeline, raven.Rtimeline_get_time(app.timeline), null);
}

// The file changed and the window followed: widgets that were replaced need their callbacks again.
fn on_reload(path: [*c]const u8, ok: c_int, user_data: ?*anyopaque) callconv(.c) void {
    _ = path;
    _ = user_data;
    if (ok != 0) connect_widgets();
}

export fn main() c_int {
    const theme: [*c]const u8 = example.getenv("RAVEN_EXAMPLE_THEME");
    if (example.example_init("Raven studio") == 0) return 1;
    raven.Rtheme_apply(raven.R_THEME_DARK);

    raven.Raction_bind("studio.tint", action_tint, null);
    raven.Raction_bind("studio.add", action_add, null);
    raven.Raction_bind("studio.frame", action_frame, null);
    raven.Raction_bind("studio.play", action_play, null);
    raven.Raction_bind("studio.theme", action_theme, null);

    app.window = raven.Rwindow_create_from_xml_file(example.RAVEN_EXAMPLE_DIR ++ "/studio.xml");
    if (app.window == raven.R_INVALID_ID) {
        raven.Rshutdown();
        return 1;
    }
    connect_widgets();
    raven.Rxml_set_reload_callback(on_reload, null);
    // (for the pictures of the documentation: RAVEN_EXAMPLE_THEME=2 starts with the third theme)
    if (theme != null) {
        const combo = raven.Rwidget_find(app.window, "theme");
        raven.Rcombo_box_set_selected(combo, example.atoi(theme));
        action_theme(combo, "studio.theme", null);
    }
    raven.Rwindow_show(app.window);

    if (example.example_automated(app.window) == 0) {
        while (raven.Rwait_frame(-1.0) != 0) {}
    }
    raven.Rshutdown();
    return raven.Rget_exit_code();
}
