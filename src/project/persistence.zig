//! Project Persistence Layer
//!
//! Handles save/load of project sessions using folder-based structure:
//!   /MyProject/
//!     project.daw      <- INI-based state file
//!     /Audio/          <- Audio files (WAV)
//!     /Backups/        <- Auto-save backups
//!
//! Uses atomic save (write to temp, then rename) to prevent corruption.

const std = @import("std");
const sys = @import("../utils/sys.zig");
const track_name = @import("../utils/track_name.zig");
const project_mod = @import("project.zig");
const Project = project_mod.Project;
const ProjectHeader = project_mod.ProjectHeader;
const TrackState = project_mod.TrackState;
const EffectsChainState = project_mod.EffectsChainState;
const EffectState = project_mod.EffectState;
const ClipState = project_mod.ClipState;
const xdg = @import("../config/xdg.zig");
const file_error = @import("../utils/file_error.zig");

const log = std.log.scoped(.project_persistence);

// MIDI clip C API for serialization
extern fn midi_clip_get_serialize_size(track: c_int) callconv(.c) c_int;
extern fn midi_clip_serialize(track: c_int, out_buffer: [*]u8, buffer_size: c_int) callconv(.c) c_int;
extern fn midi_clip_deserialize(track: c_int, in_buffer: [*]const u8, buffer_size: c_int) callconv(.c) c_int;
extern fn midi_clip_has_notes(track: c_int) callconv(.c) c_int;
extern fn midi_clip_clear(track: c_int) callconv(.c) void;
extern fn midi_clip_add_note(track: c_int, start_beat: f64, duration: f64, pitch: u8, velocity: u8) callconv(.c) u32;
extern fn midi_clip_get_note_count(track: c_int) callconv(.c) c_int;

/// Project file name
const PROJECT_FILE = "project.daw";
const TEMP_FILE = "project.daw.tmp";
/// `format = 2` is the first key of [Project] in files whose last line is `# end`; a file that says so and lacks the
/// marker was cut. Files from before the key (no `format`) are not checked.
const PROJECT_FORMAT = 2;
const END_MARKER = "# end";
const MIDI_FILE_PREFIX = "midi_track";
const MIDI_FILE_EXT = ".bin";
/// Attempts to serialize a clip that is being edited while it is saved.
const MIDI_SERIALIZE_RETRIES = 4;
/// One note in a track file: start (f64), length (f64), pitch, velocity, muted; the file starts with the clip start and length (f64 each).
const MIDI_NOTE_BYTES = 19;
const MIDI_HEADER_BYTES = 16;
/// Most notes one track file may hold (a larger file is damaged, and loading it would stall the app).
const MAX_MIDI_NOTES = 200_000;
/// Latest start or longest length of a note, in beats (the limit of the `note` command, src/control_limits.zig).
const MAX_NOTE_BEAT: f64 = 1_000_000;
const MAX_MIDI_VALUE = 127;
/// Ranges a saved value must be in (the control socket and the mixer hold the same limits); outside them the value is damaged.
const MIN_BPM: f32 = 20.0;
const MAX_BPM: f32 = 300.0;
const MIN_SAMPLE_RATE = 8000;
const MAX_SAMPLE_RATE = 384000;
const MAX_SECONDS: f64 = 10_000_000;
const MAX_CLIP_GAIN: f32 = 16.0;
const MAX_EFFECT_PARAMS = 16;

/// Largest project.daw read or written: eight chains of effect parameters plus 32 automation lanes of 128 points.
const MAX_PROJECT_FILE_BYTES = 262144;

/// Fixed buffer writer for INI generation
const FixedBufferWriter = struct {
    buf: []u8,
    pos: usize = 0,

    fn writeAll(self: *FixedBufferWriter, data: []const u8) !void {
        if (self.pos + data.len > self.buf.len) return error.NoSpaceLeft;
        @memcpy(self.buf[self.pos..][0..data.len], data);
        self.pos += data.len;
    }

    fn print(self: *FixedBufferWriter, comptime fmt: []const u8, args: anytype) !void {
        const written = std.fmt.bufPrint(self.buf[self.pos..], fmt, args) catch return error.NoSpaceLeft;
        self.pos += written.len;
    }

    fn getWritten(self: *const FixedBufferWriter) []const u8 {
        return self.buf[0..self.pos];
    }
};

// =============================================================================
// Project Folder Management
// =============================================================================

/// Get default projects directory (XDG data dir)
pub fn getProjectsDir(allocator: std.mem.Allocator) ![]const u8 {
    const data_dir = try xdg.getDataDir(allocator);
    defer allocator.free(data_dir);

    return try std.fs.path.join(allocator, &[_][]const u8{ data_dir, "daw", "projects" });
}

/// Create a new project folder
pub fn createProjectFolder(allocator: std.mem.Allocator, base_path: []const u8, name: []const u8) ![]const u8 {
    // Build full path
    const folder_path = try std.fs.path.join(allocator, &[_][]const u8{ base_path, name });
    errdefer allocator.free(folder_path);

    // Create directories
    try sys.makePath(folder_path);

    const audio_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, "Audio" });
    defer allocator.free(audio_path);
    try sys.makePath(audio_path);

    const backups_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, "Backups" });
    defer allocator.free(backups_path);
    try sys.makePath(backups_path);

    log.info("Created project folder: {s}", .{folder_path});
    return folder_path;
}

// =============================================================================
// Save Project
// =============================================================================

/// Save project to its folder (atomic write)
pub fn saveProject(allocator: std.mem.Allocator, project: *const Project, folder_path: []const u8) !void {
    // Generate INI content
    var content_buf: [MAX_PROJECT_FILE_BYTES]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &content_buf };

    try writeProjectIni(&writer, project);

    // Atomic save: write to temp file first
    const temp_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, TEMP_FILE });
    defer allocator.free(temp_path);

    const final_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, PROJECT_FILE });
    defer allocator.free(final_path);

    // Write temp file
    const file = try std.Io.Dir.cwd().createFile(sys.io(), temp_path, .{});
    defer file.close(sys.io());
    try file.writeStreamingAll(sys.io(), writer.getWritten());

    // Atomic rename
    try std.Io.Dir.cwd().rename(temp_path, std.Io.Dir.cwd(), final_path, sys.io());

    // Save MIDI data for each track
    try saveMidiData(allocator, folder_path);

    log.info("Project saved: {s}", .{final_path});
}

/// Save MIDI data for all tracks. Each buffer is sized from the clip, so no
/// track is dropped; any track that cannot be written is an error.
fn saveMidiData(allocator: std.mem.Allocator, folder_path: []const u8) !void {
    for (0..project_mod.TRACK_COUNT) |track_idx| {
        const track: c_int = @intCast(track_idx);

        var filename_buf: [64]u8 = undefined;
        const filename = try std.fmt.bufPrint(&filename_buf, "{s}{d}{s}", .{
            MIDI_FILE_PREFIX,
            track_idx,
            MIDI_FILE_EXT,
        });
        const midi_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, filename });
        defer allocator.free(midi_path);

        // Tracks with no MIDI data: delete a stale file from an earlier save.
        if (midi_clip_has_notes(track) == 0) {
            std.Io.Dir.cwd().deleteFile(sys.io(), midi_path) catch |err| switch (err) {
                error.FileNotFound => {},
                else => {
                    log.warn("Failed to remove stale MIDI file {s}: {}", .{ midi_path, err });
                    return err;
                },
            };
            continue;
        }

        // Serialize into a buffer sized for this clip. The clip can grow
        // between the size query and the copy, so retry on a too-small buffer.
        var buffer: []u8 = &.{};
        defer allocator.free(buffer);
        var written: usize = 0;
        var attempts: usize = 0;
        while (attempts < MIDI_SERIALIZE_RETRIES) : (attempts += 1) {
            const needed = midi_clip_get_serialize_size(track);
            if (needed <= 0) return error.MidiSerializeFailed;
            allocator.free(buffer);
            buffer = &.{};
            buffer = try allocator.alloc(u8, @intCast(needed));
            const size = midi_clip_serialize(track, buffer.ptr, @intCast(buffer.len));
            if (size > 0) {
                written = @intCast(size);
                break;
            }
        }
        if (written == 0) return error.MidiSerializeFailed;
        const data = buffer[0..written];

        const midi_file = std.Io.Dir.cwd().createFile(sys.io(), midi_path, .{}) catch |err| {
            log.warn("Failed to create MIDI file {s}: {}", .{ midi_path, err });
            return err;
        };
        defer midi_file.close(sys.io());

        midi_file.writeStreamingAll(sys.io(), data) catch |err| {
            log.warn("Failed to write MIDI file {s}: {}", .{ midi_path, err });
            return err;
        };

        log.info("Saved MIDI data for track {}: {s} ({} bytes)", .{ track_idx, midi_path, data.len });
    }
}

