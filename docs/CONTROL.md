# Control protocol

Seridian Studio can be driven from scripts and other programs without touching the window. There are two
layers, and both are described here as they behave in this build:

- the **socket**: a line protocol over a Unix socket that the running app listens on;
- the **`seridian` CLI**: validates arguments, sends one line to the socket and prints the reply.

The headless build (`seridian-studio-headless`) answers the same protocol as the window, so everything
below also works on a machine with no display.

Out of scope for now: adding, deleting or colouring tracks. The mixer has a fixed set of 8 tracks.
`set N name` renames one; nothing else about the track list can be changed from the CLI.

## Transport

| Item | Value |
|------|-------|
| Socket | `$XDG_RUNTIME_DIR/seridian.sock`, a Unix stream socket, mode `0600` |
| State file | `$XDG_RUNTIME_DIR/seridian-state.json` (`/tmp/seridian-state.json` when `XDG_RUNTIME_DIR` is unset) |
| Log file | `$XDG_RUNTIME_DIR/seridian-app.log` (`seridian logs [N]`) |

The app creates the socket only when `XDG_RUNTIME_DIR` is set and not empty. The CLI looks in the same
place, so a script that must reach a particular instance sets `XDG_RUNTIME_DIR` for both. A second app
started in the same runtime directory exits with a message naming the running pid.

## Requests and replies

One request is one connection:

1. Connect.
2. Send one command line ending in `\n`.
3. Read one reply line ending in `\n`.
4. The app closes the connection.

Reply forms:

| Reply | Meaning |
|-------|---------|
| `ok` | The command ran. |
| `ok DETAIL` | The command ran and has something to report (`ok playing`, `ok peak 0.704`). |
| `error: MESSAGE` | Nothing was changed. The message says why. |

Limits:

| Limit | Value |
|-------|-------|
| Line length | 128 bytes per request including the newline, so a command is at most 127 bytes. A longer one gets `error: line too long`. |
| Commands per request | One. Anything after the newline, in the same request, is refused with `error: send one command per request` and nothing runs. A NUL byte in the line is refused with `error: the command contains a NUL byte`. |
| Words per line | 8, separated by spaces, tabs or `\r`. More gets `error: too many arguments`. |
| Path length | 1 to 120 bytes, no spaces. A longer one gets `error: path is too long`. A missing path is a usage error (`error: usage: save <path>`), because the line is split on spaces. |
| Client slots | 8 connections at a time. A ninth is closed at once with no reply. |
| Idle client | A client is dropped with no reply after 90 frames without a complete line. That is about 3 seconds in the window, but the headless build spins faster and drops after roughly 10 ms, so send the line right after connecting (QA B28). |
| Reply length | 511 bytes; a longer message is cut. |

The app reads the socket once per frame (about 30 times a second) and runs each command on its UI thread, the
same code the buttons and the piano roll use, so a command takes up to about 35 ms to be answered. Commands from
separate connections run in arrival order.

Relative paths in `save`, `open` and `export` are resolved by the app in the app's working directory. The CLI
turns them into absolute paths against its own directory first; a raw client should send absolute paths.

## Commands

Tracks are numbered 1 to 8 on the wire. `state` numbers them from 0 (`index`).

### Transport and tempo

| Command | Arguments | Reply |
|---------|-----------|-------|
| `play` | none | `ok playing`, or `ok playing (already)` when it was playing. `error: could not start the audio engine` when the engine cannot start. |
| `stop` | none | `ok stopped`, or `ok stopped (already)` when it was stopped. |
| `bpm V` | tempo 20..300 | `ok`. Errors: `usage: bpm <20..300>`, `bpm must be 20..300`. |

| `timesig N/D` | N 1..32, D 2, 4, 8 or 16 | `ok`. Sets the time signature: the ruler, the `Bar N · Beat M` readout and the arrangement length follow it, and `save` writes it. Errors: `usage: timesig <num>/<den>`, `time signature must be 1..32 over 2, 4, 8 or 16, for example 6/8`. |

