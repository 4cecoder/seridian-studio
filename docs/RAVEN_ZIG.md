# Raven in Zig: what is Zig, what is still C, and why

Directive: Raven should all be Zig, not C. This file is the honest inventory (2026-11-29). Line counts are `wc -l`
of the files in the tree.

## Summary

- **The Raven library is 100 % Zig.** Every C and Objective-C source of the library (`src/`, `web/src/`) is
  translated: `vendor/raven/zig/src` (173 files, about 103k lines), listed in `vendor/raven/zig/ported.txt`
  (111 entries, one per translated C source). `vendor/raven/src` contains only headers now.
- **Seridian's build needs no C compiler, CMake or Ninja.** `build.zig` builds `libraven.a` itself from
  `vendor/raven/zig/src/lib_root.zig` (see "Build" below). Only Zig itself (which bundles clang as `zig cc`) and the
  system libraries to link (X11, PulseAudio, PipeWire, ALSA) are needed. Verified by building and running
  `test-raven` and the default install with `PATH` set to the zig directory alone (no `cc`, `cmake`, `ninja`, `python`).
- **What stays C is deliberate or archival**: the public C headers (the C ABI contract), the C originals of the
  tests/examples (kept as the baseline of the translation), two C layout oracles, and archived trees. All listed below.

## Build

| What | How | Needs a C compiler |
|---|---|---|
| `zig build`, `zig build -Dheadless=true` | `addRavenLib` in `build.zig`: static library from `vendor/raven/zig/src/lib_root.zig` plus the modules `raven` (generated API, `src/raven/raven.zig`) and `raven_config` (platform, Vulkan, stb, web, paid switches). Same exported symbols as the CMake library (compared with `nm`: identical, 1455 symbols) | no |
| `zig build test` | engine and libraries, `test-ui`, `test-raven` (below), `raven-examples` (below) | no |
| `zig build test-raven` | the 15 headless Raven test programs (`vendor/raven/tests/*.zig`, same assertions as the `.c` originals), the embedded-font check (`zig/tools/verify_data.zig`), and `zig/lib_root_check.zig` (lib_root.zig imports exactly the sources of ported.txt) | no |
| `zig build raven-examples` | compiles and links 13 example programs (not run: they open a window and want Vulkan) | no |
| `.github/workflows/ci.yml`, `release.yml` | `cmake` and `ninja-build` were removed from the package lists (and the macOS `brew install`) | no |
| `vendor/raven` standalone (`cmake -S vendor/raven`, `zig/check.sh`) | upstream-style build, kept working. CMake runs `zig` to build the Zig object (`cmake/RavenZig.cmake`); `project(... LANGUAGES C)` makes CMake probe a C compiler, `check.sh` needs `cmake` and `ninja`. Its C layout oracles are compiled with `zig cc` since this change | CMake yes (probe); check.sh no (uses `zig cc`) |