/// Write project to INI format
fn writeProjectIni(writer: *FixedBufferWriter, project: *const Project) !void {
    try writer.writeAll("# DAW Project File\n");
    try writer.writeAll("# Auto-generated - do not edit manually\n\n");

    // Project header
    try writer.writeAll("[Project]\n");
    try writer.print("format = {d}\n", .{PROJECT_FORMAT});
    try writer.print("name = {s}\n", .{project.header.getName()});
    try writer.print("bpm = {d:.2}\n", .{project.header.bpm});
    try writer.print("time_sig_num = {d}\n", .{project.header.time_sig_num});
    try writer.print("time_sig_den = {d}\n", .{project.header.time_sig_den});
    try writer.print("sample_rate = {d}\n", .{project.header.sample_rate});
    try writer.print("master_volume = {d:.4}\n", .{project.header.master_volume});
    try writer.print("loop_start = {d:.6}\n", .{project.header.loop_start});
    try writer.print("loop_end = {d:.6}\n", .{project.header.loop_end});
    try writer.print("loop_enabled = {}\n", .{project.header.loop_enabled});
    try writer.print("mixer_shown = {}\n", .{project.header.mixer_shown});
    try writer.print("mixer_compact = {}\n\n", .{project.header.mixer_compact});

    // Master effects
    try writeEffectsChain(writer, "MasterEffects", &project.master_effects);

    // Tracks
    for (0..project_mod.TRACK_COUNT) |i| {
        try writeTrack(writer, i, &project.tracks[i]);
    }

    try writeAutomation(writer, &project.automation);
    try writer.writeAll(END_MARKER ++ "\n");
}

fn writeLane(writer: *FixedBufferWriter, key: []const u8, lane: *const project_mod.AutomationLaneState) !void {
    if (lane.count == 0) return;
    try writer.print("{s} =", .{key});
    for (lane.points[0..lane.count]) |point| try writer.print(" {d}:{d}", .{ point.beat, point.value });
    try writer.writeAll("\n");
}

/// [Automation]: one line per lane that has points, `track_gain_0 = beat:value beat:value ...`.
fn writeAutomation(writer: *FixedBufferWriter, state: *const project_mod.AutomationState) !void {
    try writer.writeAll("\n[Automation]\n");
    var key_buf: [32]u8 = undefined;
    for (0..project_mod.TRACK_COUNT) |i| {
        try writeLane(writer, try std.fmt.bufPrint(&key_buf, "track_gain_{d}", .{i}), &state.track_gain[i]);
        try writeLane(writer, try std.fmt.bufPrint(&key_buf, "track_pan_{d}", .{i}), &state.track_pan[i]);
        try writeLane(writer, try std.fmt.bufPrint(&key_buf, "track_wet_{d}", .{i}), &state.track_wet[i]);
    }
    try writeLane(writer, "master_gain", &state.master_gain);
}

/// Reads `beat:value` points; the usable ones are kept, and a point that is not (or one past the 128th) makes the
/// lane an error so it is reported.
fn parseLane(lane: *project_mod.AutomationLaneState, value: []const u8) !void {
    lane.count = 0;
    var skipped: usize = 0;
    var tokens = std.mem.tokenizeScalar(u8, value, ' ');
    while (tokens.next()) |token| {
        const point = parsePoint(token) orelse {
            skipped += 1;
            continue;
        };
        if (lane.count >= project_mod.MAX_AUTOMATION_POINTS) {
            skipped += 1;
            continue;
        }
        lane.points[lane.count] = point;
        lane.count += 1;
    }
    if (skipped > 0) return error.OutOfRange;
}

fn parsePoint(token: []const u8) ?project_mod.AutomationPointState {
    const colon = std.mem.indexOfScalar(u8, token, ':') orelse return null;
    const beat = std.fmt.parseFloat(f64, token[0..colon]) catch return null;
    const point_value = std.fmt.parseFloat(f32, token[colon + 1 ..]) catch return null;
    if (!std.math.isFinite(beat) or !std.math.isFinite(point_value) or beat < 0) return null;
    return .{ .beat = beat, .value = point_value };
}

fn parseAutomationKey(project: *Project, key: []const u8, value: []const u8) !void {
    if (std.mem.eql(u8, key, "master_gain")) return parseLane(&project.automation.master_gain, value);
    const prefixes = [_]struct { name: []const u8, lanes: *[project_mod.TRACK_COUNT]project_mod.AutomationLaneState }{
        .{ .name = "track_gain_", .lanes = &project.automation.track_gain },
        .{ .name = "track_pan_", .lanes = &project.automation.track_pan },
        .{ .name = "track_wet_", .lanes = &project.automation.track_wet },
    };
    for (prefixes) |prefix| {
        if (!std.mem.startsWith(u8, key, prefix.name)) continue;
        const index = try std.fmt.parseInt(usize, key[prefix.name.len..], 10);
        if (index >= project_mod.TRACK_COUNT) return error.OutOfRange;
        return parseLane(&prefix.lanes[index], value);
    }
}

fn writeTrack(writer: *FixedBufferWriter, index: usize, track: *const TrackState) !void {
    try writer.print("[Track{d}]\n", .{index});
    try writer.print("name = {s}\n", .{track.getName()});
    try writer.print("volume = {d:.4}\n", .{track.volume});
    try writer.print("pan = {d:.4}\n", .{track.pan});
    try writer.print("muted = {}\n", .{track.muted});
    try writer.print("solo = {}\n", .{track.solo});
    try writer.print("armed = {}\n", .{track.armed});
    try writer.print("instrument_type = {d}\n", .{track.instrument_type});
    try writer.print("input_device = {d}\n", .{track.input_device});
    try writer.print("clip_count = {d}\n\n", .{track.clip_count});

    // Track effects
    var section_name: [32]u8 = undefined;
    const section = std.fmt.bufPrint(&section_name, "Track{d}Effects", .{index}) catch "TrackEffects";
    try writeEffectsChain(writer, section, &track.effects_chain);

    // Track clips
    for (0..track.clip_count) |ci| {
        try writeClip(writer, index, ci, &track.clips[ci]);
    }
}

fn writeEffectsChain(writer: *FixedBufferWriter, section: []const u8, chain: *const EffectsChainState) !void {
    try writer.print("[{s}]\n", .{section});
    try writer.print("count = {d}\n", .{chain.count});
    try writer.print("bypassed = {}\n", .{chain.bypassed});

    for (0..chain.count) |i| {
        const effect = &chain.effects[i];
        try writer.print("effect{d}_type = {d}\n", .{ i, effect.effect_type });
        try writer.print("effect{d}_bypassed = {}\n", .{ i, effect.bypassed });
        try writer.print("effect{d}_param_count = {d}\n", .{ i, effect.param_count });

        for (0..effect.param_count) |pi| {
            try writer.print("effect{d}_param_{d} = {d:.6}\n", .{ i, pi, effect.params[pi] });
        }
    }
    try writer.writeAll("\n");
}

fn writeClip(writer: *FixedBufferWriter, track_idx: usize, clip_idx: usize, clip: *const ClipState) !void {
    try writer.print("[Track{d}Clip{d}]\n", .{ track_idx, clip_idx });
    try writer.print("name = {s}\n", .{clip.getName()});
    try writer.print("file_path = {s}\n", .{clip.getFilePath()});
    try writer.print("color = {d}\n", .{clip.color});
    try writer.print("start_time = {d:.6}\n", .{clip.start_time});
    try writer.print("duration = {d:.6}\n", .{clip.duration});
    try writer.print("source_offset = {d:.6}\n", .{clip.source_offset});
    try writer.print("gain = {d:.4}\n", .{clip.gain});
    try writer.print("muted = {}\n\n", .{clip.muted});
}

// =============================================================================
// Load Project
// =============================================================================

