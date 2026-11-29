// Translated to Zig from vendor/raven/zig/tools/verify_data.c (Seridian). Modified: the program compares instead of dumping.
//
// verify_data <default.ttf> <mono.ttf>
//
// Checks that the fonts embedded in libraven.a (rvn_default_font_data, rvn_mono_font_data) are byte-identical to the
// TTF files of third_party they were generated from. Exit status 0 = identical. It exports `main` and is linked with
// libraven.a through the C ABI, like any C program that uses the library (check.sh step 4; build.zig test-raven).

const std = @import("std");

extern const rvn_default_font_data: u8;
extern const rvn_default_font_size: usize;
extern const rvn_mono_font_data: u8;
extern const rvn_mono_font_size: usize;

extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn fclose(file: *anyopaque) c_int;
extern "c" fn fread(buf: [*]u8, size: usize, count: usize, file: *anyopaque) usize;
extern "c" fn fprintf(file: ?*anyopaque, format: [*:0]const u8, ...) c_int;
extern "c" var stderr: ?*anyopaque;

const MAX_FONT_BYTES = 1 << 20;
var file_buffer: [MAX_FONT_BYTES + 1]u8 = undefined;

/// 0 when the file at `path` holds exactly `embedded`; 1 otherwise (and why on stderr).
fn compare(name: [*:0]const u8, path: [*:0]const u8, embedded: []const u8) c_int {
    const file = fopen(path, "rb") orelse {
        _ = fprintf(stderr, "verify_data: cannot open %s\n", path);
        return 1;
    };
    defer _ = fclose(file);
    const len = fread(&file_buffer, 1, file_buffer.len, file);
    if (len > MAX_FONT_BYTES) {
        _ = fprintf(stderr, "verify_data: %s is larger than %d bytes\n", path, @as(c_int, MAX_FONT_BYTES));
        return 1;
    }
    if (!std.mem.eql(u8, file_buffer[0..len], embedded)) {
        _ = fprintf(stderr, "verify_data: the embedded %s font differs from %s\n", name, path);
        return 1;
    }
    return 0;
}

export fn main(argc: c_int, argv: [*]const [*:0]const u8) c_int {
    if (argc != 3) return 2;
    const default_font = @as([*]const u8, @ptrCast(&rvn_default_font_data))[0..rvn_default_font_size];
    const mono_font = @as([*]const u8, @ptrCast(&rvn_mono_font_data))[0..rvn_mono_font_size];
    return compare("default", argv[1], default_font) | compare("mono", argv[2], mono_font);
}