The tempo counts quarter notes. A bar is N beats of a 1/D note, so it lasts N * 4 / D quarter notes: 4/4 at 120 bpm is
2.0 s, 6/8 is 1.5 s, 3/2 is 3.0 s. A project file with a time signature outside the table above (a `time_sig_num` of 0
or 99, a `time_sig_den` of 3) loads as 4/4.

`play` and `stop` exit 0 either way: "already" is information, not a failure. The reply is printed on stdout.

### Mixer: `set`

`set TRACK FIELD VALUE` (the CLI usage line is `seridian set <track 1..8> gain <0..1.5> | pan <-1..1> |
mute|solo|arm on|off | reverb on|off | reverb wet <0..1> | name TEXT | instrument NAME`).

| Command | Range | Notes |
|---------|-------|-------|
| `set N gain V` | 0..1.5 | `gain must be 0..1.5` |
| `set N pan V` | -1..1 | `pan must be -1..1` |
| `set N mute on\|off` | on, off | `value must be on or off` |
| `set N solo on\|off` | on, off | same |
| `set N arm on\|off` | on, off | same |
| `set N reverb on\|off` | on, off | `on` adds one reverb to the track's effects chain (a second `on` keeps one); `off` removes it. `reverb must be on, off or wet <0..1>`, `that track's effects chain is full`. |
| `set N reverb wet V` | 0..1 | Needs a reverb: `that track has no reverb; run set <track> reverb on first`. `reverb wet must be 0..1`. |
| `set N name TEXT` | 1 to 24 printable ASCII characters, at most 5 words | See below. |
| `set N instrument NAME` | a name from `seridian instruments` | See below. |

Numbers are plain decimals: an optional minus, digits, an optional `.digits` and an optional exponent (`0.5`, `-1`,
`1e2`). Hex (`0x1`), underscores, a leading plus, `.5`, `inf` and `nan` are refused by both the CLI and the app.

Common errors: `track must be 1..8`, `field must be gain, pan, mute, solo, arm, reverb, name or instrument`, and
`usage: set <track> gain|pan|mute|solo|arm|reverb|instrument <value> | set <track> reverb wet <0..1> | set <track> name <text>`.

**Names.** The words after `name` are joined with single spaces, so `set 1 name Bass Line` and
`set 1 name "Bass Line"` give the same name. A name is 1 to 24 characters from printable ASCII (space to `~`),
with no leading, trailing or doubled space and no control characters (tab, newline, DEL and so on), and at most
5 words. Anything else is refused with
`name must be 1 to 24 printable characters (letters, digits, punctuation, spaces) in at most 5 words`.
`state` reports the name in `tracks[].name`; `save` writes it and `open` restores it (an invalid name in a hand-edited project file falls back to `Track N`). Unnamed tracks show as
`Track 1` to `Track 8`.

**Instruments.** `seridian instruments` prints every name, one per line, from the same table the app uses:

```
Keys WavetableSynth SuperSaw FMSynth DrumKit Strings Brass Woodwind Harp DrumKit808 DrumKit909
StringsWarm StringsBright BrassTrumpet BrassHorn ModelStrings ModelPluck ModelBrass ModelClarinet
ModelPiano ModelPercussion
```

A name matches ignoring case and spaces, so `modelpiano`, `ModelPiano` and `Model Piano` pick the same
instrument. (Over the raw socket spaces split words, so send `ModelPiano`; the CLI also accepts the quoted
`"Model Piano"` and sends the listed name.) `state` reports `tracks[].instrument` as the listed name, so the
value read back is a value `set` accepts. An unknown name is refused with the full list:
`unknown instrument; use one of: Keys, WavetableSynth, ...`. The CLI says the same from its side, before it
connects: `unknown instrument 'Nope'; use one of: ...`.

### Notes

| Command | Arguments | Notes |
|---------|-----------|-------|
| `note TRACK PITCH START LENGTH [VELOCITY]` | pitch 0..127, start 0..1000000 beats, length above 0 and up to 1000000 beats, velocity 1..127 (the CLI sends 100 when omitted) | Adds one note to the track's clip and shows that track in the piano roll. |
| `clear TRACK` | track 1..8 | Removes every note on the track. There is no confirmation; the UI's undo covers it. |

Errors: `usage: note <track> <pitch> <start> <length> [velocity]`, `pitch must be 0..127`,
`start must be a number of beats 0..1000000`, `length must be a number of beats above 0 and up to 1000000`,
`velocity must be 1..127`, `could not add that note`. The start and length limit is one constant
(`src/control_limits.zig`) shared by the CLI and the app, so both refuse the same values with the same words.
The CLI adds the offending value: `start must be a number of beats 0..1000000, got '1e9'`.

### Automation and EQ

| Command | Arguments |
|---------|-----------|
| `auto TRACK gain BEAT VALUE` | VALUE 0..1 |
| `auto TRACK pan BEAT VALUE` | VALUE -1..1 |
| `auto TRACK wet BEAT VALUE` | VALUE 0..1; the track needs a reverb (`set N reverb on`) |
| `auto master gain BEAT VALUE` | VALUE 0..1 |
| `auto clear TRACK gain\|pan\|wet` | removes every point of that lane |
| `eq TRACK preset drums\|bass\|pads\|lead\|harp` | adds the preset EQ to the track's chain |
| `eq master tilt on\|off` | master tilt EQ |

BEAT is 0..1000000. A lane holds 128 points. Errors: `beat must be a number of beats 0..1000000`, `value must be 0..1`,
`pan must be -1..1`, `lane must be gain, pan or wet`, `that track has no reverb to automate`, `that lane is
full`, `could not add the automation point`, `could not clear the lane`, `preset must be drums, bass, pads, lead
or harp`, `that track's effects chain is full`, `the master effects chain is full`, plus the `usage:` lines
for `auto` and `eq`.