/// What was wrong in a session that still opened, as one line ("midi_track3.bin: truncated, bpm: not a number").
/// Kept in a fixed buffer: loading must not allocate for this. The line is cut (with "...") when it is full.
pub const Problems = struct {
    pub const capacity = 160;

    buf: [capacity]u8 = undefined,
    len: usize = 0,
    count: usize = 0,
    cut: bool = false,

    /// Adds one problem; problems are separated by ", ".
    pub fn add(self: *Problems, comptime fmt: []const u8, args: anytype) void {
        self.count += 1;
        if (self.cut) return;
        var piece_buf: [96]u8 = undefined;
        const piece = std.fmt.bufPrint(&piece_buf, fmt, args) catch "...";
        const separator: []const u8 = if (self.len > 0) ", " else "";
        if (self.len + separator.len + piece.len > capacity - 3) {
            @memcpy(self.buf[self.len..][0..3], "...");
            self.len += 3;
            self.cut = true;
            return;
        }
        @memcpy(self.buf[self.len..][0..separator.len], separator);
        self.len += separator.len;
        @memcpy(self.buf[self.len..][0..piece.len], piece);
        self.len += piece.len;
    }

    /// The problems so far; empty when the session loaded cleanly.
    pub fn text(self: *const Problems) []const u8 {
        return self.buf[0..self.len];
    }
};

/// Why a `midi_trackN.bin` cannot be used, or null when every byte is valid. Checks the whole file before any
/// note is loaded: a file that is cut, the wrong size or holds impossible values is not loaded at all.
fn validateMidi(data: []const u8) ?[]const u8 {
    if (data.len == 0) return "empty";
    if (data.len < MIDI_HEADER_BYTES or (data.len - MIDI_HEADER_BYTES) % MIDI_NOTE_BYTES != 0) return "truncated";
    const clip_start = std.mem.bytesToValue(f64, data[0..8]);
    const clip_length = std.mem.bytesToValue(f64, data[8..16]);
    if (!std.math.isFinite(clip_start) or !std.math.isFinite(clip_length) or clip_start < 0 or clip_length < 0) {
        return "the clip header is damaged";
    }
    if ((data.len - MIDI_HEADER_BYTES) / MIDI_NOTE_BYTES > MAX_MIDI_NOTES) return "has too many notes";
    var pos: usize = MIDI_HEADER_BYTES;
    while (pos < data.len) : (pos += MIDI_NOTE_BYTES) {
        const start = std.mem.bytesToValue(f64, data[pos..][0..8]);
        const length = std.mem.bytesToValue(f64, data[pos + 8 ..][0..8]);
        if (!std.math.isFinite(start) or start < 0 or start > MAX_NOTE_BEAT) return "a note starts at a bad position";
        if (!std.math.isFinite(length) or length <= 0 or length > MAX_NOTE_BEAT) return "a note has a bad length";
        if (data[pos + 16] > MAX_MIDI_VALUE) return "a note has a pitch above 127";
        if (data[pos + 17] > MAX_MIDI_VALUE) return "a note has a velocity above 127";
        if (data[pos + 18] > 1) return "a note has a bad muted flag";
    }
    return null;
}

/// Load project from folder
pub fn loadProject(allocator: std.mem.Allocator, folder_path: []const u8) !Project {
    var problems = Problems{};
    return loadProjectReport(allocator, folder_path, &problems);
}

/// Like `loadProject`, and says in `problems` what was left out of a session that opened.
pub fn loadProjectReport(allocator: std.mem.Allocator, folder_path: []const u8, problems: *Problems) !Project {
    const file_path = try std.fs.path.join(allocator, &[_][]const u8{ folder_path, PROJECT_FILE });
    defer allocator.free(file_path);

    // A FIFO or device would block open(2) for good: look at the kind first, without opening.
    const kind = std.Io.Dir.cwd().statFile(sys.io(), file_path, .{}) catch |err| {
        if (err == error.FileNotFound) {
            log.warn("Project file not found: {s}", .{file_path});
            return error.ProjectNotFound;
        }
        return err;
    };
    if (kind.kind != .file) return error.ProjectNotRegular;

    const file = std.Io.Dir.cwd().openFile(sys.io(), file_path, .{}) catch |err| {
        if (err == error.FileNotFound) {
            log.warn("Project file not found: {s}", .{file_path});
            return error.ProjectNotFound;
        }
        return err;
    };
    defer file.close(sys.io());

    // Read file: a file the writer could not have produced is refused, not cut.
    const stat = try file.stat(sys.io());
    if (stat.size > MAX_PROJECT_FILE_BYTES) return error.ProjectTooLarge;
    var content_buf: [MAX_PROJECT_FILE_BYTES]u8 = undefined;
    const bytes_read = try file.readPositionalAll(sys.io(), &content_buf, 0);
    const content = content_buf[0..bytes_read];
    if (std.mem.trim(u8, content, " \t\r\n").len == 0) return error.ProjectEmpty;
    if (std.mem.indexOfScalar(u8, content, 0) != null) return error.ProjectNotText;

    // Parse INI. Nothing outside `project` changes until the file is known to be a project file.
    var project = Project.init();
    const seen = parseProjectIniReport(&project, content, problems);
    if (!seen.project) return error.ProjectNoHeader;
    reportMissing(seen, problems);

    // Load MIDI data for each track
    loadMidiData(allocator, folder_path, problems);

    log.info("Project loaded: {s}", .{file_path});
    return project;
}

/// Reads and checks every `midi_trackN.bin` first, then replaces the notes of all tracks: a damaged file leaves
/// its track empty and is named in `problems`; it is never partly loaded.
fn loadMidiData(allocator: std.mem.Allocator, folder_path: []const u8, problems: *Problems) void {
    var staged: [project_mod.TRACK_COUNT]?[]u8 = @splat(null);
    defer for (staged) |maybe| if (maybe) |data| allocator.free(data);

    for (0..project_mod.TRACK_COUNT) |track_idx| {
        var filename_buf: [64]u8 = undefined;
        const filename = std.fmt.bufPrint(&filename_buf, "{s}{d}{s}", .{ MIDI_FILE_PREFIX, track_idx, MIDI_FILE_EXT }) catch continue;
        const midi_path = std.fs.path.join(allocator, &[_][]const u8{ folder_path, filename }) catch {
            problems.add("{s}: out of memory", .{filename});
            continue;
        };
        defer allocator.free(midi_path);
        staged[track_idx] = readMidiFile(allocator, midi_path, filename, problems);
    }

    // Everything is valid from here on: replace the previous session's notes.
    for (0..project_mod.TRACK_COUNT) |track_idx| {
        const track: c_int = @intCast(track_idx);
        midi_clip_clear(track);
        const data = staged[track_idx] orelse continue;
        const note_count = midi_clip_deserialize(track, data.ptr, @intCast(data.len));
        if (note_count < 0) {
            problems.add("{s}{d}{s}: could not be loaded", .{ MIDI_FILE_PREFIX, track_idx, MIDI_FILE_EXT });
        } else {
            log.info("Loaded {} MIDI notes for track {}", .{ note_count, track_idx });
        }
    }
}

/// The bytes of one track file when they pass `validateMidi`, else null (and a line in `problems`).
/// A file that does not exist is not a problem: the track has no notes.
fn readMidiFile(allocator: std.mem.Allocator, path: []const u8, filename: []const u8, problems: *Problems) ?[]u8 {
    const kind = std.Io.Dir.cwd().statFile(sys.io(), path, .{}) catch |err| {
        if (err != error.FileNotFound) addFileProblem(problems, filename, err);
        return null;
    };
    if (kind.kind != .file) {
        addFileProblem(problems, filename, error.NotRegularFile);
        return null;
    }
    const file = std.Io.Dir.cwd().openFile(sys.io(), path, .{}) catch |err| {
        if (err != error.FileNotFound) addFileProblem(problems, filename, err);
        return null;
    };
    defer file.close(sys.io());
    const stat = file.stat(sys.io()) catch |err| {
        addFileProblem(problems, filename, err);
        return null;
    };
    if (stat.size > MIDI_HEADER_BYTES + MAX_MIDI_NOTES * MIDI_NOTE_BYTES) {
        problems.add("{s}: has too many notes", .{filename});
        return null;
    }
    const buffer = allocator.alloc(u8, @intCast(stat.size)) catch {
        problems.add("{s}: out of memory", .{filename});
        return null;
    };
    const bytes_read = file.readPositionalAll(sys.io(), buffer, 0) catch |err| {
        allocator.free(buffer);
        addFileProblem(problems, filename, err);
        return null;
    };
    if (bytes_read != buffer.len) {
        allocator.free(buffer);
        problems.add("{s}: truncated", .{filename});
        return null;
    }
    if (validateMidi(buffer)) |reason| {
        allocator.free(buffer);
        problems.add("{s}: {s}", .{ filename, reason });
        return null;
    }
    return buffer;
}

