// Translated to Zig from vendor/raven/examples/animations/main.c (Raven, Apache-2.0). Modified by Seridian: C11 → Zig translation.
//
// Raven example - animations
// Everything that moves, and how to ask for it.
//
//   transitions   Appear="FlyUp" in XML (animations.xml), or from C:
//                 Rwidget_set_transition (each time the widget appears) and
//                 Rwidget_play_transition (once, now)
//   springs       RSpring + Rdraw_spring in a custom widget: a value that is
//                 pulled to its target and may run past it; Rspring_kick
//                 pushes it
//   island        a pill at the top of the window that unfolds
//                 (Risland_expand_for to tell something, then fold back)
//   tuning        Rset_animation_speed, Rset_animations_enabled
//
// The controls animate by themselves (press a button, flip the switch): that
// needs no code at all.

const std = @import("std");
const raven = @import("raven");
const example = @import("example");

pub const panic = example.panic;

// (#ifndef RAVEN_EXAMPLE_DIR / #define RAVEN_EXAMPLE_DIR ".": the module `example` always defines it.)

const MAX_CARDS = 40;

var app = std.mem.zeroes(struct {
    window: raven.Rid,
    card: raven.Rid,
    card_title: raven.Rid,
    cards: raven.Rid,
    island: raven.Rid,
    island_count: raven.Rid,
    springs: raven.Rid,
    card_ids: [MAX_CARDS]raven.Rid,
    card_count: c_int,
    next_card: c_int,
    // the springs playground: one spring per kind of motion, all pulled to the pointer
    spring: [4]raven.RSpring,
    glow: [4]raven.RSpring,
    target: f32,
    inside: c_int,
});

const Transition = struct { name: [*:0]const u8, transition: raven.RTransition };
const g_transitions = [_]Transition{
    .{ .name = "Fade", .transition = raven.R_TRANSITION_FADE },            .{ .name = "Pop", .transition = raven.R_TRANSITION_POP },
    .{ .name = "Zoom", .transition = raven.R_TRANSITION_ZOOM },            .{ .name = "FlyUp", .transition = raven.R_TRANSITION_FLY_UP },
    .{ .name = "FlyDown", .transition = raven.R_TRANSITION_FLY_DOWN },     .{ .name = "FlyLeft", .transition = raven.R_TRANSITION_FLY_LEFT },
    .{ .name = "FlyRight", .transition = raven.R_TRANSITION_FLY_RIGHT },   .{ .name = "Drop", .transition = raven.R_TRANSITION_DROP },
    .{ .name = "SlideLeft", .transition = raven.R_TRANSITION_SLIDE_LEFT },
};
const TRANSITION_COUNT = g_transitions.len;

// ---------------------------------------------------------------------------
//  Transitions
// ---------------------------------------------------------------------------

fn action_play(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    const name: [*c]const u8 = action + 5;
    _ = sender;
    _ = user_data;
    if (example.strcmp(name, "all") == 0) {
        // every card of the list arrives again, one after the other
        var i: usize = 0;
        while (i < @as(usize, @intCast(app.card_count))) : (i += 1) {
            raven.Rwidget_play_transition(app.card_ids[i], g_transitions[(i + 1) % TRANSITION_COUNT].transition, 0.06 * @as(f32, @floatFromInt(i)));
        }
        raven.Rwidget_play_transition(app.card, raven.R_TRANSITION_DROP, 0.0);
        raven.Rlabel_set_text(app.card_title, "Drop");
        return;
    }
    for (g_transitions) |entry| {
        if (example.strcmp(entry.name, name) != 0) continue;
        raven.Rlabel_set_text(app.card_title, name);
        raven.Rwidget_play_transition(app.card, entry.transition, 0.0);
    }
}

// ---------------------------------------------------------------------------
//  Cards that come and go
// ---------------------------------------------------------------------------

fn update_count() void {
    var text: [32]u8 = undefined;
    _ = example.snprintf(&text, text.len, "%d card%s", app.card_count, @as([*c]const u8, if (app.card_count == 1) "" else "s"));
    raven.Rlabel_set_text(app.island_count, &text);
}

