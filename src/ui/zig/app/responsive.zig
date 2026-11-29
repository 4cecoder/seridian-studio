//! Responsive rows: the header and the transport decide, from the window width, which items stay, shrink to a short
//! form or move into a "More" menu, so nothing is clipped at the right edge (QA U14). The decision is
//! responsive_math.plan (tested for 760 to 2560 wide); this file measures the items, applies the forms and opens the
//! menu. Not part of the C translation.

const std = @import("std");
const raven = @import("raven");
const st = @import("state.zig");
const fns = @import("fns.zig");
const math = @import("../responsive_math.zig");

const app = &st.app;

/// Left plus right padding of the window's root column (control.zig: 14 and 14).
pub const WINDOW_PADDING: f32 = 28.0;
/// Left plus right padding inside the header panel (build_header: 12) and the transport panel (build_transport: 10).
pub const HEADER_PANEL_PADDING: f32 = 24.0;
pub const TRANSPORT_PANEL_PADDING: f32 = 20.0;
/// Slack added to a measured text so anti-aliased edges are not cut.
const TEXT_SLACK: f32 = 2.0;
/// The longest a session name may take on the header before it is clipped inside its own box.
pub const SESSION_NAME_MAX_WIDTH: f32 = 220.0;

/// Called with the form an item takes, for items that change more than their visibility (a short text, a smaller size).
pub const ApplyFn = *const fn (form: math.Form) void;

/// One item of a row. `widget` is shown or collapsed; `full` and `compact` are its widths.
pub const Spec = struct {
    widget: raven.Rid,
    full: f32,
    compact: f32,
    shed: u8,
    leaves: bool = true,
    /// What the menu line says; null for a label, whose text is used.
    menu_text: ?[*:0]const u8 = null,
    /// A button's handler: the menu line runs it. Null makes the line informational (disabled).
    click: ?raven.RButtonClickedCallback = null,
    data: ?*anyopaque = null,
    apply: ?ApplyFn = null,
    /// The label whose text the menu line shows when `menu_text` is null (default: `widget` itself).
    text_source: raven.Rid = raven.R_INVALID_ID,
    /// A label: its width follows its text (capped at `max_width`) every frame.
    label_size: f32 = 0.0,
    max_width: f32 = 0.0,
};

const Entry = struct {
    spec: Spec,
};

pub const Row = struct {
    entries: [math.max_items]Entry = undefined,
    count: usize = 0,
    gap: f32,
    extra: f32,
    panel_padding: f32,
    more_button: raven.Rid = raven.R_INVALID_ID,
    more_menu: raven.Rid = raven.R_INVALID_ID,
    more_width: f32 = 70.0,
    forms: [math.max_items]math.Form = @splat(.full),
    applied: bool = false,
    overflowed: usize = 0,
    /// False when even the items that never leave do not fit the window.
    fits: bool = true,
};

pub var header: Row = .{ .gap = 18.0, .extra = 20.0, .panel_padding = HEADER_PANEL_PADDING };
pub var transport: Row = .{ .gap = 12.0, .extra = 12.0, .panel_padding = TRANSPORT_PANEL_PADDING };

/// Width of a text in the theme font at `size`.
pub fn responsive_text_width(text: [*c]const u8, size: f32) f32 {
    var width: f32 = 0.0;
    var height: f32 = 0.0;
    raven.Rfont_measure_text(raven.R_INVALID_ID, size, text, &width, &height);
    return width;
}

/// Natural width of a button with `text`: the text plus the theme padding on both sides.
pub fn responsive_button_width(button: raven.Rid, text: [*c]const u8) f32 {
    const size = raven.Rwidget_get_metric(button, raven.R_METRIC_FONT_SIZE);
    return responsive_text_width(text, size) + raven.Rwidget_get_metric(button, raven.R_METRIC_PADDING_X) * 2.0 + TEXT_SLACK;
}

/// Adds an item to `row`, in the order it appears in the widget row.
pub fn responsive_register(row: *Row, spec: Spec) void {
    if (row.count >= math.max_items) return;
    row.entries[row.count] = .{ .spec = spec };
    row.count += 1;
}

/// Adds the "More" button to the end of the container `container`. It stays collapsed until an item moves into the menu.
pub fn responsive_add_more(row: *Row, container: raven.Rid) void {
    row.more_button = fns.add_button(container, "More ▾", &on_more, row, raven.R_BUTTON_FLAT);
    raven.Rwidget_set_tooltip(row.more_button, "The rest of this row, which does not fit at this window width");
    row.more_width = responsive_button_width(row.more_button, "More ▾");
    raven.Rwidget_set_visibility(row.more_button, raven.R_COLLAPSED);
}