/// Adds "<file>: <cause in plain words>" for a file error.
fn addFileProblem(problems: *Problems, filename: []const u8, err: anyerror) void {
    var cause_buf: [file_error.capacity]u8 = undefined;
    problems.add("{s}: {s}", .{ filename, file_error.describe(&cause_buf, err) });
}

/// Which parts of `project.daw` were present, so a cut or foreign file can be told from a whole one.
const Seen = struct {
    project: bool = false,
    bpm: bool = false,
    master_volume: bool = false,
    tracks: u8 = 0,
    /// The `format` key of a file written with the end marker.
    marked: bool = false,
    /// The last non-blank line is the end marker.
    ended: bool = false,
};

/// Parses `content` into `project`; every line or value that is not usable is named in `problems` and leaves the default.
fn parseProjectIniReport(project: *Project, content: []const u8, problems: *Problems) Seen {
    var seen = Seen{};
    var lines = std.mem.splitScalar(u8, content, '\n');
    var current_section: ?[]const u8 = null;
    var line_number: usize = 0;

    while (lines.next()) |line| {
        line_number += 1;
        const trimmed = std.mem.trim(u8, line, " \t\r");

        // Skip empty lines and comments
        if (trimmed.len == 0) continue;
        seen.ended = std.mem.eql(u8, trimmed, END_MARKER);
        if (trimmed[0] == '#') continue;

        // Section header
        if (trimmed[0] == '[' and trimmed[trimmed.len - 1] == ']') {
            const section = trimmed[1 .. trimmed.len - 1];
            current_section = section;
            if (std.mem.eql(u8, section, "Project")) seen.project = true;
            if (trackSectionIndex(section)) |index| seen.tracks |= @as(u8, 1) << @intCast(index);
            continue;
        }

        // Key-value pair
        var kv = std.mem.splitScalar(u8, trimmed, '=');
        const key = std.mem.trim(u8, kv.next() orelse continue, " \t");
        const has_value = std.mem.indexOfScalar(u8, trimmed, '=') != null;
        if (!has_value or key.len == 0) {
            problems.add("line {d} is not key = value", .{line_number});
            continue;
        }
        const value = std.mem.trim(u8, kv.rest(), " \t");

        const section = current_section orelse {
            problems.add("line {d} is outside a section", .{line_number});
            continue;
        };
        if (std.mem.eql(u8, section, "Project")) {
            if (std.mem.eql(u8, key, "format") and (std.fmt.parseInt(u8, value, 10) catch 0) >= PROJECT_FORMAT) seen.marked = true;
            if (std.mem.eql(u8, key, "bpm")) seen.bpm = true;
            if (std.mem.eql(u8, key, "master_volume")) seen.master_volume = true;
        }
        parseKeyValue(project, section, key, value) catch |err| {
            log.warn("Failed to parse {s}.{s}: {}", .{ section, key, err });
            problems.add("{s}.{s} is not usable", .{ section, key });
        };
    }
    // A hand-edited or damaged signature (0, 99, 3/5) must not reach the ruler: 4/4 instead (docs/QA.md B36, B37).
    project.header.setTimeSig(project.header.time_sig_num, project.header.time_sig_den);
    return seen;
}

/// The track a plain `[TrackN]` section is for, or null for any other section name.
fn trackSectionIndex(section: []const u8) ?usize {
    if (!std.mem.startsWith(u8, section, "Track")) return null;
    const index = std.fmt.parseInt(usize, section["Track".len..], 10) catch return null;
    return if (index < project_mod.TRACK_COUNT) index else null;
}

/// Names the parts a whole `project.daw` always has and this one lacks: the bpm and master volume keys and every track.
fn reportMissing(seen: Seen, problems: *Problems) void {
    if (!seen.bpm) problems.add("bpm is missing", .{});
    if (!seen.master_volume) problems.add("master_volume is missing", .{});
    if (seen.marked and !seen.ended) problems.add("file looks cut off", .{});
    var list: [48]u8 = undefined;
    var used: usize = 0;
    var missing: usize = 0;
    var index: usize = 0;
    while (index < project_mod.TRACK_COUNT) : (index += 1) {
        if (seen.tracks & (@as(u8, 1) << @intCast(index)) != 0) continue;
        missing += 1;
        var last = index;
        while (last + 1 < project_mod.TRACK_COUNT and seen.tracks & (@as(u8, 1) << @intCast(last + 1)) == 0) last += 1;
        const sep: []const u8 = if (used > 0) ", " else "";
        const piece = if (last > index)
            std.fmt.bufPrint(list[used..], "{s}{d}-{d}", .{ sep, index + 1, last + 1 })
        else
            std.fmt.bufPrint(list[used..], "{s}{d}", .{ sep, index + 1 });
        if (piece) |written| used += written.len else |_| break;
        missing += last - index;
        index = last;
    }
    if (missing == 0) return;
    if (missing == 1) problems.add("track {s} is missing", .{list[0..used]}) else problems.add("tracks {s} are missing", .{list[0..used]});
}

/// Parse project INI content, for callers that do not need the report.
fn parseProjectIni(project: *Project, content: []const u8) !void {
    var problems = Problems{};
    _ = parseProjectIniReport(project, content, &problems);
}

/// A decimal number inside lo..hi; anything else (text, nan, inf, too large) is an error, so the default stays.
fn parseF32In(value: []const u8, lo: f32, hi: f32) !f32 {
    const number = try std.fmt.parseFloat(f32, value);
    if (!std.math.isFinite(number) or number < lo or number > hi) return error.OutOfRange;
    return number;
}

fn parseF64In(value: []const u8, lo: f64, hi: f64) !f64 {
    const number = try std.fmt.parseFloat(f64, value);
    if (!std.math.isFinite(number) or number < lo or number > hi) return error.OutOfRange;
    return number;
}

/// A whole number 0..max.
fn parseCount(value: []const u8, max: usize) !u8 {
    const number = try std.fmt.parseInt(u8, value, 10);
    if (number > max) return error.OutOfRange;
    return number;
}

fn parseSampleRate(value: []const u8) !u32 {
    const rate = try std.fmt.parseInt(u32, value, 10);
    if (rate < MIN_SAMPLE_RATE or rate > MAX_SAMPLE_RATE) return error.OutOfRange;
    return rate;
}

/// "true" or "false"; null for anything else, so a damaged value leaves the default.
fn parseBool(value: []const u8) ?bool {
    if (std.mem.eql(u8, value, "true")) return true;
    if (std.mem.eql(u8, value, "false")) return false;
    return null;
}