fn add_card(delay: f32) void {
    const colors = [6][*:0]const u8{ "#F76B15", "#46A758", "#D6409F", "#05A2C2", "#8E4EC6", "#E5484D" };
    var title: [32]u8 = undefined;
    if (app.card_count >= MAX_CARDS) return;
    const card = raven.Rwidget_create(raven.R_WIDGET_BORDER);
    _ = raven.Rwidget_set_attribute(card, "Padding", "12");
    _ = raven.Rwidget_set_attribute(card, "CornerRadius", "14");
    _ = raven.Rwidget_set_attribute(card, "Background", colors[@intCast(@rem(app.next_card, 6))]);
    app.next_card += 1;
    _ = example.snprintf(&title, title.len, "Card %d", app.next_card);
    const label = raven.Rwidget_add_child(card, raven.Rlabel_create(&title));
    raven.Rlabel_set_color(label, 1.0, 1.0, 1.0, 1.0);
    // it pops in each time it appears: now, and again if its panel is hidden and shown
    raven.Rwidget_set_transition(card, raven.R_TRANSITION_POP, delay);
    _ = raven.Rwidget_add_child(app.cards, card);
    app.card_ids[@intCast(app.card_count)] = card;
    app.card_count += 1;
    update_count();
}

fn action_cards(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    _ = sender;
    _ = user_data;
    if (example.strcmp(action, "cards.add") == 0) {
        add_card(0.0);
    } else if (app.card_count > 0) {
        app.card_count -= 1;
        raven.Rwidget_destroy(app.card_ids[@intCast(app.card_count)]);
        update_count();
    }
    // the island says it, then folds back by itself
    raven.Risland_expand_for(app.island, 1.6);
}

// ---------------------------------------------------------------------------
//  Springs: a custom widget
// ---------------------------------------------------------------------------

fn paint_springs(widget: raven.Rid, painter: ?*raven.RPainter, width: f32, height: f32, user_data: ?*anyopaque) callconv(.c) void {
    const names = [4][*:0]const u8{ "Snappy", "Smooth", "Bouncy", "Wobbly" };
    const motions = [4]raven.RMotion{ raven.R_MOTION_SNAPPY, raven.R_MOTION_SMOOTH, raven.R_MOTION_BOUNCY, raven.R_MOTION_WOBBLY };
    const colors = [4][3]f32{ .{ 0.23, 0.51, 0.96 }, .{ 0.27, 0.65, 0.35 }, .{ 0.97, 0.42, 0.08 }, .{ 0.84, 0.25, 0.62 } };
    const label: f32 = 70.0;
    const row: f32 = height / 4.0;
    var r: f32 = undefined;
    var g: f32 = undefined;
    var b: f32 = undefined;
    var a: f32 = undefined;
    _ = widget;
    _ = user_data;
    raven.Rtheme_get_color(raven.R_COLOR_TEXT, &r, &g, &b, &a);
    var i: usize = 0;
    while (i < 4) : (i += 1) {
        const y = row * (@as(f32, @floatFromInt(i)) + 0.5);
        const track = width - label - 16.0;
        // the same target for the four: only the way they get there differs
        const x = label + 8.0 + raven.Rdraw_spring(painter, &app.spring[i], app.target * track, motions[i]);
        const glow = raven.Rdraw_spring(painter, &app.glow[i], if (app.inside != 0) 1.0 else 0.0, raven.R_MOTION_BOUNCY);
        raven.Rdraw_text(painter, raven.R_INVALID_ID, 0.0, 0.0, y - 9.0, names[i], r, g, b, 0.8);
        raven.Rdraw_rect(painter, label, y - 2.0, track + 16.0, 4.0, 2.0, r, g, b, 0.12);
        raven.Rdraw_circle(painter, x, y, 9.0 + 5.0 * glow, colors[i][0], colors[i][1], colors[i][2], 0.25);
        raven.Rdraw_circle(painter, x, y, 8.0, colors[i][0], colors[i][1], colors[i][2], 1.0);
    }
}

