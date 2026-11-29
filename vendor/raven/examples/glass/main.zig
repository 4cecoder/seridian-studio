// Translated to Zig from vendor/raven/examples/glass/main.c (Raven, Apache-2.0). Modified by Seridian: C11 → Zig translation.
//
// Raven example - glass
// The glass themes: translucent controls that blur and refract what is
// behind them, floating panels, animated switches and sliders.
//
// Two things are needed to get this look:
//
//   Rtheme_apply(R_THEME_GLASS_DARK);      every control becomes glass
//   <Border Material="FrostedGlass" ...>   a panel of glass: clear (Glass),
//                                          frosted or tinted (glass.xml)
//
// Glass shows what is behind it, so it needs something to show: the theme
// gives the window a soft colored wallpaper, replaced with
// Rwindow_set_background, and here a page of colored cards scrolls under
// the floating bars.

const std = @import("std");
const raven = @import("raven");
const example = @import("example");

pub const panic = example.panic;

// (#ifndef RAVEN_EXAMPLE_DIR / #define RAVEN_EXAMPLE_DIR ".": the module `example` always defines it.)

const CARD_COUNT = 9;
const CARD_SIZE = 96;

var app = std.mem.zeroes(struct {
    window: raven.Rid,
    page: raven.Rid,
    play: raven.Rid,
    position: raven.Rid,
    time: raven.Rid,
    progress: raven.Rid,
    menu: raven.Rid,
    playing: c_int,
    seconds: f64,
});

const g_card_titles = [CARD_COUNT][*:0]const u8{
    "Sunrise", "Deep water", "Citrus", "Orchid", "Glacier", "Ember", "Meadow", "Dusk", "Coral",
};

// A small picture for a card: two colors melted together with a bright spot.
fn card_texture(index: usize) raven.Rid {
    const colors = [CARD_COUNT][6]f32{
        .{ 1.00, 0.60, 0.20, 0.95, 0.20, 0.45 }, .{ 0.05, 0.30, 0.75, 0.10, 0.80, 0.85 },
        .{ 0.98, 0.85, 0.15, 0.40, 0.85, 0.25 }, .{ 0.65, 0.25, 0.90, 0.98, 0.45, 0.75 },
        .{ 0.55, 0.85, 1.00, 0.20, 0.35, 0.80 }, .{ 0.90, 0.20, 0.10, 1.00, 0.70, 0.15 },
        .{ 0.20, 0.70, 0.35, 0.75, 0.95, 0.45 }, .{ 0.25, 0.15, 0.55, 0.95, 0.45, 0.35 },
        .{ 1.00, 0.45, 0.40, 1.00, 0.80, 0.60 },
    };
    const S = struct {
        var pixels: [CARD_SIZE * CARD_SIZE * 4]u8 = undefined;
    };
    const c = &colors[index];
    const index_f: f32 = @floatFromInt(index);

    var y: usize = 0;
    while (y < CARD_SIZE) : (y += 1) {
        var x: usize = 0;
        while (x < CARD_SIZE) : (x += 1) {
            const u: f32 = @as(f32, @floatFromInt(x)) / (CARD_SIZE - 1);
            const v: f32 = @as(f32, @floatFromInt(y)) / (CARD_SIZE - 1);
            // a diagonal blend, bent by a wave so that no two cards look alike
            var t: f32 = 0.5 * (u + v) + 0.18 * @sin(u * 5.0 + index_f) * @cos(v * 4.0 - index_f * 0.7);
            const du = u - 0.72;
            const dv = v - 0.28;
            const spot = @exp(-(du * du + dv * dv) * 9.0) * 0.45;
            const out = S.pixels[(y * CARD_SIZE + x) * 4 ..][0..4];
            t = if (t < 0.0) 0.0 else (if (t > 1.0) 1.0 else t);
            var k: usize = 0;
            while (k < 3) : (k += 1) {
                const value = c[k] + (c[k + 3] - c[k]) * t + spot;
                out[k] = @intFromFloat(255.0 * (if (value > 1.0) 1.0 else value));
            }
            out[3] = 255;
        }
    }
    return raven.Rtexture_create_from_pixels(&S.pixels, CARD_SIZE, CARD_SIZE);
}

// A card: a picture with rounded corners and its title on a chip of glass.
fn add_card(grid: raven.Rid, index: usize) void {
    const card = raven.Rwidget_add_child(grid, raven.Rwidget_create(raven.R_WIDGET_OVERLAY));
    const image = raven.Rwidget_add_child(card, raven.Rwidget_create(raven.R_WIDGET_IMAGE));
    const chip = raven.Rwidget_add_child(card, raven.Rwidget_create(raven.R_WIDGET_BORDER));
    const title = raven.Rwidget_add_child(chip, raven.Rlabel_create(g_card_titles[index]));

    raven.Rimage_set_texture(image, card_texture(index));
    raven.Rimage_set_stretch(image, raven.R_STRETCH_COVER);
    raven.Rimage_set_corner_radius(image, 24.0);

    raven.Rborder_set_material(chip, raven.R_MATERIAL_GLASS);
    raven.Rborder_set_corner_radius(chip, 100.0, 100.0, 100.0, 100.0);
    raven.Rborder_set_padding(chip, 14.0, 6.0, 14.0, 6.0);
    raven.Rslot_set_halign(chip, raven.R_HALIGN_LEFT);
    raven.Rslot_set_valign(chip, raven.R_VALIGN_BOTTOM);
    raven.Rslot_set_padding(chip, 12.0, 0.0, 0.0, 12.0);
    _ = title;

    // the cards pop in one after the other
    raven.Rwidget_set_transition(card, raven.R_TRANSITION_POP, 0.30 + 0.06 * @as(f32, @floatFromInt(index)));
}