fn parseKeyValue(project: *Project, section: []const u8, key: []const u8, value: []const u8) !void {
    // Project section
    if (std.mem.eql(u8, section, "Project")) {
        if (std.mem.eql(u8, key, "name")) {
            project.header.setName(value);
        } else if (std.mem.eql(u8, key, "bpm")) {
            project.header.bpm = try parseF32In(value, MIN_BPM, MAX_BPM);
        } else if (std.mem.eql(u8, key, "time_sig_num")) {
            project.header.time_sig_num = try std.fmt.parseInt(u8, value, 10);
        } else if (std.mem.eql(u8, key, "time_sig_den")) {
            project.header.time_sig_den = try std.fmt.parseInt(u8, value, 10);
        } else if (std.mem.eql(u8, key, "sample_rate")) {
            project.header.sample_rate = try parseSampleRate(value);
        } else if (std.mem.eql(u8, key, "master_volume")) {
            project.header.master_volume = try parseF32In(value, 0.0, 1.0);
        } else if (std.mem.eql(u8, key, "loop_start")) {
            project.header.loop_start = try parseF64In(value, 0.0, MAX_SECONDS);
        } else if (std.mem.eql(u8, key, "loop_end")) {
            project.header.loop_end = try parseF64In(value, 0.0, MAX_SECONDS);
        } else if (std.mem.eql(u8, key, "mixer_shown")) {
            if (parseBool(value)) |shown| project.header.mixer_shown = shown;
        } else if (std.mem.eql(u8, key, "mixer_compact")) {
            if (parseBool(value)) |compact| project.header.mixer_compact = compact;
        } else if (std.mem.eql(u8, key, "loop_enabled")) {
            project.header.loop_enabled = std.mem.eql(u8, value, "true");
        }
        return;
    }

    if (std.mem.eql(u8, section, "Automation")) {
        return parseAutomationKey(project, key, value);
    }

    // Track sections (Track0, Track1, etc.)
    if (std.mem.startsWith(u8, section, "Track") and !std.mem.endsWith(u8, section, "Effects") and !std.mem.containsAtLeast(u8, section, 1, "Clip")) {
        const track_idx = std.fmt.parseInt(usize, section[5..], 10) catch return;
        if (track_idx >= project_mod.TRACK_COUNT) return;

        const track = &project.tracks[track_idx];
        if (std.mem.eql(u8, key, "name")) {
            if (track_name.isPrintable(value)) {
                track.setName(value);
            } else {
                log.warn("Track {d} has an invalid name in the project file; using the default", .{track_idx});
                track.setName(project_mod.TrackState.default(track_idx).getName());
            }
        } else if (std.mem.eql(u8, key, "volume")) {
            track.volume = try parseF32In(value, 0.0, project_mod.MAX_TRACK_GAIN);
        } else if (std.mem.eql(u8, key, "pan")) {
            track.pan = try parseF32In(value, -1.0, 1.0);
        } else if (std.mem.eql(u8, key, "muted")) {
            track.muted = std.mem.eql(u8, value, "true");
        } else if (std.mem.eql(u8, key, "solo")) {
            track.solo = std.mem.eql(u8, value, "true");
        } else if (std.mem.eql(u8, key, "armed")) {
            track.armed = std.mem.eql(u8, value, "true");
        } else if (std.mem.eql(u8, key, "instrument_type")) {
            track.instrument_type = try std.fmt.parseInt(u8, value, 10);
        } else if (std.mem.eql(u8, key, "input_device")) {
            track.input_device = try std.fmt.parseInt(u8, value, 10);
        } else if (std.mem.eql(u8, key, "clip_count")) {
            track.clip_count = try parseCount(value, project_mod.MAX_CLIPS);
        }
        return;
    }

    // Effects chain sections
    if (std.mem.endsWith(u8, section, "Effects")) {
        const chain = if (std.mem.eql(u8, section, "MasterEffects"))
            &project.master_effects
        else blk: {
            // Track effects: "Track0Effects" -> 0
            const prefix = "Track";
            const suffix = "Effects";
            if (section.len > prefix.len + suffix.len) {
                const idx_str = section[prefix.len .. section.len - suffix.len];
                const idx = std.fmt.parseInt(usize, idx_str, 10) catch return;
                if (idx < project_mod.TRACK_COUNT) {
                    break :blk &project.tracks[idx].effects_chain;
                }
            }
            return;
        };

        if (std.mem.eql(u8, key, "count")) {
            chain.count = try parseCount(value, project_mod.MAX_EFFECTS);
        } else if (std.mem.eql(u8, key, "bypassed")) {
            chain.bypassed = std.mem.eql(u8, value, "true");
        } else if (std.mem.startsWith(u8, key, "effect")) {
            // Parse effect parameters: effect0_type, effect0_bypassed, effect0_param0, etc.
            try parseEffectParam(chain, key[6..], value);
        }
        return;
    }

    // Clip sections: Track0Clip0, Track0Clip1, etc.
    if (std.mem.startsWith(u8, section, "Track") and std.mem.containsAtLeast(u8, section, 1, "Clip")) {
        // Parse "Track0Clip1" -> track=0, clip=1
        var parts = std.mem.splitSequence(u8, section, "Clip");
        const track_part = parts.next() orelse return;
        const clip_idx_str = parts.next() orelse return;

        if (track_part.len <= 5) return;
        const track_idx = std.fmt.parseInt(usize, track_part[5..], 10) catch return;
        const clip_idx = std.fmt.parseInt(usize, clip_idx_str, 10) catch return;

        if (track_idx >= project_mod.TRACK_COUNT) return;
        if (clip_idx >= project_mod.MAX_CLIPS) return;

        const clip = &project.tracks[track_idx].clips[clip_idx];
        if (std.mem.eql(u8, key, "name")) {
            clip.setName(value);
        } else if (std.mem.eql(u8, key, "file_path")) {
            clip.setFilePath(value);
        } else if (std.mem.eql(u8, key, "color")) {
            clip.color = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.eql(u8, key, "start_time")) {
            clip.start_time = try parseF64In(value, 0.0, MAX_SECONDS);
        } else if (std.mem.eql(u8, key, "duration")) {
            clip.duration = try parseF64In(value, 0.0, MAX_SECONDS);
        } else if (std.mem.eql(u8, key, "source_offset")) {
            clip.source_offset = try parseF64In(value, 0.0, MAX_SECONDS);
        } else if (std.mem.eql(u8, key, "gain")) {
            clip.gain = try parseF32In(value, 0.0, MAX_CLIP_GAIN);
        } else if (std.mem.eql(u8, key, "muted")) {
            clip.muted = std.mem.eql(u8, value, "true");
        }
    }
}

fn parseEffectParam(chain: *EffectsChainState, key_suffix: []const u8, value: []const u8) !void {
    // key_suffix examples: "0_type", "0_bypassed", "0_param_count", "0_param0"
    var parts = std.mem.splitScalar(u8, key_suffix, '_');
    const idx_str = parts.next() orelse return;
    const effect_idx = try std.fmt.parseInt(usize, idx_str, 10);
    if (effect_idx >= project_mod.MAX_EFFECTS) return error.OutOfRange;

    const effect = &chain.effects[effect_idx];
    const field = parts.next() orelse return;

    if (std.mem.eql(u8, field, "type")) {
        effect.effect_type = try std.fmt.parseInt(u8, value, 10);
    } else if (std.mem.eql(u8, field, "bypassed")) {
        effect.bypassed = std.mem.eql(u8, value, "true");
    } else if (std.mem.eql(u8, field, "param")) {
        // "param" followed by "count" or index
        const rest = parts.next() orelse return;
        if (std.mem.eql(u8, rest, "count")) {
            effect.param_count = try parseCount(value, MAX_EFFECT_PARAMS);
        } else {
            const param_idx = try std.fmt.parseInt(usize, rest, 10);
            if (param_idx >= MAX_EFFECT_PARAMS) return error.OutOfRange;
            effect.params[param_idx] = try parseF32In(value, -std.math.floatMax(f32), std.math.floatMax(f32));
        }
    }
}

// =============================================================================
// Tests
// =============================================================================

test "save and load project" {
    const testing = std.testing;
    _ = testing.allocator; // Available for future disk tests

    // Create a project with some state
    var project = Project.init();
    project.header.setName("Test Project");
    project.header.bpm = 140.0;
    project.header.master_volume = 0.8;

    project.tracks[0].setName("Drums");
    project.tracks[0].volume = 0.9;
    project.tracks[0].muted = true;

    project.tracks[1].setName("Bass");
    project.tracks[1].pan = -0.5;

    // Add a clip
    project.tracks[0].clips[0].setName("Kick Pattern");
    project.tracks[0].clips[0].start_time = 1.0;
    project.tracks[0].clips[0].duration = 4.0;
    project.tracks[0].clip_count = 1;

    // Generate INI
    var content_buf: [65536]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &content_buf };
    try writeProjectIni(&writer, &project);

    // Parse it back
    var loaded = Project.init();
    try parseProjectIni(&loaded, writer.getWritten());

    // Verify
    try testing.expectEqualStrings("Test Project", loaded.header.getName());
    try testing.expectApproxEqRel(@as(f32, 140.0), loaded.header.bpm, 0.01);
    try testing.expectApproxEqRel(@as(f32, 0.8), loaded.header.master_volume, 0.01);

    try testing.expectEqualStrings("Drums", loaded.tracks[0].getName());
    try testing.expectApproxEqRel(@as(f32, 0.9), loaded.tracks[0].volume, 0.01);
    try testing.expect(loaded.tracks[0].muted);

    try testing.expectEqualStrings("Bass", loaded.tracks[1].getName());
    try testing.expectApproxEqRel(@as(f32, -0.5), loaded.tracks[1].pan, 0.01);

    try testing.expectEqual(@as(u8, 1), loaded.tracks[0].clip_count);
    try testing.expectEqualStrings("Kick Pattern", loaded.tracks[0].clips[0].getName());
    try testing.expectApproxEqRel(@as(f64, 1.0), loaded.tracks[0].clips[0].start_time, 0.001);
}