fn springs_event(widget: raven.Rid, event: [*c]const raven.REvent, user_data: ?*anyopaque) callconv(.c) c_int {
    var x: f32 = undefined;
    var y: f32 = undefined;
    var width: f32 = undefined;
    var height: f32 = undefined;
    _ = user_data;
    raven.Rwidget_get_rect(widget, &x, &y, &width, &height);
    switch (event.*.type) {
        raven.R_EVENT_MOUSE_MOVE => {
            app.inside = raven.R_TRUE;
            app.target = (event.*.local_x - 78.0) / (width - 86.0);
            if (app.target < 0.0) app.target = 0.0;
            if (app.target > 1.0) app.target = 1.0;
            raven.Rwidget_invalidate(widget);
            return raven.R_TRUE;
        },
        raven.R_EVENT_MOUSE_LEAVE => {
            app.inside = raven.R_FALSE;
            raven.Rwidget_invalidate(widget);
            return raven.R_FALSE;
        },
        raven.R_EVENT_MOUSE_DOWN => {
            // a push to the right: each spring comes back in its own way
            for (&app.spring) |*spring| raven.Rspring_kick(spring, 1400.0);
            raven.Rwidget_invalidate(widget);
            return raven.R_TRUE;
        },
        else => return raven.R_FALSE,
    }
}

// ---------------------------------------------------------------------------
//  Tuning
// ---------------------------------------------------------------------------

fn action_motion(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    _ = user_data;
    if (example.strcmp(action, "motion.speed") == 0) {
        var text: [16]u8 = undefined;
        const speed = raven.Rslider_get_value(sender);
        raven.Rset_animation_speed(speed);
        _ = example.snprintf(&text, text.len, "%.1fx", @as(f64, speed));
        raven.Rlabel_set_text(raven.Rwidget_find(app.window, "speed.value"), &text);
    } else {
        // for the users who ask their system for less motion
        raven.Rset_animations_enabled(@intFromBool(raven.Rcheckbox_is_checked(sender) == 0));
    }
}

export fn main() c_int {
    var action: [32]u8 = undefined;

    if (example.example_init("animations") == 0) return 1;

    for (g_transitions) |entry| {
        _ = example.snprintf(&action, action.len, "play.%s", entry.name);
        raven.Raction_bind(&action, action_play, null);
    }
    raven.Raction_bind("play.all", action_play, null);
    raven.Raction_bind("cards.add", action_cards, null);
    raven.Raction_bind("cards.remove", action_cards, null);
    raven.Raction_bind("motion.speed", action_motion, null);
    raven.Raction_bind("motion.reduce", action_motion, null);

    app.window = raven.Rwindow_create_from_xml_file(example.RAVEN_EXAMPLE_DIR ++ "/animations.xml");
    if (app.window == raven.R_INVALID_ID) {
        raven.Rshutdown();
        return 1;
    }
    app.card = raven.Rwidget_find(app.window, "card");
    app.card_title = raven.Rwidget_find(app.window, "card.title");
    app.cards = raven.Rwidget_find(app.window, "cards");
    app.island = raven.Rwidget_find(app.window, "island");
    app.island_count = raven.Rwidget_find(app.window, "island.count");
    app.springs = raven.Rwidget_find(app.window, "springs");
    app.target = 0.5;

    raven.Rcustom_set_paint_callback(app.springs, paint_springs, null);
    raven.Rwidget_set_event_callback(app.springs, springs_event, null);
    // the first cards arrive one after the other
    var i: usize = 0;
    while (i < 3) : (i += 1) add_card(0.35 + 0.08 * @as(f32, @floatFromInt(i)));
    raven.Rwidget_set_transition(app.card, raven.R_TRANSITION_POP, 0.3);

    if (example.example_automated(app.window) == 0) {
        while (raven.Rwait_frame(-1.0) != 0) {}
    }
    raven.Rshutdown();
    return 0;
}
