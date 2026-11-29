# Status: v0.1.3 (2026-11-29)

An honest list of what is finished and what is not. Plans are in `docs/ROADMAP.md`; every bug, UI/UX
finding and gap is in `docs/QA.md`.

## Done

**Product**
- Arrangement-first window: MIDI clips drawn on the timeline with a note preview, a bars-and-beats ruler that follows tempo and time signature, a playhead that agrees with the Bar/Beat clock.
- Mixer with hidden, compact and full modes (Ctrl+M cycles), pop-out window, responsive header and transport, compact dock, small engine-state chip.
- Meters that show the real level during playback (B45): peak hold since the last frame, dB-scaled bars.
- Physically modelled instruments (21 names, no samples), reverb, EQ presets, automation lanes, WAV export.
- Save, Save As, Open, New, autosave and crash recovery, a save prompt on close, one instance at a time.
- Window title and header name the session from its folder; view state (mixer mode, compact) is saved with the project.
- Time signature (`timesig 6/8`) honoured by the ruler and the readout.
- Export is bounded (content end plus a short tail, refused beyond 30 minutes).

**Command line** (`seridian`, full reference in `docs/CONTROL.md`)
- Drives the running app over a local socket: transport, tempo, tracks, notes, automation, EQ, view, time signature, open, save, export, a demo song. Error messages name the problem.

**Engineering**
- Raven (the UI toolkit) is Zig; Seridian builds and tests with Zig only (no C compiler, CMake or Ninja). The old C archive, the GTK UI and the license tools were removed (in git history).
- Tests: about 1060 unit tests, 214 headless end-to-end checks, UI tests, and the Raven headless tests, all run by `zig build test`.
- Adversarial QA in rounds: roughly 45 bugs and 30 UI/UX items found; the data-loss and correctness ones are fixed (see QA.md for each status).
- CI on Linux, secret scanning, and a release workflow that builds the tarball and checksum from a tag.
- Packaging: `.desktop` file, icon, AppStream metadata, `packaging/install.sh`.

## New in v0.1.3

- Status bar messages expire and name failures; a failed open says why (B46).
- A dot in the header and the window title marks unsaved changes (U15); a session that loads with problems opens marked (U31).
- The CLI gives up after 5 s with a clear message instead of hanging behind a dialog (U22, partly: the app still does not answer while a file chooser is open).
- Save-changes prompt reads Save / Don't Save / Cancel and names the session; file choosers start beside the session; export proposes `<session>.wav` (U20, U21).
- Fit and open show the used range, at most 32 bars on open (U16). Full mixer reachable from about 900 px window height (U17).
- Piano Roll opens on the notes (U24). Double-click a clip selects its track, opens the roll and shows clip info (U25).
- Damaged project and MIDI files: never a crash or a half-loaded session. A bad file is refused (current session untouched) or opens with what is valid and says what was dropped; a cut-off `project.daw` is detected (format 2 with an end marker); FIFOs and devices are refused (B13, B14, B47, B48).
- Tests: 296 headless end-to-end checks, 168 build steps, UI tests; an every-byte truncation sweep of a saved project.

## Not done (known, in the release)

Open QA items, most important first:
- **B18** export blocks the window while it renders; a long export makes the CLI report a misleading timeout (B51).
- **B49** a `midi_trackN.bin` cut exactly on a note boundary loses notes without a warning (the format has no note count).
- **B50** a failed socket `save` leaves the status bar alone; a read-only session folder gives the wrong error text.
- **U19, U23, U26..U30** polish: Settings dialog style, narrow-window header, contrast, shortcut discoverability, clip name overlap.
- **F8** note edits cost time linear in the edited track's notes.
- The Piano Roll has no time ruler; the dock can show the old track after opening another session.
- Loop, metronome and count-in do not exist in the engine. Tracks are fixed at 8.
- No auto-updater yet.
- macOS build and CI are red and not supported in this release.

Not verified in a real window: heights above 1080 px, a real mouse wheel, hover colours, scaled or 4K displays, audio device removal.

## Installing

Linux, x86_64: unpack the release tarball and run `packaging/install.sh` (installs to `/usr/local`, or set `PREFIX`).
Check the tarball against the published sha256.