test "track 7 settings and MIDI note survive save and reload" {
    const testing = std.testing;
    const allocator = testing.allocator;

    const last: usize = project_mod.TRACK_COUNT - 1;
    try testing.expectEqual(@as(usize, 8), project_mod.TRACK_COUNT);

    midi_clip_clear(@intCast(last));
    defer midi_clip_clear(@intCast(last));
    try testing.expect(midi_clip_add_note(@intCast(last), 1.0, 0.5, 67, 100) != 0);

    var project = Project.init();
    project.tracks[last].setName("Last");
    project.tracks[last].volume = 0.4;
    project.tracks[last].pan = 0.25;
    project.tracks[last].muted = true;
    project.tracks[last].solo = true;
    project.tracks[last].armed = true;

    const dir = "persistence_track7_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};
    try saveProject(allocator, &project, dir);

    // Open must replace whatever the previous session left in memory.
    midi_clip_clear(@intCast(last));
    try testing.expectEqual(@as(c_int, 0), midi_clip_has_notes(@intCast(last)));
    _ = try midi_clip_add_note_extra(@intCast(last - 1));
    defer midi_clip_clear(@intCast(last - 1));

    const loaded = try loadProject(allocator, dir);
    try testing.expectEqualStrings("Last", loaded.tracks[last].getName());
    try testing.expectApproxEqAbs(@as(f32, 0.4), loaded.tracks[last].volume, 0.001);
    try testing.expectApproxEqAbs(@as(f32, 0.25), loaded.tracks[last].pan, 0.001);
    try testing.expect(loaded.tracks[last].muted);
    try testing.expect(loaded.tracks[last].solo);
    try testing.expect(loaded.tracks[last].armed);
    try testing.expectEqual(@as(c_int, 1), midi_clip_has_notes(@intCast(last)));
    try testing.expectEqual(@as(c_int, 1), midi_clip_get_note_count(@intCast(last)));
    // Track 6 had a stale note that was not saved; loading must clear it.
    try testing.expectEqual(@as(c_int, 0), midi_clip_has_notes(@intCast(last - 1)));
}

fn midi_clip_add_note_extra(track: c_int) !void {
    if (midi_clip_add_note(track, 0.0, 1.0, 60, 90) == 0) return error.AddNoteFailed;
}

test "every track's instrument, mixer state and name round-trip through save and load" {
    const testing = std.testing;
    const allocator = testing.allocator;

    var project = Project.init();
    for (0..project_mod.TRACK_COUNT) |i| {
        const track = &project.tracks[i];
        var name_buf: [24]u8 = undefined;
        track.setName(std.fmt.bufPrint(&name_buf, "Voice {d}", .{i}) catch "Voice");
        // Instrument type 0 is a real instrument and must stay distinct from "none" (stored as 0).
        track.instrument_type = if (i == 0) 0 else @intCast(i);
        track.volume = 0.1 * @as(f32, @floatFromInt(i + 1));
        track.pan = -1.0 + 0.25 * @as(f32, @floatFromInt(i));
        track.muted = i % 2 == 0;
        track.solo = i % 3 == 0;
        track.armed = i % 4 == 1;
    }

    const dir = "persistence_roundtrip_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};
    try saveProject(allocator, &project, dir);
    const loaded = try loadProject(allocator, dir);

    for (0..project_mod.TRACK_COUNT) |i| {
        const want = &project.tracks[i];
        const got = &loaded.tracks[i];
        try testing.expectEqualStrings(want.getName(), got.getName());
        try testing.expectEqual(want.instrument_type, got.instrument_type);
        try testing.expectApproxEqAbs(want.volume, got.volume, 0.001);
        try testing.expectApproxEqAbs(want.pan, got.pan, 0.001);
        try testing.expectEqual(want.muted, got.muted);
        try testing.expectEqual(want.solo, got.solo);
        try testing.expectEqual(want.armed, got.armed);
    }
}

test "physical model instruments round-trip through save and load" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const instruments = @import("../instruments/instruments.zig");

    const models = [_]instruments.InstrumentType{ .model_piano, .model_strings, .model_pluck, .model_brass };
    var project = Project.init();
    // The model stores 0 for none and engine type + 1 otherwise (see project_set_track_instrument).
    for (models, 0..) |model, i| {
        project.tracks[i].instrument_type = @intCast(@backingInt(model) + 1);
    }

    const dir = "persistence_models_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};
    try saveProject(allocator, &project, dir);
    const loaded = try loadProject(allocator, dir);

    for (models, 0..) |model, i| {
        try testing.expectEqual(@as(u8, @intCast(@backingInt(model) + 1)), loaded.tracks[i].instrument_type);
        const restored = instruments.getInstrumentType(@as(usize, loaded.tracks[i].instrument_type) - 1);
        try testing.expectEqual(@as(?instruments.InstrumentType, model), restored);
    }
    // Tracks without an instrument stay "none".
    try testing.expectEqual(@as(u8, 0), loaded.tracks[models.len].instrument_type);
}

test "save keeps a track whose MIDI exceeds 32 KB and reports a track that cannot be written" {
    const testing = std.testing;
    const allocator = testing.allocator;

    const track: c_int = 7;
    const note_total: c_int = 2500; // 2500 * 19 bytes is well over 32 KB
    midi_clip_clear(track);
    defer midi_clip_clear(track);
    var i: c_int = 0;
    while (i < note_total) : (i += 1) {
        try testing.expect(midi_clip_add_note(track, @as(f64, @floatFromInt(i)) * 0.25, 0.25, 60, 100) != 0);
    }
    try testing.expectEqual(note_total, midi_clip_get_note_count(track));

    const dir = "persistence_bigmidi_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};

    const project = Project.init();
    try saveProject(allocator, &project, dir);

    midi_clip_clear(track);
    _ = try loadProject(allocator, dir);
    try testing.expectEqual(note_total, midi_clip_get_note_count(track));

    // A track file that cannot be written must fail the save, not vanish.
    const blocked = "persistence_blockedmidi_tmp";
    try sys.makePath(blocked ++ "/midi_track7.bin");
    defer std.Io.Dir.cwd().deleteTree(sys.io(), blocked) catch {};
    try testing.expect(std.meta.isError(saveProject(allocator, &project, blocked)));
}

fn writeTestFile(dir: []const u8, name: []const u8, data: []const u8) !void {
    var path_buf: [256]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buf, "{s}/{s}", .{ dir, name });
    const file = try std.Io.Dir.cwd().createFile(sys.io(), path, .{});
    defer file.close(sys.io());
    try file.writeStreamingAll(sys.io(), data);
}

fn midiBytes(buf: []u8, notes: []const [3]u8) []const u8 {
    // header: clip start 0.0, clip duration 4.0; then per note start k, duration 1.0, pitch, velocity, muted
    var w = FixedBufferWriter{ .buf = buf };
    const head = [_]f64{ 0.0, 4.0 };
    w.writeAll(std.mem.asBytes(&head)) catch unreachable;
    for (notes, 0..) |n, k| {
        const nums = [_]f64{ @floatFromInt(k), 1.0 };
        w.writeAll(std.mem.asBytes(&nums)) catch unreachable;
        w.writeAll(&n) catch unreachable;
    }
    return w.getWritten();
}