### View

| Command | Reply |
|---------|-------|
| `view mixer` | `ok mixer shown`. Shows the docked mixer under the arrangement. |
| `view arrange` | `ok mixer hidden`. Hides it: the arrangement takes the room. |
| `view toggle` | Flips it; the reply says which way it went. |
| `view compact` | `ok mixer compact (mixer shown)`, or `(mixer hidden)`, or `(mixer is in its own window)`: it also says whether the mixer is on screen, because compact only changes the strips. The mixer shows as the compact dock, and the mixer strips and the arrangement lanes of the empty tracks at the end are hidden. A track is empty when it has no clips, no notes, no instrument and is not armed; the track the piano roll shows stays, and at least one track is always shown. Empty tracks between used ones stay. |
| `view full` | `ok mixer full (mixer shown)`, with the same three endings. The full channel strips, and every track is shown again. When the window is too short to keep the arrangement its room (a lane and three quarters, or 40 percent of the area below the transport, whichever is more; a 900 px high window is tall enough, one of 880 px or less is not), the full mixer shows as the compact dock instead; `state` says so in `view.mixer_layout`. |

The mixer has three modes: hidden, compact and full. Compact is the compact dock, one slim row under the arrangement with the name, R, M, S, fader and level of the track the piano roll shows, then the master (the master leaves below 1000 px of window width). The default at startup is compact when the window is 1100 px high or less, otherwise full; the compact dock at startup hides no empty track, only `view compact` does.

While the Mixer window is popped out, `view mixer`, `view arrange` and `view toggle` reply `ok mixer is in its own window`:
the choice is kept and applies when the window docks again, but nothing changes on screen now, and the reply says so.

In a compact mixer, `clear N` on the track the piano roll shows moves the piano roll to the last track that still holds
something (track 1 when none does), so the strips and lanes shrink again; a full mixer leaves the selection on N.

Compact only hides what is shown: the session still has 8 tracks, `state` still lists 8 and `save` still writes 8. A
note, an instrument or a clip on a hidden track shows it again. The header of the mixer has a Compact / Full button.