`lib_root.zig` replaces the root that CMake generates (`zig/src/root.zig`, not committed). Entries for another window
system, OS, the Vulkan backend or Raven Web are guarded by `raven_config`, as CMake drops them. When someone adds a
file to `ported.txt` they add one line to `lib_root.zig`; `test-raven` fails otherwise. One stale `ported.txt` entry
(`src/widget/watermark.c`, no longer in CMake's source lists, its symbols live in `window.zig`) was removed.

Not covered by `test-raven`: `test_render` (renders real Vulkan frames, needs a driver and a window; skips itself
without one), `zig/tests/*_test.zig` (open an X11 window, even if unmapped), `test_xmlc` and `test_xmlcpp` (see C
below), `test_web` (Raven Web is not built in Seridian).

## Public headers and the generated Zig API

| Files | Lines | Role | Source of truth for `raven.zig`? |
|---|---|---|---|
| `vendor/raven/include/Raven.h`, `include/raven/*.h` (19 headers) | 5 597 | the public C API and ABI: what C, C++, C#, Go, Rust, Python and Lua programs (`bindings/`, `examples/languages/`) include | **Yes.** `zig/src/raven/raven.zig` is generated from them by `zig/tools/gen_public_types.py` (`zig translate-c`, filtered by the clang AST) |
| `vendor/raven/web/include/raven_web.h` | 195 | public API of Raven Web (not built by Seridian) | not translated |
| `vendor/raven/src/**/*.h`, `web/src/web_internal.h` (38 files) | 8 715 | private headers of the old C library. **No C code compiles them any more.** Their content lives in the `*_h.zig` header units | no: the `_h.zig` units are the definition now; the headers remain as the reference of the translation |
| `src/render/vulkan/generated/*_spv.h`, `examples/viewport_vulkan/shaders_spv.h` | ~5 300 | SPIR-V as C arrays | their Zig versions are `*_spv.zig` (`gen_data.py`) |

`gen_public_types.py` needed a C compiler only for clang's JSON AST. It now runs `zig cc -c -Xclang -ast-dump=json`
(the clang bundled with Zig; `-ast-dump` replaces code generation, so `zig cc` exits 1 after printing the AST and the
script only requires that the AST parses). Re-running it with only `zig` and `python3` on `PATH` reproduces
`raven.zig` byte for byte. Python 3 remains a dev-time tool (generators, `embed.py`, bindgen), never a build step.

The public headers must stay: they are the C ABI of an exported library. Rewriting them is not possible without a
Zig-to-header generator, and `raven.zig` is generated from them, not the other way round. Exported symbols are
unchanged by everything in this work.

## Inventory of the C that remains

"Needs C compiler" means: to build or run that file for Seridian's build or its tests.

### Raven library, tests, examples, tools

| File(s) | Lines | Role | Ported? | Needs C compiler |
|---|---|---|---|---|
| `vendor/raven/src/**/*.c`, `web/src/*.c` | 0 | library | all translated (`zig/src`) | no |
| `vendor/raven/tests/test_*.c`, `benchmark.c` (17) | 9 114 | C originals of the tests; kept as the baseline (CMake `RAVEN_TESTS_ZIG=OFF` builds them; `check.sh --make-baseline` records results from them) | yes: each has a `.zig` twin (9 849 lines), 15 run in `zig build test-raven` | no (Zig runs); C twins yes |
| `tests/test_xmlc.xmlc`, `test_xmlcpp.xmlc++` | 2 files | XML plus embedded C / C++, compiled by `ravenc` (Zig) into C, then by a C or C++ compiler. They test the C/C++ language bindings of the XML compiler | no, by design: the C/C++ output is the thing under test | yes |
| `tests/test_render.zig` | 758 (twin of `.c`) | Vulkan frames | ported; not in `test-raven` (needs a GPU and window) | no |
| `vendor/raven/examples/{hello,editor,notepad,workspace,components,memory,themes,overlay,effects,viewport_vulkan,glass,animations,studio}/main.c` (13) | ~3 700 | C originals of the examples | yes: each has `main.zig`. `glass`, `animations`, `studio` were ported in this work. All 13 link in `zig build raven-examples` | no (Zig); C twins yes |
| `examples/browser/main.c` | 133 | Raven Web demo | ported (`main.zig`), not linked by Seridian (needs `raven_web`) | no |
| `examples/viewport_opengl/main.c` | 219 | OpenGL scene in a native child window (GLX, WGL, NSGL by `#if`) | **no**: needs the system GL API per OS, never built by Seridian; open work if wanted | yes |
| `vendor/raven/zig/layout/layout.c` (generated by `gen_public_types.py`), `system_layout.c` | 828 + 37 | oracle of `check.sh` steps 3 and 3b: the C compiler prints sizeof/offsetof of the public types and of pthread/timespec/pollfd/dirent, compared with the Zig printout | no, by design: a Zig layout cannot check itself against the C compiler. Since this work `check.sh` compiles them with `zig cc` | yes, but `zig cc` suffices |
| `vendor/raven/zig/tools/verify_data.c` | 22 | dumped the embedded fonts | **ported** to `verify_data.zig` (compares instead of dumping); runs in `test-raven` and `check.sh`; the `.c` is deleted | no |
| `vendor/raven/tools/license/raven_license.c`, `raven_license_check.c`, `license_format.h` + `third_party/tweetnacl/tweetnacl.c` | 241 + 99 + 270 + tweetnacl | signing and checking of Raven licenses (the paid edition). Raven has no editions or watermark now (`Ris_free_edition` returns false); only `-DRAVEN_BUILD_TOOLS=ON` builds them | **not ported**: dead feature, crypto code (tweetnacl) not worth a rewrite. Recommend removing the tools in a separate decision | yes (CMake tools build only) |
| `vendor/raven/bindings/c++manual/raven.cpp`, `bindings/cpp/example.cpp`, `examples/languages/hello_{c,cpp}` | small | C and C++ bindings and examples of the public API | no, by design: these are the C/C++ consumers of the ABI | yes (their own CMake) |
| `vendor/raven/tools/ravenc/ravenc.zig`, `designer/*.zig` | | the XML compiler and the designer | already Zig (`zig/designer_ported.txt`) | no |
| `vendor/raven/third_party/tweetnacl/tweetnacl.c` | | only used by the license tools above | not ported | with the license tools |

### Archived trees (nothing builds them)

| Tree | Size | What | Builds? | Recommendation |
|---|---|---|---|---|
| `vendor/raven/deprecated-c/` | 122 files, 74 034 lines of C/ObjC | the original C library sources, kept as reference of the translation (tests compare against baselines recorded from them) | nothing in `build.zig`, CI or scripts refers to it; CMake (`vendor/raven/CMakeLists.txt`) does not use it | keep while `zig/check.sh --make-baseline` and PORTING.md are used as the oracle; delete once the baseline is frozen. Your call |
| `deprecated/gtk/` | 12 `.c` (12 354 lines) + `.h` + 2 `.zig` | the old GTK4 UI of the DAW (`GTK4_DEPRECATED.md`: reference only, "will remain until its remaining workflows have been ported") | nothing: no reference in `build.zig`, CI or `tests/` | pure archive (git history has it). Recommend deleting once the remaining workflows listed in GTK4_DEPRECATED.md are ported. Your call; not touched here |

### Outside Raven

No C or C++ source in Seridian's own tree (`src/`, `libs/`, `tests/`) outside `deprecated/` and `vendor/raven`.
`build.zig` has no `addCSourceFile`; the engine links system libraries (`pulse`, `pipewire-0.3`, `asound`, `X11`) by
name only: their `.so` development links must exist, no header is read by a C compiler (all C APIs are declared by
hand in Zig).

## What was changed here, and what was skipped

Done (see `git log`):

1. `libraven.a` is built by `build.zig` (no CMake, Ninja or C compiler); `ported.txt` / `lib_root.zig` drift is a test failure.
2. The 15 headless Raven tests run under `zig build test` (and `test-raven`). Inverting one assertion makes the step fail
   (checked with `test_layout`: `FAIL test_layout.zig:31 ...`, exit 1; same for the font check).
3. `verify_data.c` is Zig; `glass`, `animations`, `studio` examples are Zig; `check.sh` and the generator use `zig cc`.
4. CI no longer installs `cmake`/`ninja`.

Skipped on purpose: license tools and tweetnacl (dead, crypto), `viewport_opengl` (platform GL), `test_xmlc` /
`test_xmlcpp` and the C/C++ bindings (they are C by purpose), `layout.c`/`system_layout.c` (oracles), running the
examples (they open windows), running `test_render` and the X11 `zig/tests` (window/GPU), deleting anything under
`deprecated-c`, `deprecated/gtk` or the C originals (kept as the translation baseline). The standalone CMake build of
`vendor/raven` still exists and still probes a C compiler through `project(LANGUAGES C)`; it is not used by Seridian.

## Removed archives

`vendor/raven/deprecated-c/` (the original C library), `deprecated/gtk/` (the old GTK4 UI) and
`vendor/raven/tools/license/` (license tools of a paid edition that no longer exists) were deleted
at the owner's request. They remain in git history: `git log --diff-filter=D --name-only` finds them,
`git show <commit>^:<path>` restores a file. Mentions of these paths elsewhere in the docs and in
comments of the Zig translations refer to that history. The standalone CMake `ravenc_c_oracle` check
needed `deprecated-c/tools/ravenc/ravenc.c` and no longer has an oracle to compare against.