test "validateMidi accepts what save writes and names why a file is unusable (B13)" {
    const testing = std.testing;
    var buf: [256]u8 = undefined;
    const good = midiBytes(&buf, &.{ .{ 60, 100, 0 }, .{ 64, 90, 1 } });
    try testing.expect(validateMidi(good) == null);
    try testing.expect(validateMidi(good[0..16]) == null); // a clip with no notes
    try testing.expectEqualStrings("empty", validateMidi("").?);
    try testing.expectEqualStrings("truncated", validateMidi(good[0..15]).?);
    try testing.expectEqualStrings("truncated", validateMidi(good[0 .. good.len - 3]).?);
    try testing.expectEqualStrings("truncated", validateMidi(good[0..100 -| 60]).?);
    // impossible values: pitch and velocity above 127, a muted flag that is not 0 or 1
    var bad: [256]u8 = undefined;
    @memcpy(bad[0..good.len], good);
    bad[16 + 16] = 200;
    try testing.expectEqualStrings("a note has a pitch above 127", validateMidi(bad[0..good.len]).?);
    bad[16 + 16] = 60;
    bad[16 + 17] = 128;
    try testing.expectEqualStrings("a note has a velocity above 127", validateMidi(bad[0..good.len]).?);
    bad[16 + 17] = 100;
    bad[16 + 18] = 7;
    try testing.expectEqualStrings("a note has a bad muted flag", validateMidi(bad[0..good.len]).?);
    bad[16 + 18] = 0;
    const nan = std.math.nan(f64);
    @memcpy(bad[16..24], std.mem.asBytes(&nan));
    try testing.expectEqualStrings("a note starts at a bad position", validateMidi(bad[0..good.len]).?);
    const huge: f64 = 1e300;
    @memcpy(bad[16..24], std.mem.asBytes(&huge));
    try testing.expectEqualStrings("a note starts at a bad position", validateMidi(bad[0..good.len]).?);
    @memcpy(bad[16..24], std.mem.asBytes(&@as(f64, 0.0)));
    @memcpy(bad[24..32], std.mem.asBytes(&@as(f64, 0.0)));
    try testing.expectEqualStrings("a note has a bad length", validateMidi(bad[0..good.len]).?);
    @memcpy(bad[0..8], std.mem.asBytes(&nan));
    try testing.expectEqualStrings("the clip header is damaged", validateMidi(bad[0..good.len]).?);
}

test "a damaged midi_trackN.bin is left out, named, and never half loaded (B13)" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const dir = "persistence_b13_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};

    var project = Project.init();
    try saveProject(allocator, &project, dir);
    var buf: [256]u8 = undefined;
    const good = midiBytes(&buf, &.{ .{ 60, 100, 0 }, .{ 64, 90, 0 }, .{ 67, 80, 0 } });
    try writeTestFile(dir, "midi_track0.bin", good); // valid
    try writeTestFile(dir, "midi_track1.bin", good[0..100 -| 40]); // truncated
    var junk: [4000]u8 = undefined;
    var prng = std.Random.DefaultPrng.init(7);
    prng.random().bytes(&junk);
    try writeTestFile(dir, "midi_track2.bin", &junk); // random bytes
    try writeTestFile(dir, "midi_track3.bin", ""); // empty

    midi_clip_clear(1);
    defer for (0..4) |t| midi_clip_clear(@intCast(t));
    try testing.expect(midi_clip_add_note(1, 0.0, 1.0, 50, 90) != 0); // the old session's note
    var problems = Problems{};
    _ = try loadProjectReport(allocator, dir, &problems);

    try testing.expectEqual(@as(c_int, 3), midi_clip_get_note_count(0));
    try testing.expectEqual(@as(c_int, 0), midi_clip_get_note_count(1));
    try testing.expectEqual(@as(c_int, 0), midi_clip_get_note_count(2));
    try testing.expectEqual(@as(c_int, 0), midi_clip_get_note_count(3));
    try testing.expectEqual(@as(usize, 3), problems.count);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "midi_track1.bin") != null);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "midi_track2.bin") != null);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "midi_track3.bin: empty") != null);
}

test "Problems joins what went wrong and cuts a long list" {
    const testing = std.testing;
    var problems = Problems{};
    try testing.expectEqualStrings("", problems.text());
    problems.add("{s}: truncated", .{"a.bin"});
    problems.add("bpm", .{});
    try testing.expectEqualStrings("a.bin: truncated, bpm", problems.text());
    try testing.expectEqual(@as(usize, 2), problems.count);
    for (0..40) |k| problems.add("problem number {d}", .{k});
    try testing.expect(problems.text().len <= Problems.capacity);
    try testing.expect(std.mem.endsWith(u8, problems.text(), "..."));
    try testing.expectEqual(@as(usize, 42), problems.count);
}

test "project.daw lines and values that cannot be used are named and keep the default (B14)" {
    const testing = std.testing;
    const ini =
        "[Project]\nbpm = 1e30\nmaster_volume = abc\ntime_sig_num = 300\nloop_end = nan\n" ++
        "this line is not a pair\n" ++
        "[Track0]\nvolume = 9\npan = -5\nclip_count = 255\ninstrument_type = 999\n" ++
        "[Track0Effects]\ncount = 99\n" ++
        "[Track1]\nvolume = 0.5\n";
    var project = Project.init();
    var problems = Problems{};
    const seen = parseProjectIniReport(&project, ini, &problems);
    const fresh = Project.init();
    try testing.expect(seen.project);
    try testing.expect(seen.bpm); // the key is there, its value is not usable
    try testing.expectEqual(@as(u8, 0b11), seen.tracks);
    try testing.expectEqual(fresh.header.bpm, project.header.bpm);
    try testing.expectEqual(fresh.header.master_volume, project.header.master_volume);
    try testing.expectEqual(fresh.tracks[0].volume, project.tracks[0].volume);
    try testing.expectEqual(fresh.tracks[0].pan, project.tracks[0].pan);
    try testing.expectEqual(@as(u8, 0), project.tracks[0].clip_count);
    try testing.expectEqual(@as(u8, 0), project.tracks[0].effects_chain.count);
    try testing.expectApproxEqAbs(@as(f32, 0.5), project.tracks[1].volume, 0.001);
    try testing.expectEqual(@as(usize, 10), problems.count);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "bpm") != null);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "line 6") != null);
}

test "a whole project.daw parses without problems (B14)" {
    const testing = std.testing;
    var project = Project.init();
    project.tracks[2].volume = 1.25;
    var buffer: [MAX_PROJECT_FILE_BYTES]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &buffer };
    try writeProjectIni(&writer, &project);
    var loaded = Project.init();
    var problems = Problems{};
    const seen = parseProjectIniReport(&loaded, writer.getWritten(), &problems);
    try testing.expectEqualStrings("", problems.text());
    try testing.expect(seen.project and seen.bpm and seen.master_volume);
    try testing.expectEqual(@as(u8, 0xff), seen.tracks);
    try testing.expectApproxEqAbs(@as(f32, 1.25), loaded.tracks[2].volume, 0.001);
}

test "an unusable project.daw is refused and the session in memory is untouched (B14)" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const dir = "persistence_b14_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};
    defer midi_clip_clear(0);

    var big: [MAX_PROJECT_FILE_BYTES + 1]u8 = undefined;
    @memset(&big, '#');
    var junk: [3000]u8 = undefined;
    var prng = std.Random.DefaultPrng.init(11);
    prng.random().bytes(&junk);
    const cases = [_]struct { data: []const u8, err: anyerror }{
        .{ .data = "", .err = error.ProjectEmpty },
        .{ .data = "\n\n  \n", .err = error.ProjectEmpty },
        .{ .data = &junk, .err = error.ProjectNotText },
        .{ .data = "[Project]\nname = x\x00y\n", .err = error.ProjectNotText },
        .{ .data = "hello\nworld = 1\n[Other]\nbpm = 90\n", .err = error.ProjectNoHeader },
        .{ .data = &big, .err = error.ProjectTooLarge },
    };
    for (cases) |case| {
        midi_clip_clear(0);
        try testing.expect(midi_clip_add_note(0, 0.0, 1.0, 60, 90) != 0); // the session in memory
        try writeTestFile(dir, "project.daw", case.data);
        var problems = Problems{};
        try testing.expectError(case.err, loadProjectReport(allocator, dir, &problems));
        try testing.expectEqual(@as(c_int, 1), midi_clip_get_note_count(0));
    }
}