Ctrl+M in the window cycles hidden, compact, full, hidden (the help lists it under View as "Mixer: hidden, compact, full"); it changes the dock only and never hides the empty tracks. It is the Control key on every platform: Super+M
is the window manager's on Linux and Cmd+M minimizes on macOS, so neither is bound. While the Mixer window is
popped out (Ctrl+Shift+M) the docked mixer is collapsed anyway; the choice is kept and applies when the window docks
again. `save` writes the choice into `project.daw` (`mixer_shown` and `mixer_compact`, `true` or `false`) and `open` puts it back; a
project file without the keys, or with another value, opens with the mixer shown and full. Changing the view does not make
the session count as modified. A restart without opening a session shows the default above (the mode is not kept between runs, and a saved session records only shown and compact: a session saved while the dock was the startup default opens full).
`state` reports it as `view.mixer` (wanted), `view.mixer_mode` (`hidden`, `compact` or `full`, as asked for) and `view.mixer_layout` (the same words, as laid out: `full` falls back to `compact` in a short window, and a popped-out mixer leaves nothing docked, so it reads `hidden`). The words are lower case only. The raw socket refuses any other word, or none, with
```
error: usage: view mixer|arrange|toggle|compact|full
```
and the CLI, which checks its arguments before connecting, says which one is wrong and then prints its usage line:
```
error: view takes one word: mixer, arrange, toggle, compact or full (lower case), got 'MIXER'
error: view takes 1 argument, got 2
```
The same goes for a path that is too long for `save`, `open` or `export`: the CLI says
`error: path is too long: 122 bytes, at most 120` (the raw socket says `error: path is too long`), and a path with a space or
a control character is refused with `path must not contain spaces or control characters, got '...'`.

### Files

`save` and `open` keep the whole mixer: track names, instruments, gain, pan, mute, solo, arm, each track's effects chain
(reverb with its wet amount, EQ presets, master tilt) and every automation lane. `open` replaces the effects
and lanes with the saved ones; a project file written before these were saved opens with empty chains.

| Command | Reply |
|---------|-------|
| `save PATH` | `ok`. Creates the folder (and parents), then writes `project.daw` and the per-track MIDI files. |
| `open PATH` | `ok`. Replaces the session with the one in the folder and stops playback. A session whose files are damaged follows the rule below: `ok loaded with problems: <what>` or an `error:`. |
| `export PATH` | `ok peak P` (P is the peak of the 16-bit stereo WAV, three decimals). Playback must be stopped: `stop playback before exporting`. The WAV is as long as the last note or clip ends plus a 2 s tail (10 s for an empty session). A session that would need more than 30 minutes is refused at once with `error: could not export the WAV to PATH: the session is longer than the 30 minute export limit` and no file is written (the render runs on the UI thread, so a longer one would freeze the app; QA B44, a background export is B18). |

**Damaged session files.** `open` never crashes or hangs on a corrupt or cut `project.daw` or `midi_trackN.bin`, and never
loads half of a damaged file in silence. It does one of two things:

1. It refuses: `error: could not open the session PATH: <cause>`, the status bar says `Could not open the session: <cause>`,
   and the session in memory is untouched (notes, mixer and tempo are as they were). This is for a `project.daw` that
   cannot be a project file: `project.daw is empty` (also only blanks), `project.daw is not a text file` (a NUL byte),
   `project.daw has no [Project] section`, `project.daw is larger than 256 KB`, `project.daw is not a regular file`
   (a FIFO, device or folder: it is looked at with stat and never opened, so it cannot block the app). No track file is
   read before `project.daw` is accepted.