fn on_action(sender: raven.Rid, action: [*c]const u8, user_data: ?*anyopaque) callconv(.c) void {
    _ = user_data;
    if (example.strcmp(action, "theme.toggle") == 0) {
        raven.Rtheme_apply(if (raven.Rcheckbox_is_checked(sender) != 0) raven.R_THEME_GLASS_DARK else raven.R_THEME_GLASS_LIGHT);
    } else if (example.strcmp(action, "player.toggle") == 0) {
        app.playing = @intFromBool(app.playing == 0);
        raven.Rbutton_set_text(app.play, if (app.playing != 0) "Pause" else "Play");
    } else if (example.strcmp(action, "menu.open") == 0) {
        // a menu is a popup of glass: it opens under the button
        var x: f32 = undefined;
        var y: f32 = undefined;
        var width: f32 = undefined;
        var height: f32 = undefined;
        raven.Rwidget_get_rect(sender, &x, &y, &width, &height);
        raven.Rmenu_open(app.menu, app.window, x, y + height + 8.0);
    } else if (example.strcmp(action, "app.quit") == 0) {
        raven.Rquit(0);
    }
}

// Called once per frame: the player advances while it plays.
fn on_frame(delta_seconds: f64, user_data: ?*anyopaque) callconv(.c) void {
    var text: [16]u8 = undefined;
    _ = user_data;
    if (app.playing == 0 or raven.Rwindow_is_valid(app.window) == 0) return;
    app.seconds += delta_seconds;
    if (app.seconds > 240.0) app.seconds = 0.0;
    const total: c_int = @intFromFloat(app.seconds);
    _ = example.snprintf(&text, text.len, "%d:%02d", @divTrunc(total, 60), @rem(total, 60));
    raven.Rlabel_set_text(app.time, &text);
    raven.Rslider_set_value(app.position, @floatCast(app.seconds / 240.0));
    raven.Rprogress_bar_set_value(app.progress, @floatCast(app.seconds / 240.0));
}

export fn main(argc: c_int, argv: [*c][*c]u8) c_int {
    // "raven_glass light" starts with the light glass
    const light = argc > 1 and example.strcmp(argv[1], "light") == 0;

    if (example.example_init("glass") == 0) return 1;

    // before the window is built: sizes depend on the metrics of the theme
    raven.Rtheme_apply(if (light) raven.R_THEME_GLASS_LIGHT else raven.R_THEME_GLASS_DARK);

    app.window = raven.Rwindow_create_from_xml_file(example.RAVEN_EXAMPLE_DIR ++ "/glass.xml");
    if (app.window == raven.R_INVALID_ID) {
        raven.Rshutdown();
        return 1;
    }
    app.page = raven.Rwidget_find(app.window, "page");
    app.play = raven.Rwidget_find(app.window, "play");
    app.position = raven.Rwidget_find(app.window, "position");
    app.time = raven.Rwidget_find(app.window, "time");
    app.progress = raven.Rwidget_find(app.window, "progress");
    raven.Rcheckbox_set_checked(raven.Rwidget_find(app.window, "dark"), @intFromBool(!light));
    app.playing = 1;
    app.seconds = 84.0;

    const grid = raven.Rwidget_find(app.window, "cards");
    var i: usize = 0;
    while (i < CARD_COUNT) : (i += 1) add_card(grid, i);

    // the menu of the "More" button
    app.menu = raven.Rwidget_create(raven.R_WIDGET_MENU);
    _ = raven.Rmenu_add_item(app.menu, "Add to library");
    _ = raven.Rmenu_add_item(app.menu, "Add to a playlist");
    var item = raven.Rmenu_add_item(app.menu, "Lossless audio");
    raven.Rmenu_item_set_checkable(item, raven.R_TRUE);
    raven.Rmenu_item_set_checked(item, raven.R_TRUE);
    _ = raven.Rmenu_add_separator(app.menu);
    item = raven.Rmenu_add_item(app.menu, "Quit");
    raven.Rmenu_item_set_shortcut(item, raven.R_KEY_Q, raven.R_MOD_CTRL);
    raven.Rwidget_set_action(item, "app.quit");

    raven.Raction_set_default_handler(on_action, null);
    raven.Rset_frame_callback(on_frame, null);
    // the player moves: keep producing frames
    raven.Rwindow_set_continuous_redraw(app.window, raven.R_TRUE);

    // the loop belongs to the application: Raven draws one frame per call,
    // and Rwait_frame sleeps until there is something to draw
    if (example.example_automated(app.window) == 0) {
        while (raven.Rwait_frame(-1.0) != 0) {}
    }

    raven.Rshutdown();
    return 0;
}
