# Roadmap

Seridian Studio is a free, open source (Apache-2.0), Linux-first DAW in Zig. It does not copy any
one competitor. It takes the best working habit from each and adds what none of them has: every action
is a command, instruments are physical models that ship in the binary, and the layout is plain text.

Where the product stands today is in `docs/STATUS.md`. Detailed findings are in `docs/QA.md`
(bugs, UI/UX, gaps, features), `docs/COMPETITIVE.md` and `docs/PAIN_POINTS.md`.

The per-release plan, sprints and scope rules are in `docs/RELEASES.md`.

Each release is cut from what is finished. Nothing moves up the list until the item above it is done,
tested (a failing test first), attacked by an adversarial QA pass and looked at in a real window.

## Principles

1. **Own lane.** Borrow habits, not layouts: Ableton's speed of sketching, Pro Tools' editing precision
   and two-monitor workflow, FL Studio's free-floating panels, Logic's included sounds.
2. **Everything is a command.** The GUI, the keyboard, the command palette and the `seridian` CLI call the
   same actions, so any session can be built, changed and rendered from a script.
3. **Nothing to download.** Instruments are physical models. No sample packs.
4. **Never lose work.** Autosave, crash recovery and a save prompt are on by default.
5. **Stays quick.** Real-time audio rules (no allocation, locks or logging on the audio thread) are not negotiable.

## Now: v0.1.x (stabilise)

Goal: a release a producer can open, sketch a song in, save, export and trust.

- Meters that show the real level during playback (B45).
- Honest status bar messages (B46); dirty marker in the header and title (U15).
- The CLI never hangs behind a dialog (U22).
- Fit zooms to the content, the Full mixer button works at common heights, Piano Roll opens on the notes (U16, U17, U24).
- Double-click a clip to open it in the Piano Roll; the right panel shows the selected clip or track (U25).
- Export does not freeze the window (B18).
- Corrupt project and MIDI files give a clear message, never a crash (B13, B14).
- Auto-updater: `seridian update --check` and `update` against GitHub Releases (stable channel).
- macOS CI green, or macOS dropped from the build matrix until it is.

## Next: v0.2 (the layout that is ours)

- Resizable splitters between panels, remembered per project.
- A panel dock: arrangement, piano roll, mixer, inspector, browser, clip launcher can be docked, tabbed, split, collapsed or maximised.
- Detachable windows on any monitor (Pro Tools' Edit and Mix on two screens, FL Studio's floating panels). A layout remembers each window's monitor and size, and falls back to the main monitor if one is missing.
- Workspaces: Arrange, Mix, Edit, Sketch, plus your own, one key to switch.
- `seridian layout save|load|list|reset`. A layout is a small text file you can share and version.
- Command palette (Ctrl+K) listing every action with its shortcut, from the same keymap table as the help screen.
- Track height presets: small, medium, large, fit.

## Then: v0.3 (a complete way of working)

- Loop region and loop playback, metronome, count-in.
- Add, delete, reorder, recolour tracks (the engine is fixed at 8 today).
- Edit modes: grid snap, nudge value, slip and shuffle.
- Undo and redo everywhere.
- Quantize and humanize; MIDI import and export.
- Timeline automation you can draw.
- Sends, return busses and a visible insert chain per track.
- Session view: a grid of clips launched in time (Ableton's strength), Tab to switch.
- Capture MIDI: a rolling buffer of what you just played.

## Later: v0.4 and beyond

- Plugin hosting (CLAP, VST3) in a separate process: a bad plugin cannot take down the session, scanning has a timeout and a cache.
- Audio warp and pitch editing; vocal chain as a device.
- A pattern generator (swing, ghost notes, fills) and per-track macro knobs, so the built-in sounds feel as complete as Logic's.
- One-click master to a loudness target (LUFS).
- Track folders and groups; playlists and comping.
- Keymap presets (Ableton-, Logic-, FL-style) and a visible xrun counter.
- Score view; optional stem separation.

## Not planned

- Bundled sample libraries or loop packs (modelled instruments and the generator replace them). A sampler for your own files is welcome later and is not ruled out.
- Closed formats or hardware lock-in.
- Per-track or per-plugin licensing.

## How a release is cut

1. `docs/STATUS.md` lists what is done and what is not, honestly.
2. Format, headless build, the e2e script and the full test suite pass.
3. A tag `vX.Y.Z` runs `release.yml`, which builds the tarball and its sha256.
4. The tarball is installed with `packaging/install.sh` and opened once in a real window.