2. It loads what is valid and says what it left out: the reply is `ok loaded with problems: <what>` and the status bar
   `Loaded with problems: <what>` (about 10 s). The list is cut with `...` at 160 characters. What is not valid keeps its
   default (`project.daw`) or its track stays empty (`midi_trackN.bin`):
   - a line that is not `key = value`, or outside a section: `line N is not key = value`, `line N is outside a section`;
   - a value that is not a plain decimal or is outside its range: `Section.key is not usable` (bpm 20..300, master volume
     0..1, track gain 0..1.5, pan -1..1, sample rate 8000..384000, clip and effect counts within the maxima, finite times
     and gains, automation points `beat:value`, at most 128 per lane);
   - keys and sections a whole file always has: `bpm is missing`, `master_volume is missing`, `tracks 3-8 are missing`
     (a cut file);
   - a cut file: `save` writes `format = 2` as the first key of `[Project]` and `# end` as the last line. A file that
     has `format = 2` (or more) but does not end with `# end` is `file looks cut off`, wherever the cut is (inside the
     last track, or after the last complete line). Files from before the key, with no `format`, are not checked, so they
     open without a false alarm; only the missing-tracks check applies to them. A cut that loses only the final newline
     loses nothing and is a plain `ok`;
   - a track file that is not a regular file (FIFO, device, folder): `midi_track3.bin: is not a regular file`;
   - a track file that is empty, cut or the wrong size (16 bytes plus 19 per note), has a damaged clip header, more than
     200000 notes, or a note with a start outside 0..1000000 beats, a length that is not above 0, a pitch or velocity above
     127 or a muted flag other than 0 or 1: `midi_track3.bin: truncated`, `midi_track3.bin: a note has a pitch above 127`.
     A damaged track file is not loaded at all, never in part, and the track's old notes are cleared like any other.

   A session that loads with problems opens dirty (`view.dirty` true, dot in the title) because it differs from its file:
   the close prompt fires and the damaged original is only replaced when the user saves. A refused open leaves the
   dirty flag as it was. (QA B47, B48, U31; e2e `special_files_do_not_block`, `cut_project_is_never_plain_ok`,
   `dirty_after_damaged_open`.)

   A session without problems still answers a plain `ok`. A missing `midi_trackN.bin` is not a problem (the track has no
   notes). Unknown keys and sections are ignored, so a newer file still opens. (QA B13, B14; e2e `corrupt_midi_is_reported`,
   `corrupt_project_is_handled`.)

A failure names the path and the cause from the operating system or the engine. Errors for files (the text is
checked against the app by the e2e test `doc_error_texts`):

```
error: could not create the folder /usr/seridian-e2e/x: permission denied
error: could not create the folder /proc/version/x: not a directory
error: could not create the folder /proc/version: not a directory
error: could not open the session /nonexistent-e2e: no project.daw in that folder
error: could not open the session /tmp/x: project.daw is empty
error: could not export the WAV to /proc/version/out.wav: not a directory
error: usage: save <path>
error: usage: open <path>
error: usage: export <path>
error: path is too long
```

The last four are the argument errors: no path or two paths (`usage:`), and a path over 120 bytes.
Writing the session can also fail after the folder exists: `error: could not save the session to PATH: CAUSE`.

Causes include `permission denied`, `no such file or directory`, `not a directory`, `is a directory`,
`no space left on the device`, `read-only file system`, `file name too long`, `already exists`, `invalid path`, `file is busy`,
`no project.daw in that folder`. `the session is longer than the 30 minute export limit`. A cause without a plain wording is reported as `unexpected error (Name)`.

### Errors that apply to every command

`unknown command`, `empty command`, `too many arguments`, `line too long`, `send one command per request`,
`the command contains a NUL byte`.

## CLI-only commands

| Command | What it does |
|---------|--------------|
| `seridian instruments` | Prints the instrument names, one per line. Needs no running app. |
| `seridian state [--wait-ms N]` | Prints the state file. With `--wait-ms N` it waits up to N ms for a write newer than the call. |
| `seridian song [PATH]` | Sends about 1,800 commands that build an 88-bar demo song (5 tracks), then saves it to PATH when given. |
| `seridian version`, `doctor`, `status`, `logs`, `screenshot`, `key`, `click`, `drag`, `wm`, `devices` | Setup, window and desktop tools. They do not use the socket. |