test "a cut or hand-damaged project.daw opens with what is valid and names the rest (B14)" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const dir = "persistence_b14b_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};

    var project = Project.init();
    project.header.bpm = 99.0;
    project.tracks[0].volume = 0.3;
    var buffer: [MAX_PROJECT_FILE_BYTES]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &buffer };
    try writeProjectIni(&writer, &project);
    const whole = writer.getWritten();

    // cut in the middle of Track1: the header and track 0 are whole, tracks 2 to 7 are gone
    const cut = std.mem.indexOf(u8, whole, "[Track1]") orelse return error.TestUnexpectedResult;
    try writeTestFile(dir, "project.daw", whole[0 .. cut + 12]);
    var problems = Problems{};
    const loaded = try loadProjectReport(allocator, dir, &problems);
    try testing.expectApproxEqAbs(@as(f32, 99.0), loaded.header.bpm, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 0.3), loaded.tracks[0].volume, 0.001);
    try testing.expect(problems.count > 0);
    try testing.expect(std.mem.indexOf(u8, problems.text(), "tracks 3-8 are missing") != null);

    // only [Project] and no bpm: the header is not whole either
    try writeTestFile(dir, "project.daw", "[Project]\nname = x\n");
    var again = Problems{};
    _ = try loadProjectReport(allocator, dir, &again);
    try testing.expect(std.mem.indexOf(u8, again.text(), "bpm is missing") != null);
    try testing.expect(std.mem.indexOf(u8, again.text(), "master_volume is missing") != null);
}

test "a track name read from project.daw follows the rules of set N name (B32)" {
    const testing = std.testing;
    const ini = "[Track0]\nname = Good Name\n[Track1]\nname = a\xe9\x01b\n[Track2]\nname = xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n[Track3]\nname = caf\xc3\xa9\n[Track4]\nname = tab\there\n[Track5]\nname = a\x7fb\n[Track6]\nname = yyyyyyyyyyyyyyyyyyyyyyyy\n";
    var project = Project.init();
    try parseProjectIni(&project, ini);
    try testing.expectEqualStrings("Good Name", project.tracks[0].getName());
    try testing.expectEqualStrings("Track 2", project.tracks[1].getName());
    try testing.expectEqualStrings("Track 3", project.tracks[2].getName());
    try testing.expectEqualStrings("Track 4", project.tracks[3].getName());
    try testing.expectEqualStrings("Track 5", project.tracks[4].getName());
    try testing.expectEqualStrings("Track 6", project.tracks[5].getName());
    try testing.expectEqualStrings("yyyyyyyyyyyyyyyyyyyyyyyy", project.tracks[6].getName());
}

test "a time signature read from project.daw is clamped to 1..32 over 2, 4, 8 or 16, else 4/4 (B36, B37)" {
    const testing = std.testing;
    const cases = [_]struct { ini: []const u8, num: u8, den: u8 }{
        .{ .ini = "[Project]\ntime_sig_num = 6\ntime_sig_den = 8\n", .num = 6, .den = 8 },
        .{ .ini = "[Project]\ntime_sig_num = 0\ntime_sig_den = 4\n", .num = 4, .den = 4 },
        .{ .ini = "[Project]\ntime_sig_num = 99\ntime_sig_den = 4\n", .num = 4, .den = 4 },
        .{ .ini = "[Project]\ntime_sig_num = 3\ntime_sig_den = 5\n", .num = 4, .den = 4 },
        .{ .ini = "[Project]\ntime_sig_num = 3\n", .num = 3, .den = 4 },
        .{ .ini = "[Project]\ntime_sig_den = 8\n", .num = 4, .den = 8 },
        .{ .ini = "[Project]\ntime_sig_num = x\ntime_sig_den = 8\n", .num = 4, .den = 8 },
        .{ .ini = "[Project]\nname = a\n", .num = 4, .den = 4 },
    };
    for (cases) |case| {
        var project = Project.init();
        try parseProjectIni(&project, case.ini);
        try testing.expectEqual(case.num, project.header.time_sig_num);
        try testing.expectEqual(case.den, project.header.time_sig_den);
    }
}

test "the mixer view (shown, compact) round-trips through project.daw and old files keep the defaults (G7)" {
    const testing = std.testing;
    var project = Project.init();
    try testing.expect(project.header.mixer_shown);
    try testing.expect(!project.header.mixer_compact);
    project.header.mixer_shown = false;
    project.header.mixer_compact = true;
    var buffer: [16384]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &buffer };
    try writeProjectIni(&writer, &project);
    var loaded = Project.init();
    try parseProjectIni(&loaded, writer.getWritten());
    try testing.expect(!loaded.header.mixer_shown);
    try testing.expect(loaded.header.mixer_compact);
    // a file written before the keys existed: nothing there, the defaults stay
    var old = Project.init();
    try parseProjectIni(&old, "[Project]\nname = old\nbpm = 100.00\n");
    try testing.expect(old.header.mixer_shown);
    try testing.expect(!old.header.mixer_compact);
    // anything but true or false is ignored
    var odd = Project.init();
    try parseProjectIni(&odd, "[Project]\nmixer_shown = maybe\nmixer_compact = 1\n");
    try testing.expect(odd.header.mixer_shown);
    try testing.expect(!odd.header.mixer_compact);
}

test "project.daw and midi_trackN.bin that are not regular files are refused without reading (B47)" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const dir = "persistence_b47_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};

    const project = Project.init();
    try saveProject(allocator, &project, dir);

    // project.daw is a folder: refused with its own cause
    try std.Io.Dir.cwd().deleteFile(sys.io(), dir ++ "/project.daw");
    try sys.makePath(dir ++ "/project.daw");
    var problems = Problems{};
    try testing.expectError(error.ProjectNotRegular, loadProjectReport(allocator, dir, &problems));
    var buf: [file_error.capacity]u8 = undefined;
    try testing.expectEqualStrings("project.daw is not a regular file", file_error.describe(&buf, error.ProjectNotRegular));

    // a track file that is a folder is named and left out; the session still opens
    try std.Io.Dir.cwd().deleteTree(sys.io(), dir ++ "/project.daw");
    try saveProject(allocator, &project, dir);
    try sys.makePath(dir ++ "/midi_track2.bin");
    var named = Problems{};
    _ = try loadProjectReport(allocator, dir, &named);
    try testing.expect(std.mem.indexOf(u8, named.text(), "midi_track2.bin: is not a regular file") != null);
}

test "every cut of a saved project.daw is reported, never a plain ok, when data after the cut was lost (B48)" {
    const testing = std.testing;
    const allocator = testing.allocator;
    const dir = "persistence_b48_tmp";
    try sys.makePath(dir);
    defer std.Io.Dir.cwd().deleteTree(sys.io(), dir) catch {};

    var project = Project.init();
    project.header.bpm = 99.0;
    project.tracks[7].volume = 0.7;
    project.tracks[7].setName("Last");
    var buffer: [MAX_PROJECT_FILE_BYTES]u8 = undefined;
    var writer = FixedBufferWriter{ .buf = &buffer };
    try writeProjectIni(&writer, &project);
    const whole = writer.getWritten();

    // the whole file is clean
    try writeTestFile(dir, "project.daw", whole);
    var clean = Problems{};
    _ = try loadProjectReport(allocator, dir, &clean);
    try testing.expectEqual(@as(usize, 0), clean.count);

    // the marker is the last line; only the newline after it may be cut without losing anything
    const marker = std.mem.lastIndexOf(u8, whole, "# end") orelse return error.TestUnexpectedResult;
    try testing.expect(marker + "# end".len >= whole.len - 1);
    var cut: usize = 0;
    while (cut < whole.len - 1) : (cut += 1) {
        try writeTestFile(dir, "project.daw", whole[0..cut]);
        var problems = Problems{};
        if (loadProjectReport(allocator, dir, &problems)) |_| {
            if (problems.count == 0) {
                std.debug.print("a cut at byte {d} of {d} opened with no problem\n", .{ cut, whole.len });
                return error.TestUnexpectedResult;
            }
        } else |_| {}
    }

    // a file from an older version has no format key and no marker: still no false alarm
    const old = try std.mem.replaceOwned(u8, allocator, whole, "format = 2\n", "");
    defer allocator.free(old);
    const old_end = std.mem.lastIndexOf(u8, old, "# end") orelse return error.TestUnexpectedResult;
    try writeTestFile(dir, "project.daw", old[0..old_end]);
    var old_problems = Problems{};
    _ = try loadProjectReport(allocator, dir, &old_problems);
    try testing.expectEqual(@as(usize, 0), old_problems.count);
}
