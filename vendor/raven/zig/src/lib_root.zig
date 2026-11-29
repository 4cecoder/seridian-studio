// Translated to Zig from vendor/raven/CMakeLists.txt (Raven, Apache-2.0). Modified by Seridian: C11 -> Zig translation.
//
// Root of libraven.a when it is built by Seridian's build.zig (no CMake, no C compiler). It imports every
// translation listed in zig/ported.txt; the entries that belong to another window system, another OS, the
// Vulkan backend or Raven Web are guarded by the options of `raven_config`, like the CMake build drops them.
// build.zig checks that this list and ported.txt have the same number of entries.
// (The CMake build generates zig/src/root.zig instead; that file is not committed.)
const std = @import("std");
const builtin = @import("builtin");
const config = @import("raven_config");

extern "c" fn abort() noreturn;
extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
extern "c" fn _write(fd: c_int, buf: [*]const u8, count: c_uint) c_int;

fn ravenPanic(msg: []const u8, ret_addr: ?usize) noreturn {
    _ = ret_addr;
    const prefix = "Raven (Zig) panic: ";
    if (builtin.os.tag == .windows) {
        _ = _write(2, prefix.ptr, prefix.len);
        _ = _write(2, msg.ptr, @intCast(msg.len));
        _ = _write(2, "\n", 1);
    } else {
        _ = write(2, prefix.ptr, prefix.len);
        _ = write(2, msg.ptr, msg.len);
        _ = write(2, "\n", 1);
    }
    abort();
}

pub const panic = std.debug.FullPanic(ravenPanic);

comptime {
    _ = @import("resources/default_font.zig");
    _ = @import("resources/mono_font.zig");
    _ = @import("widgets/timeline.zig");
    _ = @import("widgets/dock_area.zig");
    _ = @import("widgets/block_editor.zig");
    _ = @import("widgets/node_graph.zig");
    _ = @import("widgets/text_editor.zig");
    _ = @import("widgets/progress_bar.zig");
    if (config.platform_cocoa) _ = @import("platform/cocoa/cocoa_platform.zig");
    _ = @import("platform/null/null_platform.zig");
    _ = @import("xml/xml_attributes.zig");
    _ = @import("xml/xml_compiled.zig");
    _ = @import("xml/xml_components.zig");
    _ = @import("xml/xml_dom.zig");
    _ = @import("xml/xml_loader.zig");
    _ = @import("xml/xml_parser.zig");
    _ = @import("xml/xml_schema.zig");
    _ = @import("xml/xml_watch.zig");
    _ = @import("core/accessibility.zig");
    _ = @import("core/context.zig");
    _ = @import("core/error.zig");
    _ = @import("core/file.zig");
    _ = @import("core/fs.zig");
    _ = @import("core/fs_watch.zig");
    _ = @import("core/handle.zig");
    _ = @import("core/heap.zig");
    _ = @import("core/jobs.zig");
    _ = @import("core/lfmap.zig");
    _ = @import("core/locale.zig");
    _ = @import("core/memory.zig");
    if (builtin.os.tag != .windows) _ = @import("core/thread_posix.zig");
    _ = @import("core/utf8.zig");
    _ = @import("render/bidi.zig");
    _ = @import("render/draw.zig");
    _ = @import("render/font.zig");
    _ = @import("render/font_system.zig");
    _ = @import("render/renderer.zig");
    _ = @import("render/shader.zig");
    _ = @import("render/texture.zig");
    _ = @import("widget/theme.zig");
    _ = @import("widget/style.zig");
    _ = @import("widget/registry.zig");
    _ = @import("widget/direction.zig");
    _ = @import("widget/events.zig");
    _ = @import("widget/layout.zig");
    _ = @import("widget/anim.zig");
    _ = @import("widget/paint.zig");
    _ = @import("widget/widget.zig");
    _ = @import("widget/window.zig");
    _ = @import("widgets/border.zig");
    _ = @import("widgets/box_panel.zig");
    _ = @import("widgets/canvas.zig");
    _ = @import("widgets/overlay.zig");
    _ = @import("widgets/size_box.zig");
    _ = @import("widgets/switcher.zig");
    _ = @import("widgets/wrap_box.zig");
    _ = @import("widgets/image.zig");
    _ = @import("widgets/background_blur.zig");
    _ = @import("widgets/splitter.zig");
    _ = @import("widgets/slider.zig");
    _ = @import("widgets/button.zig");
    _ = @import("widgets/checkbox.zig");
    _ = @import("widgets/expander.zig");
    _ = @import("widgets/label.zig");
    _ = @import("widgets/text_input.zig");
    _ = @import("widgets/spin_box.zig");
    _ = @import("widgets/scroll_box.zig");
    _ = @import("widgets/combo_box.zig");
    _ = @import("widgets/list_view.zig");
    _ = @import("widgets/grid.zig");
    _ = @import("widgets/island.zig");
    _ = @import("widgets/tab_view.zig");
    _ = @import("widgets/header_bar.zig");
    _ = @import("widgets/common.zig");
    _ = @import("widgets/textedit.zig");
    _ = @import("widgets/tile_view.zig");
    _ = @import("widgets/menu.zig");
    _ = @import("widgets/dialogs.zig");
    _ = @import("widgets/tree_view.zig");
    _ = @import("widgets/color_picker.zig");
    _ = @import("widgets/file_browser.zig");
    _ = @import("widgets/syntax.zig");
    _ = @import("widgets/markdown.zig");
    _ = @import("widgets/viewport.zig");
    _ = @import("render/null/null_backend.zig");
    _ = @import("platform/platform.zig");
    if (config.platform_x11) _ = @import("platform/x11/x11_keys.zig");
    if (config.platform_x11) _ = @import("platform/x11/x11_platform.zig");
    if (config.platform_x11) _ = @import("platform/atspi.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_backend.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_loader.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_public.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_device.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_surface.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_texture.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_frame.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_glass.zig");
    if (config.backend_vulkan) _ = @import("render/vulkan/vk_pipeline.zig");
    if (builtin.os.tag == .windows) _ = @import("core/thread_win32.zig");
    if (config.platform_win32) _ = @import("platform/win32/win32_platform.zig");
    if (config.platform_win32) _ = @import("platform/win32/win32_uia.zig");
    _ = @import("render/font_raster.zig");
    _ = @import("render/image_decode.zig");
    if (config.build_web) _ = @import("web/web_json.zig");
    if (config.build_web) _ = @import("web/web_posix.zig");
    if (config.build_web) _ = @import("web/web_win32.zig");
    if (config.build_web) _ = @import("web/web_browser.zig");
    if (config.build_web) _ = @import("web/web_view.zig");
}