CLI behaviour for the socket commands:

- Arguments are checked before connecting. A bad one prints `error: WHAT is wrong, got 'X'` and the usage line
  on stderr and exits 1; the app is not contacted.
- `app is not running` (exit 1) when nothing listens on the socket.
- An `ok` or `ok DETAIL` reply is printed on stdout and exits 0. An `error: ...` reply is printed on stderr
  and exits 1.
- The CLI never hangs: when the app sends no reply within 5 s it prints
  `error: the app did not answer in 5 s; is a dialog open?` on stderr and exits 1. The app serves the socket from
  its UI thread, so a file chooser or a prompt that is open holds every command until it is closed (`state` still
  answers: it reads a file).

## State JSON

`seridian state` prints the state file as one line of JSON (pipe it to `jq`). The app rewrites it about four
times a second and again after every socket command, before the reply is sent, so `seridian state` right after
a command shows that command's result.

| Field | Type | Meaning |
|-------|------|---------|
| `playing` | bool | Transport is running. |
| `position_seconds` | number | Playhead, 3 decimals. |
| `bpm` | number | Tempo. |
| `master_gain` | number | Master volume. |
| `tracks` | array of 8 | One object per track, below. |
| `piano_roll.track` | int | Track shown in the piano roll (0-based). It follows the last `note` or `clear`. |
| `piano_roll.note_count` | int | Real number of notes on that track. |
| `piano_roll.notes` | array | At most the first 256 notes: `pitch`, `start_beat`, `length_beats`, `selected`. |
| `piano_roll.view` | object | What the piano roll shows: `start_beat` (its first beat), `px_per_beat` (zoom) and `top_pitch` (the pitch of its top row). The roll opens on the notes of its track: when the track it shows changes (`note` on another track, the track menu, `open`) and when the Piano Roll tab is opened, the view starts a beat before the first note, zooms out (8 to 40 px per beat) until the notes fit the grid, and centres the pitches. A track with no notes shows beat 0 at 40 px per beat from pitch 84. |
| `audio.output_device`, `sample_rate`, `buffer_size`, `backend` | | The audio output. `backend` is `none` when no audio server was found. |
| `view.arrangement.empty_hint` | bool | The arrangement shows "No clips in this session yet". It is `false` as soon as there is an audio clip or a track with notes. |
| `view.arrangement.midi_clips`, `preview_notes` | int | MIDI clips drawn on the timeline (one per track with notes) and the preview notes inside them (at most 512 per clip; more notes are thinned evenly). |
| `view.arrangement.seconds` | number | How long the timeline is: the end of the last clip or note rounded up to a whole bar, plus one bar, never below 180 s and never above 3600 s (a note beyond that stays in the session, but the window does not scroll to it). |
| `view.arrangement.visible_start`, `visible_end` | number, number | The part of the timeline on screen, in seconds. Opening a session fits the view to its clips: from a quarter bar before the first clip to a quarter bar after the last (audio clips and the MIDI clip of each track alike, at least 4 bars wide, inside the arrangement), but at most 32 bars wide from the first clip; a longer song scrolls. A session without clips shows the first 24 s. The Fit button does the same without the 32 bar cap. |
| `view.arrangement.preview_rebuilds` | int | MIDI clip previews redrawn since the app started. A note edit redraws the clip of its track only; a tempo change or `open` redraws all of them. |
| `view.ruler.bar_seconds`, `beats_per_bar`, `beat_unit` | number, int, int | The arrangement ruler counts in bars: the length of one bar at the current tempo, its beats, and the note value of a beat (the time signature's denominator). Bar N starts at (N-1) * `bar_seconds`; the transport's `Bar N · Beat M` uses the same rule. |
| `view.title` | string | The title of the main window: `<session> — Seridian Studio` (`• <session> — Seridian Studio` while `view.dirty`). The session is the last part of its folder (so it follows `open`, `save` and a copied folder), else the project name, else `Untitled Session`. |
| `view.status` | string | What the status bar says right now, `""` when it shows its key hint. A message replaces the one before and goes after about 4 s (a failure after 10 s); a failed `open` reads `Could not open the session: <cause>`. |
| `view.right_card` | string | The card at the top of the Session tab of the right panel: `clip_info` while a clip is selected (name, track, start in bars and seconds, length, and the note count of a MIDI clip), `quick_start` ("Build your session") while nothing is selected and the session has no clips and no notes, else `none`. A double click on a clip also makes its track the selected one (the dock, the piano roll and the track FX follow), and a MIDI clip opens in the Piano Roll tab with its notes in view. There is no socket command for a selection, so only `quick_start` and `none` can be seen headless. |
| `view.dirty` | bool | `true` while the session has changes that were not saved: the header and the window title then start with a dot (`• name — Seridian Studio`). `save` and `open` clear it; a note, tempo, mixer or clip edit sets it. |
| `view.chooser_folder`, `view.export_folder`, `view.export_name` | string | Where the file choosers start. Open and Save As start in `chooser_folder`, the folder that holds the session folder; Export starts in `export_folder`, the session folder, and proposes `export_name`, `<session>.wav` (`mix.wav` for an unsaved, unnamed session). The folders are `""` for a session with no folder: the choosers then start in the last folder used, else home. |
| `view.mixer_mode`, `view.mixer_layout` | string, string | `hidden`, `compact` or `full`: the mode asked for, and the layout on screen (a short window shows `full` as `compact`; a popped-out mixer reads `hidden`). |
| `view.compact`, `view.visible_tracks` | bool, int | The mixer is compact, and how many tracks (from track 1) the strips and lanes show: 8 when full. |
| `view.mixer` | bool | The docked mixer is wanted (see `view`). It stays `true` while the Mixer window is open and holds the strips. |

Each track object:

| Field | Type | Meaning |
|-------|------|---------|
| `index` | int | 0 to 7. |
| `name` | string | The track name (`Track N` unless renamed). |
| `gain`, `pan` | number | Same ranges as `set`. |
| `pan_knob.x`, `pan_knob.y` | number | Window position of the pan knob, for UI automation. |
| `muted`, `soloed`, `armed` | bool | |
| `midi_notes` | int | Notes on the track. |
| `instrument` | string | The listed instrument name, or `""` when the track has none. |
| `reverb.present` | bool | The track has a reverb. |
| `reverb.wet` | number | Its wet amount, 0..1 (0 when there is no reverb). |

## Worked examples

Each command below was run against a headless instance. Start one with its own runtime directory:

```sh
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
seridian-studio-headless &
until seridian bpm 120 >/dev/null 2>&1; do sleep 0.2; done
mkdir -p /tmp/seridian-demo
```

### 1. Build a 4-bar loop

A kick on every beat and a bass line, 4 bars of 4 beats at 100 bpm.

```sh
seridian bpm 100
seridian set 1 instrument DrumKit
seridian set 2 instrument WavetableSynth
seridian clear 1
seridian clear 2
for beat in $(seq 0 15); do
  seridian note 1 36 "$beat" 0.5 110
done
for bar in 0 1 2 3; do
  start=$((bar * 4))
  seridian note 2 36 "$start" 1.5 100
  seridian note 2 43 "$((start + 2))" 1.5 100
done
seridian play
seridian state | jq '{playing, bpm, kick_notes: .tracks[0].midi_notes, bass_notes: .tracks[1].midi_notes}'
seridian stop
```

### 2. Render to WAV

Export needs the transport stopped. The reply carries the peak level.

```sh
seridian stop
seridian export /tmp/seridian-demo/loop.wav
ls -l /tmp/seridian-demo/loop.wav
```

Run it after example 1: it prints `ok peak 0.xxx`. A path that cannot be written names the cause, for example
`seridian export /proc/version/a.wav` prints `error: could not export the WAV to /proc/version/a.wav: not a directory`.

### 3. Rename and mix tracks

```sh
seridian set 1 name Drums
seridian set 2 name Bass Line
seridian set 1 gain 0.9
seridian set 2 gain 0.7
seridian set 2 pan -0.3
seridian set 3 mute on
seridian set 2 solo on
seridian set 2 solo off
seridian state | jq -r '.tracks[0:3][] | "\(.index) \(.name) gain=\(.gain) pan=\(.pan) muted=\(.muted)"'
seridian save /tmp/seridian-demo/mix
seridian open /tmp/seridian-demo/mix
```

The names, gains and pans are in `project.daw`; `open` brings them back.

### 4. Add reverb and automate it

Automating `wet` needs a reverb on the track, which `set N reverb on` adds.

```sh
seridian set 2 reverb on
seridian set 2 reverb wet 0.2
seridian auto 2 wet 0 0.1
seridian auto 2 wet 8 0.8
seridian auto 2 wet 16 0.1
seridian state | jq '.tracks[1].reverb'
seridian auto clear 2 wet
seridian set 2 reverb off
```

The first `auto 2 wet` fails with `that track has no reverb to automate` until `reverb on` has run.

### 5. Script a whole song

For a ready-made one, `seridian song /tmp/seridian-demo/song` builds the 88-bar demo and saves it. To write your own,
loop over a section table. This one makes a 16-bar song (intro, verse, chorus, outro) with chords on track 1 and a
bass on track 2:

```sh
#!/usr/bin/env bash
set -eu
seridian bpm 110
seridian set 1 instrument StringsWarm
seridian set 2 instrument WavetableSynth
seridian set 1 name Pad
seridian set 2 name Bass
seridian clear 1
seridian clear 2
chords=(48 53 55 50)          # root of one chord per bar, cycled
bar=0
for section in intro:4 verse:4 chorus:4 outro:4; do
  name=${section%%:*}; bars=${section##*:}
  for _ in $(seq 1 "$bars"); do
    root=${chords[$((bar % 4))]}
    start=$((bar * 4))
    seridian note 1 "$root" "$start" 4 80
    seridian note 1 "$((root + 4))" "$start" 4 80
    seridian note 1 "$((root + 7))" "$start" 4 80
    if [ "$name" != intro ]; then
      for beat in 0 1 2 3; do
        seridian note 2 "$((root - 12))" "$((start + beat))" 0.75 100
      done
    fi
    bar=$((bar + 1))
  done
done
seridian auto master gain 0 0.6
seridian auto master gain 60 1
seridian save /tmp/seridian-demo/song16
seridian export /tmp/seridian-demo/song16.wav
```

### 6. Drive it from Python over the raw socket

No CLI needed: the protocol is one line out, one line back.

```python
import json
import os
import socket

SOCKET = os.environ["XDG_RUNTIME_DIR"] + "/seridian.sock"
STATE = os.environ["XDG_RUNTIME_DIR"] + "/seridian-state.json"


def send(command: str) -> str:
    """Sends one command, returns the reply line ('ok ...' or 'error: ...')."""
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(SOCKET)
        s.sendall(command.encode("ascii") + b"\n")
        s.settimeout(10)
        return s.makefile().readline().rstrip("\n")


def state() -> dict:
    with open(STATE) as f:
        return json.load(f)


assert send("bpm 96") == "ok"
assert send("set 1 name Python") == "ok"
assert send("set 1 instrument Keys") == "ok"
for i, pitch in enumerate([60, 64, 67, 72]):
    assert send(f"note 1 {pitch} {i} 1 100") == "ok"
print(send("play"))                      # ok playing
print(state()["tracks"][0]["name"])      # Python  (the file is fresh once the reply arrives)
print(send("stop"))                      # ok stopped
print(send("set 1 gain 9"))              # error: gain must be 0..1.5
```

Save it as `drive.py` and run `python3 drive.py`.
