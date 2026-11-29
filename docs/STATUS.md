# Status: v0.1.2 (2026-11-29)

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

## Not done (known, in the release)

Open QA items, most important first:
- **B46** the status bar is never cleared and sometimes shows stale text.
- **U15** no dirty marker in the header or window title.
- **U22** the CLI can hang while a file dialog is open (no timeout).
- **U16** Fit zooms to about 3.4 bars instead of fitting the content.
- **U17** the Full mixer button does nothing at about 920 px window height.
- **U24, U25** the Piano Roll opens empty and does not follow a double-clicked clip; the right panel still shows the quick-start card with a session loaded.
- **U19, U20, U21, U23, U26..U30** polish: Settings dialog style, Save prompt wording, file chooser start folder, narrow-window header, contrast, shortcut discoverability, clip name overlap.
- **B18** export blocks the window while it renders.
- **B13, B14** a corrupt project or MIDI file is not always reported cleanly.
- **F8** note edits cost time linear in the edited track's notes.
- Loop, metronome and count-in do not exist in the engine. Tracks are fixed at 8.
- No auto-updater yet; `seridian version` is a fixed string.
- macOS build and CI are red and not supported in this release.

Not verified in a real window: heights above 1080 px, a real mouse wheel, hover colours, scaled or 4K displays, audio device removal.

## Installing

Linux, x86_64: unpack the release tarball and run `packaging/install.sh` (installs to `/usr/local`, or set `PREFIX`).
Check the tarball against the published sha256.
