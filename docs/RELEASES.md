# Release plan and scope control

`docs/ROADMAP.md` says where the product is going. This file says what goes into each release, in what
order, and how scope is kept from growing. `docs/STATUS.md` says what the latest release really contains.

## How items are ordered: highest impact first

Score = (how many users hit it) x (how bad it is) / (effort). Bad means, in order: loses work, crashes or
hangs, blocks a normal workflow, looks wrong. Effort is in sprints.

| rank | item | why it comes first |
|------|------|--------------------|
| 1 | Export blocks the window for the whole render (B18, B51) | every user exports; the window looks frozen and the CLI times out |
| 2 | Notes lost without a warning in a cut MIDI file (B49), wrong errors on a read-only folder (B50), slow note edits (F8) | work is lost or the app feels slow in big sessions |
| 3 | No metronome, no count-in, no loop (engine has none) | a producer cannot play or record along; the single biggest missing workflow |
| 4 | Tracks fixed at 8: no add, delete, reorder | every real project outgrows 8 |
| 5 | Undo and redo not everywhere | trust in editing |
| 6 | No auto-updater | needed to ship fixes to users, but only matters once there are users |
| 7 | Layout: splitters, contextual inspector, docking, detachable windows, workspaces | our own lane; large, so it ships in steps |
| 8 | Quantize, MIDI import and export, drawn automation, edit modes, sends | expected, but after the basics work |
| 9 | Polish (Settings dialog, contrast, shortcut hints) | looks, not function; done inside each sprint when it touches the same code |

## The cuts

A cut is a release. A sprint is one unit of work: one agent run with test-first development, an e2e check
per fix, the full suite, a look in a real window on both monitors, and a short adversarial QA pass.
A cut has at most 4 sprints and at most 5 items per sprint.

### v0.1.4 "Never blocks" (2 sprints)
- Sprint 1: export runs off the UI thread with a progress readout and Cancel; the CLI reports "export in progress", not a timeout (B18, B51).
- Sprint 2: MIDI track files carry a note count so a cut file is detected, old files still open (B49); save and permission errors name the real cause and reach the status bar (B50); note edits no longer scale with the track size (F8).

### v0.2.0 "Play along" (3 sprints)
- Sprint 1: metronome (click, volume, on/off) and count-in (0, 1, 2 bars).
- Sprint 2: loop region (drag in the ruler, loop on/off) and loop playback.
- Sprint 3: add, delete, rename and reorder tracks; the saved track count follows.
- Exit extra: undo and redo audited across every edit, with a test per edit type.

### v0.2.1 "Updates" (1 sprint)
- `seridian update --check` and `seridian update` against GitHub Releases (stable only), verifying the published sha256, replacing the install in one step, keeping the old one for rollback. The real build id appears in `seridian version`.
- Decision recorded: macOS is supported again (CI green) or removed from the build matrix.

### v0.3.0 "Our layout" (4 sprints)
- Sprint 1: resizable splitters between panels, remembered per project.
- Sprint 2: contextual right panel (selected clip or track; quick-start only for an empty session), collapsible with a key.
- Sprint 3: panel dock model (dock, tab, split, collapse, maximise); detachable windows on any monitor, remembered with their monitor and size.
- Sprint 4: workspaces (Arrange, Mix, Edit, Sketch, your own), `seridian layout save|load|list|reset`, track height presets, command palette (Ctrl+K).

### v0.4.0 "Edit and arrange" (3 sprints)
- Sprint 1: quantize and humanize; MIDI import and export.
- Sprint 2: drawn timeline automation; edit modes (grid, nudge, slip).
- Sprint 3: sends and return busses with a visible insert chain.

Later, unscheduled: Session view and Capture MIDI, plugin hosting in a separate process, audio warp, pattern generator and macros, LUFS mastering, keymap presets, score view.

Each cut is re-planned only when the one before it ships. Dates are not promised; the order is.

## Rules against scope creep

1. **Scope is frozen when a sprint starts.** The sprint's item list is written in the agent brief and is the only work. The agent is told not to start anything else, and the lead rejects any commit that does.
2. **New findings go to the parking lot, not the sprint.** They are written to `docs/QA.md` with a severity and get ranked with the table above at the next planning.
3. **Only three things may enter a running cut:** data loss, a crash or a hang found by QA in that cut's own changes, or a broken release gate (for example the AVX check). Everything else waits.
4. **Trade, do not add.** A new item may enter a cut only if an item of equal size leaves it, and the swap is written in this file with the reason.
5. **Slipping is allowed, growing is not.** An item that runs long is cut from this release and moved to the next, as export was moved out of v0.1.3. The release ships with what is finished.
6. **Patch releases (x.y.Z) are fixes only.** No new commands, panels or file formats. New features need a minor version.
7. **One agent at a time**, and a sprint is closed only by the gates below, not by the agent saying it is done.
8. **Time box.** A sprint that is not close after about two hours of agent work is stopped and its unfinished items are moved.

## Gates for every sprint
1. Each fix has a unit test that failed first and an e2e check that fails on the old binary.
2. Format, headless build, e2e, full test suite and UI tests pass, re-run by the lead.
3. The lead looks at the change in a real window on both monitors (window crop only).
4. A short adversarial QA pass attacks that sprint's changes; QA findings that are data loss, crash or hang are fixed before the cut, the rest are parked.

## Gates for every cut
1. All sprints closed; `docs/STATUS.md` updated with what is done and what is not.
2. Version bumped in `src/cli/main.zig` and `build.zig.zon`.
3. Tag `vX.Y.Z`; the release workflow passes, including the check that the binaries contain no AVX registers.
4. The tarball is downloaded, its sha256 checked, installed with `packaging/install.sh`, and opened once in a real window with a session loaded and played.
5. A broken release is never deleted: it is flagged as a pre-release with a note, and a new patch version is cut.

## Version numbers
- `0.x.y`: before 1.0, minor versions may change file formats; old project files must still open.
- 1.0 means: the v0.4 list is done, macOS decision made, auto-updater working, no open data-loss bug.