/// A button's text changed (the system check indicator): measures it again.
fn button_text_changed(row: *Row, widget: raven.Rid, text: [*c]const u8) void {
    for (row.entries[0..row.count]) |*entry| {
        if (entry.spec.widget != widget) continue;
        entry.spec.full = responsive_button_width(widget, text);
        entry.spec.compact = entry.spec.full;
    }
}

fn on_menu_item(item: raven.Rid, user_data: ?*anyopaque) callconv(.c) void {
    _ = item;
    const entry: *const Entry = @ptrCast(@alignCast(user_data));
    if (entry.spec.click) |click| click.?(entry.spec.widget, entry.spec.data);
}

fn on_more(button: raven.Rid, user_data: ?*anyopaque) callconv(.c) void {
    const row: *Row = @ptrCast(@alignCast(user_data));
    if (row.more_menu != raven.R_INVALID_ID) raven.Rwidget_destroy(row.more_menu);
    row.more_menu = raven.Rwidget_create(raven.R_WIDGET_MENU);
    for (row.entries[0..row.count], 0..) |*entry, i| {
        if (row.forms[i] != .overflow) continue;
        const source = if (entry.spec.text_source != raven.R_INVALID_ID) entry.spec.text_source else entry.spec.widget;
        const text: [*c]const u8 = if (entry.spec.menu_text) |t| t else raven.Rlabel_get_text(source);
        const item = raven.Rmenu_add_item(row.more_menu, text);
        if (entry.spec.click != null) {
            raven.Rmenu_item_set_clicked_callback(item, &on_menu_item, entry);
        } else {
            raven.Rwidget_set_enabled(item, 0);
        }
    }
    var x: f32 = 0.0;
    var y: f32 = 0.0;
    var w: f32 = 0.0;
    var h: f32 = 0.0;
    raven.Rwidget_get_rect(button, &x, &y, &w, &h);
    raven.Rmenu_open(row.more_menu, app.window, x, y + h);
}

/// Measures the labels again, plans the row for `available` and applies the forms that changed.
fn update(row: *Row, available: f32) void {
    var items: [math.max_items]math.Item = undefined;
    for (row.entries[0..row.count], 0..) |*entry, i| {
        if (entry.spec.label_size > 0.0) {
            const text = raven.Rlabel_get_text(entry.spec.widget);
            const width = responsive_text_width(text, entry.spec.label_size) + TEXT_SLACK;
            entry.spec.full = @min(width, entry.spec.max_width);
            entry.spec.compact = entry.spec.full;
        }
        items[i] = .{ .full = entry.spec.full, .compact = entry.spec.compact, .shed = entry.spec.shed, .leaves = entry.spec.leaves };
    }
    const result = math.plan(items[0..row.count], available, row.gap, row.extra, row.more_width);
    row.fits = result.fits;
    row.overflowed = result.overflowed;
    var changed = !row.applied;
    for (row.entries[0..row.count], 0..) |entry, i| {
        if (row.forms[i] != result.forms[i]) changed = true;
        row.forms[i] = result.forms[i];
        _ = entry;
    }
    if (!changed) return;
    row.applied = true;
    for (row.entries[0..row.count], 0..) |entry, i| {
        const form = row.forms[i];
        raven.Rwidget_set_visibility(entry.spec.widget, if (form == .overflow) raven.R_COLLAPSED else raven.R_VISIBLE);
        if (entry.spec.apply) |apply| apply(form);
    }
    if (row.more_button != raven.R_INVALID_ID) {
        raven.Rwidget_set_visibility(row.more_button, if (row.overflowed > 0) raven.R_VISIBLE else raven.R_COLLAPSED);
    }
}

/// The window width in logical units, 0 before there is a window.
pub fn responsive_window_width() c_int {
    if (app.window == raven.R_INVALID_ID) return 0;
    var width: c_int = 0;
    var height: c_int = 0;
    raven.Rwindow_get_size(app.window, &width, &height);
    return width;
}

/// Once a frame: re-plans the header and the transport for the window width.
pub fn responsive_tick() void {
    const width: f32 = @floatFromInt(responsive_window_width());
    if (width <= 0.0) return;
    update(&header, width - WINDOW_PADDING - HEADER_PANEL_PADDING);
    update(&transport, width - WINDOW_PADDING - TRANSPORT_PANEL_PADDING);
}

pub fn responsive_header_overflowed() c_int {
    return @intCast(header.overflowed);
}

pub fn responsive_transport_overflowed() c_int {
    return @intCast(transport.overflowed);
}

/// The system check indicator's text changed.
pub fn responsive_header_button_text(widget: raven.Rid, text: [*c]const u8) void {
    button_text_changed(&header, widget, text);
}
