#!/usr/bin/env bash
# Regression tests for the socket control path (docs/QA.md B11, B15, B16).
#
# Starts the headless app in a private XDG_RUNTIME_DIR (never touches a live
# session), drives it through the real `seridian` CLI and the raw socket, and
# kills only the pid it started.
#
# Usage: tests/e2e/control_regressions.sh [test-name ...]
#   tests: corrupt_project_is_handled, corrupt_midi_is_reported, right_card_follows_session, piano_roll_opens_on_notes, view_fits_content, chooser_defaults, cli_times_out, status_bar, dirty_marker, view_is_saved, export_is_bounded, time_signature, note_edit_rebuilds_one_clip, arrangement_follows_the_song, symlinked_session_saves, compact_mixer, title_follows_session, mixer_modes, ruler_follows_tempo, view_commands, arrangement_shows_midi, open_restores_bpm_and_master, relative_paths_are_absolute, one_command_per_request, single_instance, instruments_round_trip, reverb_from_the_cli, transport_replies, note_limits_agree, file_errors_name_the_cause, state_is_fresh_after_a_command, track_names, effects_survive_save_and_open, open_validates_track_names, auto_beat_limit, plain_decimals_only, doc_error_texts, special_files_do_not_block, cut_project_is_never_plain_ok, dirty_after_damaged_open
# Requires: zig-out/bin/seridian and zig-out/bin/seridian-studio-headless
#   (zig build -Dheadless=true), jq, python3. Exit code 0 when all selected tests pass.

set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CLI="$ROOT/zig-out/bin/seridian"
APP="$ROOT/zig-out/bin/seridian-studio-headless"
PASSED=0
FAILED=0
APP_PID=""
RUNTIME=""
WORK=""

pass() { PASSED=$((PASSED + 1)); echo "  [PASS] $1"; }
fail() { FAILED=$((FAILED + 1)); echo "  [FAIL] $1"; }

cleanup() {
    trap - EXIT INT TERM
    if [ -n "$APP_PID" ] && kill -0 "$APP_PID" 2>/dev/null; then
        kill "$APP_PID" 2>/dev/null
        for _ in $(seq 1 50); do
            kill -0 "$APP_PID" 2>/dev/null || break
            sleep 0.1
        done
        if kill -0 "$APP_PID" 2>/dev/null; then kill -KILL "$APP_PID" 2>/dev/null; fi
        wait "$APP_PID" 2>/dev/null
    fi
    if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
    if [ -n "$RUNTIME" ]; then rm -rf "$RUNTIME"; fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

for need in "$CLI" "$APP"; do
    if [ ! -x "$need" ]; then
        echo "missing $need; build with 'zig build -Dheadless=true'"
        exit 1
    fi
done

RUNTIME="$(mktemp -d)"
chmod 700 "$RUNTIME"
WORK="$(mktemp -d)"
export XDG_RUNTIME_DIR="$RUNTIME"
unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE
# Private config, data and cache too: the app autosaves a recovery copy under the
# config directory, and a leftover copy makes the next start wait on a recovery prompt.
export XDG_CONFIG_HOME="$WORK/config" XDG_DATA_HOME="$WORK/data" XDG_CACHE_HOME="$WORK/cache"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"

# The app's working directory is a directory of its own, so a path resolved in
# the app's directory is told apart from one resolved in the CLI's.
APP_CWD="$WORK/appcwd"
mkdir -p "$APP_CWD"
cd "$APP_CWD" && { "$APP" >"$WORK/app.log" 2>&1 & APP_PID=$!; }
cd "$ROOT" || exit 1

# Ready when the socket answers; the state file is not used for readiness.
READY=0
for _ in $(seq 1 100); do
    if [ "$("$CLI" bpm 120 2>/dev/null)" = "ok" ]; then READY=1; break; fi
    if ! kill -0 "$APP_PID" 2>/dev/null; then break; fi
    sleep 0.2
done
if [ "$READY" -ne 1 ]; then
    echo "app did not answer on the socket within 20s; log:"
    cat "$WORK/app.log"
    exit 1
fi

STATE="$RUNTIME/seridian-state.json"
mkdir -p "$WORK/q1"

state_field() { "$CLI" state >/dev/null 2>&1; jq -r "$1" "$STATE" 2>/dev/null; }

# Polls a numeric state field for up to 10 s until it is within 0.1 of the target.
# Prints the last value read; returns 0 when it matched.
wait_field() {
    local field="$1" target="$2" value=""
    for _ in $(seq 1 50); do
        value="$(state_field "$field")"
        if awk -v v="${value:-x}" -v t="$target" 'BEGIN { exit !(v + 0 > t - 0.1 && v + 0 < t + 0.1 && v != "x") }'; then
            echo "$value"; return 0
        fi
        sleep 0.2
    done
    echo "$value"; return 1
}

# Polls a state field for up to 10 s until it equals the text. Prints the last value read; returns 0 on a match.
wait_text() {
    local field="$1" target="$2" value=""
    for _ in $(seq 1 50); do
        value="$(state_field "$field")"
        if [ "$value" = "$target" ]; then echo "$value"; return 0; fi
        sleep 0.2
    done
    echo "$value"; return 1
}

# Sends raw bytes to the control socket and prints the reply line.
raw_send() {
    python3 -I - "$RUNTIME/seridian.sock" "$1" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.sendall(sys.argv[2].encode("latin-1").decode("unicode_escape").encode("latin-1"))
s.settimeout(10)
print(s.makefile().readline().strip())
PY
}

test_open_restores_bpm_and_master() {
    echo "== open restores bpm and master volume (B11)"
    local dir="$WORK/b11"
    "$CLI" bpm 150 >/dev/null && "$CLI" save "$dir" >/dev/null || { fail "save"; return; }
    sed -i -e 's/^bpm = .*/bpm = 90.00/' -e 's/^master_volume = .*/master_volume = 0.4000/' "$dir/project.daw"
    "$CLI" bpm 77 >/dev/null
    "$CLI" open "$dir" >/dev/null || { fail "open"; return; }
    local bpm master
    bpm="$(wait_field .bpm 90)"
    [ $? -eq 0 ] && pass "bpm restored to 90 (got $bpm)" || fail "bpm restored to 90 (got $bpm)"
    master="$(wait_field .master_gain 0.4)"
    [ $? -eq 0 ] && pass "master volume restored to 0.4 (got $master)" || fail "master volume restored to 0.4 (got $master)"
}

test_relative_paths_are_absolute() {
    echo "== relative save and export paths use the CLI's directory (B15)"
    local cli_cwd="$WORK/clicwd"
    mkdir -p "$cli_cwd"
    (cd "$cli_cwd" && "$CLI" save relsession >/dev/null && "$CLI" export rel.wav >/dev/null) || { fail "save and export reply ok"; return; }
    [ -f "$cli_cwd/relsession/project.daw" ] && pass "save wrote into the CLI's directory" || fail "save wrote into the CLI's directory"
    [ -f "$cli_cwd/rel.wav" ] && pass "export wrote into the CLI's directory" || fail "export wrote into the CLI's directory"
    [ ! -e "$APP_CWD/relsession" ] && [ ! -e "$APP_CWD/rel.wav" ] && pass "nothing landed in the app's directory" || fail "nothing landed in the app's directory"
}

test_one_command_per_request() {
    echo "== several lines in one write are rejected (B16)"
    "$CLI" bpm 100 >/dev/null
    local reply
    reply="$(raw_send 'bpm 111\nbpm 222\n')"
    case "$reply" in
        ok*) fail "two lines in one write must not reply ok (got: $reply)" ;;
        *) pass "two lines in one write rejected (got: $reply)" ;;
    esac
    local bpm
    bpm="$(wait_field .bpm 100)"
    [ $? -eq 0 ] && pass "no line of a rejected request ran (bpm $bpm)" || fail "no line of a rejected request ran (bpm $bpm)"
    reply="$(raw_send 'bpm 133\0junk\n')"
    case "$reply" in
        ok*) fail "an embedded NUL must not reply ok (got: $reply)" ;;
        *) pass "embedded NUL rejected (got: $reply)" ;;
    esac
}

# Counts live processes of this script's app binary that run with our private runtime dir.
count_apps() {
    local n=0 p
    for p in $(pgrep -f "$APP" 2>/dev/null); do
        if tr '\0' '\n' <"/proc/$p/environ" 2>/dev/null | grep -qx "XDG_RUNTIME_DIR=$RUNTIME"; then n=$((n + 1)); fi
    done
    echo "$n"
}

# Stops the app cleanly and starts a fresh one in the same private directories; waits for the socket.
restart_app() {
    kill "$APP_PID" 2>/dev/null
    for _ in $(seq 1 50); do kill -0 "$APP_PID" 2>/dev/null || break; sleep 0.1; done
    wait "$APP_PID" 2>/dev/null
    cd "$APP_CWD" && { "$APP" >"$WORK/app-restart.log" 2>&1 & APP_PID=$!; }
    cd "$ROOT" || return 1
    for _ in $(seq 1 100); do
        if [ "$("$CLI" bpm 120 2>/dev/null)" = "ok" ]; then return 0; fi
        sleep 0.2
    done
    return 1
}

test_single_instance() {
    echo "== a second launch exits 0 with a message; a stale socket does not block start (U10)"
    local err="$WORK/second.err" status started
    local begin end
    begin=$(date +%s)
    timeout 10 "$APP" >"$WORK/second.out" 2>"$err"
    status=$?
    end=$(date +%s)
    [ "$status" -eq 0 ] && pass "second launch exits 0 (got $status)" || fail "second launch exits 0 (got $status)"
    [ $((end - begin)) -le 5 ] && pass "second launch returns quickly" || fail "second launch returns quickly ($((end - begin)) s)"
    grep -q "Seridian Studio is already running (pid $APP_PID)" "$err" && pass "message names the running pid" || fail "message names the running pid (got: $(cat "$err"))"
    [ "$(count_apps)" -eq 1 ] && pass "only one process remains" || fail "only one process remains (got $(count_apps))"
    [ "$("$CLI" bpm 120 2>/dev/null)" = "ok" ] && pass "first instance still answers" || fail "first instance still answers"

    # Kill the first without letting it clean up, so the socket file stays behind.
    kill -KILL "$APP_PID" 2>/dev/null
    wait "$APP_PID" 2>/dev/null
    [ -S "$RUNTIME/seridian.sock" ] && pass "stale socket file left behind" || fail "stale socket file left behind"
    cd "$APP_CWD" && { "$APP" >"$WORK/app2.log" 2>&1 & APP_PID=$!; }
    cd "$ROOT" || return
    started=0
    for _ in $(seq 1 100); do
        if [ "$("$CLI" bpm 120 2>/dev/null)" = "ok" ]; then started=1; break; fi
        kill -0 "$APP_PID" 2>/dev/null || break
        sleep 0.2
    done
    [ "$started" -eq 1 ] && pass "start over a stale socket answers on the socket" || fail "start over a stale socket answers on the socket (log: $(cat "$WORK/app2.log"))"
    [ "$(count_apps)" -eq 1 ] && pass "exactly one process after the restart" || fail "exactly one process after the restart (got $(count_apps))"
}

test_instruments_round_trip() {
    echo "== instruments listing, error text and set/state round trip (G5, B2, B5)"
    local names count name got reply
    names="$("$CLI" instruments)" || { fail "seridian instruments exits 0"; return; }
    count="$(printf '%s\n' "$names" | wc -l)"
    [ "$count" -eq 21 ] && pass "instruments prints 21 names" || fail "instruments prints 21 names (got $count)"
    while IFS= read -r name; do
        "$CLI" set 1 instrument "$name" >/dev/null 2>&1 || { fail "set accepts $name"; continue; }
        got="$(wait_text '.tracks[0].instrument' "$name")" && pass "state reports $name" || fail "state reports $name (got $got)"
    done <<<"$names"
    reply="$(raw_send 'set 2 instrument modelpiano\n')"
    [ "$reply" = "ok" ] && pass "raw set accepts modelpiano" || fail "raw set accepts modelpiano (got $reply)"
    got="$(wait_text '.tracks[1].instrument' ModelPiano)" && pass "state reports ModelPiano" || fail "state reports ModelPiano (got $got)"
    reply="$(raw_send 'set 2 instrument Nope\n')"
    local missing=0
    while IFS= read -r name; do
        case "$reply" in *"$name"*) ;; *) missing=$((missing + 1)) ;; esac
    done <<<"$names"
    [ "$missing" -eq 0 ] && pass "unknown-instrument error lists all names" || fail "unknown-instrument error misses $missing names (got $reply)"
}

test_reverb_from_the_cli() {
    echo "== reverb on, wet and off from the CLI; auto wet works afterwards (G1)"
    local out got
    out="$("$CLI" auto 1 wet 0 0.5 2>&1)" && fail "auto wet must fail before a reverb exists (got: $out)" || pass "auto wet refused without a reverb"
    "$CLI" set 1 reverb on >/dev/null 2>&1 && pass "set 1 reverb on" || fail "set 1 reverb on"
    got="$(wait_text '.tracks[0].reverb.present' true)" && pass "state reports the reverb present" || fail "state reports the reverb present (got $got)"
    "$CLI" set 1 reverb wet 0.4 >/dev/null 2>&1 && pass "set 1 reverb wet 0.4" || fail "set 1 reverb wet 0.4"
    got="$(wait_field '.tracks[0].reverb.wet' 0.4)" && pass "state reports wet 0.4" || fail "state reports wet 0.4 (got $got)"
    [ "$(state_field '.tracks[1].reverb.present')" = "false" ] && pass "other tracks have no reverb" || fail "other tracks have no reverb"
    "$CLI" auto 1 wet 0 0.1 >/dev/null 2>&1 && pass "auto 1 wet works without the UI" || fail "auto 1 wet works without the UI"
    out="$("$CLI" set 2 reverb wet 0.4 2>&1)" && fail "wet without a reverb must fail (got: $out)" || pass "wet without a reverb refused: $out"
    "$CLI" set 1 reverb off >/dev/null 2>&1 && pass "set 1 reverb off" || fail "set 1 reverb off"
    got="$(wait_text '.tracks[0].reverb.present' false)" && pass "state reports the reverb gone" || fail "state reports the reverb gone (got $got)"
}

test_transport_replies() {
    echo "== play and stop report the transport state and whether it changed (G3)"
    local out status
    "$CLI" stop >/dev/null 2>&1
    out="$("$CLI" play 2>&1)"; status=$?
    [ "$out" = "ok playing" ] && [ "$status" -eq 0 ] && pass "play prints 'ok playing', exit 0" || fail "play prints 'ok playing', exit 0 (got '$out', $status)"
    out="$("$CLI" play 2>&1)"; status=$?
    [ "$out" = "ok playing (already)" ] && [ "$status" -eq 0 ] && pass "second play prints 'ok playing (already)', exit 0" || fail "second play (got '$out', $status)"
    out="$("$CLI" stop 2>&1)"; status=$?
    [ "$out" = "ok stopped" ] && [ "$status" -eq 0 ] && pass "stop prints 'ok stopped', exit 0" || fail "stop prints 'ok stopped', exit 0 (got '$out', $status)"
    out="$("$CLI" stop 2>&1)"; status=$?
    [ "$out" = "ok stopped (already)" ] && [ "$status" -eq 0 ] && pass "second stop prints 'ok stopped (already)', exit 0" || fail "second stop (got '$out', $status)"
    out="$(raw_send 'play\n')"
    [ "$out" = "ok playing" ] && pass "raw play replies 'ok playing'" || fail "raw play replies 'ok playing' (got '$out')"
    "$CLI" stop >/dev/null 2>&1
}

test_note_limits_agree() {
    echo "== the CLI and the app agree on the largest note start and length (B3)"
    local reply out
    reply="$(raw_send 'note 1 60 1000001 1\n')"
    [ "$reply" = "error: start must be a number of beats 0..1000000" ] && pass "app rejects start 1000001 with the shared message" || fail "app start message (got '$reply')"
    reply="$(raw_send 'note 1 60 1e9 1\n')"
    [ "$reply" = "error: start must be a number of beats 0..1000000" ] && pass "app rejects start 1e9" || fail "app rejects start 1e9 (got '$reply')"
    reply="$(raw_send 'note 1 60 0 1000001\n')"
    [ "$reply" = "error: length must be a number of beats above 0 and up to 1000000" ] && pass "app rejects length 1000001 with the shared message" || fail "app length message (got '$reply')"
    out="$("$CLI" note 1 60 1e9 1 2>&1)" && fail "CLI rejects start 1e9" || pass "CLI rejects start 1e9 ($(printf '%s' "$out" | head -1))"
    reply="$(raw_send 'note 1 60 1000000 1 90\n')"
    [ "$reply" = "ok" ] && pass "app accepts start 1000000" || fail "app accepts start 1000000 (got '$reply')"
    "$CLI" note 2 60 1000000 1 90 >/dev/null 2>&1 && pass "CLI accepts start 1000000" || fail "CLI accepts start 1000000"
    "$CLI" clear 1 >/dev/null 2>&1; "$CLI" clear 2 >/dev/null 2>&1
}

test_file_errors_name_the_cause() {
    echo "== save, open and export failures name the path and the cause (B6)"
    expect_error "save /usr/seridian-e2e/x" "error: could not create the folder /usr/seridian-e2e/x: permission denied" "$("$CLI" save /usr/seridian-e2e/x 2>&1)"
    expect_error "save under a file" "error: could not create the folder /proc/version/x: not a directory" "$("$CLI" save /proc/version/x 2>&1)"
    expect_error "open a missing folder" "error: could not open the session /nonexistent-e2e: no project.daw in that folder" "$("$CLI" open /nonexistent-e2e 2>&1)"
    expect_error "export under a file" "error: could not export the WAV to /proc/version/out.wav: not a directory" "$("$CLI" export /proc/version/out.wav 2>&1)"
}

expect_error() {
    if [ "$3" = "$2" ]; then pass "$1: $3"; else fail "$1 (want '$2', got '$3')"; fi
}

test_state_is_fresh_after_a_command() {
    echo "== state right after a command shows that command's result (B4)"
    # One process sends the command and reads the state file the moment the reply arrives, so no CLI
    # start-up time hides a lagging snapshot.
    local stale
    stale="$(python3 -I - "$RUNTIME" <<'PY'
import json, socket, sys
runtime = sys.argv[1]
stale = 0
def send(line):
    s = socket.socket(socket.AF_UNIX)
    s.connect(runtime + "/seridian.sock")
    s.sendall((line + "\n").encode())
    s.settimeout(10)
    reply = s.makefile().readline().strip()
    s.close()
    return reply
for i in range(1, 41):
    want = 60 + i
    if send("bpm %d" % want) != "ok":
        stale += 1
        continue
    with open(runtime + "/seridian-state.json") as f:
        if round(json.load(f)["bpm"]) != want:
            stale += 1
    gain = (i % 10) / 10
    if send("set 3 gain %s" % gain) != "ok":
        stale += 1
        continue
    with open(runtime + "/seridian-state.json") as f:
        if abs(json.load(f)["tracks"][2]["gain"] - gain) > 0.002:
            stale += 1
print(stale)
PY
)"
    [ "$stale" = "0" ] && pass "80 command/state pairs, none stale" || fail "$stale of 80 state reads were stale"
    "$CLI" bpm 120 >/dev/null; "$CLI" set 3 gain 0.75 >/dev/null
}

test_track_names() {
    echo "== set N name renames a track; state reports it; save and open keep it (G2, partly)"
    local reply dir="$WORK/names" got
    "$CLI" set 1 name Bass Line >/dev/null 2>&1 && pass "set 1 name Bass Line" || fail "set 1 name Bass Line"
    [ "$(state_field '.tracks[0].name')" = "Bass Line" ] && pass "state reports the new name" || fail "state reports the new name (got $(state_field '.tracks[0].name'))"
    "$CLI" set 2 name "Lead 2" >/dev/null 2>&1 && pass "set 2 name \"Lead 2\"" || fail "set 2 name Lead 2"
    reply="$(raw_send 'set 3 name aaaaaaaaaaaaaaaaaaaaaaaaa\n')"
    case "$reply" in error:*) pass "25 characters refused ($reply)" ;; *) fail "25 characters refused (got $reply)" ;; esac
    reply="$(raw_send 'set 3 name bad\x01name\n')"
    case "$reply" in error:*) pass "control character refused ($reply)" ;; *) fail "control character refused (got $reply)" ;; esac
    reply="$(raw_send 'set 3 name\n')"
    case "$reply" in error:*) pass "missing name refused ($reply)" ;; *) fail "missing name refused (got $reply)" ;; esac
    [ "$(state_field '.tracks[2].name')" != "bad" ] && pass "a refused name changes nothing" || fail "a refused name changes nothing"
    "$CLI" save "$dir" >/dev/null 2>&1 || { fail "save"; return; }
    "$CLI" set 1 name Other >/dev/null 2>&1
    "$CLI" open "$dir" >/dev/null 2>&1 || { fail "open"; return; }
    got="$(wait_text '.tracks[0].name' 'Bass Line')" && pass "open restores the saved name" || fail "open restores the saved name (got $got)"
    [ "$(state_field '.tracks[1].name')" = "Lead 2" ] && pass "second name restored too" || fail "second name restored too"
}

test_effects_survive_save_and_open() {
    echo "== reverb, EQ presets and automation survive save then open in a fresh app (B12, B33)"
    local dir="$WORK/fx" a="$WORK/fx_a.wav" b="$WORK/fx_b.wav" got
    "$CLI" set 1 instrument Keys >/dev/null && "$CLI" clear 1 >/dev/null
    for beat in 0 1 2 3; do "$CLI" note 1 "$((60 + beat))" "$beat" 1 100 >/dev/null; done
    "$CLI" set 1 reverb on >/dev/null && "$CLI" set 1 reverb wet 0.4 >/dev/null || { fail "set reverb"; return; }
    "$CLI" eq 1 preset bass >/dev/null && "$CLI" eq master tilt on >/dev/null || { fail "set eq"; return; }
    "$CLI" auto 1 gain 0 0.3 >/dev/null && "$CLI" auto 1 gain 4 1 >/dev/null || { fail "auto gain"; return; }
    "$CLI" auto 1 wet 0 0.9 >/dev/null && "$CLI" auto master gain 0 0.8 >/dev/null || { fail "auto wet"; return; }
    "$CLI" export "$a" >/dev/null && "$CLI" save "$dir" >/dev/null || { fail "export and save"; return; }
    restart_app || { fail "restart the app"; return; }
    [ "$(state_field '.tracks[0].reverb.present')" = "false" ] && pass "the fresh app starts without the reverb" || fail "the fresh app starts without the reverb"
    "$CLI" open "$dir" >/dev/null || { fail "open"; return; }
    [ "$(state_field '.tracks[0].reverb.present')" = "true" ] && pass "reverb present after open" || fail "reverb present after open"
    got="$(wait_field '.tracks[0].reverb.wet' 0.4)" && pass "reverb wet 0.4 after open" || fail "reverb wet after open (got $got)"
    grep -q "^track_gain_0 = " "$dir/project.daw" && grep -q "^track_wet_0 = " "$dir/project.daw" && pass "project.daw holds the automation lanes" || fail "project.daw holds the automation lanes"
    "$CLI" export "$b" >/dev/null || { fail "export after open"; return; }
    cmp -s "$a" "$b" && pass "the WAV after open is identical to the WAV before save" || fail "the WAV after open differs from the WAV before save ($(cmp "$a" "$b" 2>&1 | head -1))"
    "$CLI" set 1 reverb off >/dev/null; "$CLI" auto clear 1 gain >/dev/null; "$CLI" auto clear 1 wet >/dev/null
}

test_open_validates_track_names() {
    echo "== open falls back to the default name for a bad track name, state stays valid JSON (B32)"
    local dir="$WORK/badnames" names
    "$CLI" save "$dir" >/dev/null || { fail "save"; return; }
    python3 -I - "$dir/project.daw" <<'PY'
import re, sys
path = sys.argv[1]
data = open(path, "rb").read()
bad = {1: b"a\xe9\x01b", 2: b"x" * 100, 3: b"caf\xc3\xa9", 4: b"Fine Name"}
for index, name in bad.items():
    data = re.sub(rb"(\[Track%d\]\nname = )[^\n]*" % index, lambda m: m.group(1) + name, data, count=1)
open(path, "wb").write(data)
PY
    "$CLI" open "$dir" >/dev/null || { fail "open"; return; }
    names="$(python3 -I - "$RUNTIME/seridian-state.json" <<'PY'
import json, sys
state = json.loads(open(sys.argv[1], "rb").read().decode("utf-8", errors="strict"))
print(",".join(t["name"] for t in state["tracks"][1:5]))
PY
)"
    [ "$names" = "Track 2,Track 3,Track 4,Fine Name" ] && pass "bad names fall back, good name kept: $names" || fail "names after open (got '$names')"
}

test_auto_beat_limit() {
    echo "== the CLI and the app agree on the automation beat limit and message (B29)"
    local want="error: beat must be a number of beats 0..1000000" reply out
    for beat in 1000001 inf nan -1; do
        reply="$(raw_send "auto 1 gain $beat 0.5\\n")"
        [ "$reply" = "$want" ] && pass "app rejects auto beat $beat" || fail "app rejects auto beat $beat (got '$reply')"
    done
    reply="$(raw_send 'auto master gain 1000001 0.5\n')"
    [ "$reply" = "$want" ] && pass "app rejects master auto beat 1000001" || fail "app master auto beat (got '$reply')"
    out="$("$CLI" auto 1 gain 1000001 0.5 2>&1 | head -1)"
    [ "$out" = "$want, got '1000001'" ] && pass "CLI says the same: $out" || fail "CLI auto beat message (got '$out')"
    out="$("$CLI" auto master gain 1000001 0.5 2>&1 | head -1)"
    [ "$out" = "$want, got '1000001'" ] && pass "CLI master auto says the same" || fail "CLI master auto message (got '$out')"
    [ "$(raw_send 'auto 1 gain 1000000 0.5\n')" = "ok" ] && pass "beat 1000000 is accepted" || fail "beat 1000000 is accepted"
    "$CLI" auto clear 1 gain >/dev/null
}

test_plain_decimals_only() {
    echo "== numbers are plain decimals on both sides: no hex, underscores or plus signs (B34)"
    local line reply out
    for line in 'set 1 reverb wet 0x1' 'set 1 reverb wet 0x0.8p0' 'set 1 gain 0x1' 'set 1 gain +1' 'set 1 pan 0_5' 'set +1 gain 1' 'bpm 0x78' 'bpm +120' 'bpm 1_20' \
        'note 1 +60 0 1' 'note 1 60 0x1 1' 'note 1 60 0 1 0x64' 'auto 1 gain 0x1 0.5' 'auto 1 gain 0 0x1' 'clear +1'; do
        reply="$(raw_send "$line\\n")"
        case "$reply" in error:*) pass "app refuses '$line'" ;; *) fail "app refuses '$line' (got '$reply')" ;; esac
    done
    "$CLI" set 1 reverb on >/dev/null
    for line in 'set 1 reverb wet 0x1' 'bpm 0x78'; do
        # shellcheck disable=SC2086
        out="$("$CLI" $line 2>&1 | head -1)"
        case "$out" in error:*) pass "CLI refuses '$line'" ;; *) fail "CLI refuses '$line' (got '$out')" ;; esac
    done
    [ "$(state_field '.tracks[0].reverb.wet')" != "1.000" ] && pass "no hex value reached the reverb" || fail "a hex value reached the reverb"
    [ "$(raw_send 'set 1 reverb wet 0.5\n')" = "ok" ] && pass "0.5 is accepted" || fail "0.5 is accepted"
    "$CLI" set 1 reverb off >/dev/null
}

# Every error line quoted in docs/CONTROL.md under "Errors for files" must be exactly what the app says.
test_doc_error_texts() {
    echo "== the error texts quoted in docs/CONTROL.md are the ones the app answers (B30, B31)"
    local doc="$ROOT/docs/CONTROL.md" long expected got
    long="$(printf 'x%.0s' $(seq 1 120))"
    check_doc() { # description, expected line, actual line
        if [ "$3" != "$2" ]; then fail "$1: app says '$3', wanted '$2'"; return; fi
        if grep -qxF -- "$2" "$doc"; then pass "$1: $2"; else fail "$1: docs/CONTROL.md does not quote '$2'"; fi
    }
    check_doc "save into a folder we may not create" "error: could not create the folder /usr/seridian-e2e/x: permission denied" "$("$CLI" save /usr/seridian-e2e/x 2>&1)"
    check_doc "save below a file" "error: could not create the folder /proc/version/x: not a directory" "$("$CLI" save /proc/version/x 2>&1)"
    check_doc "save onto a file" "error: could not create the folder /proc/version: not a directory" "$("$CLI" save /proc/version 2>&1)"
    check_doc "open a missing session" "error: could not open the session /nonexistent-e2e: no project.daw in that folder" "$("$CLI" open /nonexistent-e2e 2>&1)"
    check_doc "export below a file" "error: could not export the WAV to /proc/version/out.wav: not a directory" "$("$CLI" export /proc/version/out.wav 2>&1)"
    check_doc "save without a path" "error: usage: save <path>" "$(raw_send 'save \n')"
    check_doc "open without a path" "error: usage: open <path>" "$(raw_send 'open\n')"
    check_doc "export with two paths" "error: usage: export <path>" "$(raw_send 'export /x /y\n')"
    check_doc "a path over 120 bytes" "error: path is too long" "$(raw_send "save /$long\\n")"
}

test_view_commands() {
    echo "== view mixer|arrange|toggle|compact|full shows and hides the docked mixer (L1)"
    local reply
    [ "$(state_field '.view.mixer')" = "true" ] && pass "the mixer is shown at start" || fail "the mixer is shown at start (got $(state_field '.view.mixer'))"
    reply="$("$CLI" view arrange 2>&1)"
    [ "$reply" = "ok mixer hidden" ] && pass "view arrange: $reply" || fail "view arrange: '$reply'"
    [ "$(state_field '.view.mixer')" = "false" ] && pass "state says the mixer is hidden" || fail "state says the mixer is hidden"
    reply="$("$CLI" view arrange 2>&1)"
    [ "$reply" = "ok mixer hidden" ] && pass "view arrange twice stays hidden" || fail "view arrange twice: '$reply'"
    reply="$("$CLI" view toggle 2>&1)"
    [ "$reply" = "ok mixer shown" ] && pass "view toggle brings it back: $reply" || fail "view toggle: '$reply'"
    [ "$(state_field '.view.mixer')" = "true" ] && pass "state says the mixer is shown" || fail "state says the mixer is shown"
    "$CLI" view arrange >/dev/null 2>&1; reply="$("$CLI" view mixer 2>&1)"
    [ "$reply" = "ok mixer shown" ] && pass "view mixer: $reply" || fail "view mixer: '$reply'"
    reply="$(raw_send 'view hide\n')"
    [ "$reply" = "error: usage: view mixer|arrange|toggle|compact|full" ] && pass "raw socket: $reply" || fail "raw 'view hide': '$reply'"
    reply="$(raw_send 'view\n')"
    [ "$reply" = "error: usage: view mixer|arrange|toggle|compact|full" ] && pass "raw socket, no word: $reply" || fail "raw 'view': '$reply'"
    reply="$("$CLI" view MIXER 2>&1 | head -1)"
    [ "$reply" = "error: view takes one word: mixer, arrange, toggle, compact or full (lower case), got 'MIXER'" ] && pass "CLI names the lower-case rule: $reply" || fail "CLI 'view MIXER': '$reply'"
    reply="$("$CLI" view mixer arrange 2>&1 | head -1)"
    [ "$reply" = "error: view takes 1 argument, got 2" ] && pass "CLI counts the words: $reply" || fail "CLI 'view mixer arrange': '$reply'"
    reply="$("$CLI" save "/tmp/x/$(python3 -I -c "print('c'*115)")" 2>&1 | head -1)"
    [ "$reply" = "error: path is too long: 122 bytes, at most 120" ] && pass "CLI names the length limit: $reply" || fail "CLI long path: '$reply'"
    grep -qF 'error: usage: view mixer|arrange|toggle|compact|full' "$ROOT/docs/CONTROL.md" && pass "docs/CONTROL.md quotes the usage line" || fail "docs/CONTROL.md does not quote the view usage"
}

test_arrangement_shows_midi() {
    echo "== a session with notes draws MIDI clips with a note preview and never says 'No clips' (L2)"
    local t
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    [ "$(state_field '.view.arrangement.empty_hint')" = "true" ] && pass "an empty session shows the hint" || fail "an empty session shows the hint (got $(state_field '.view.arrangement.empty_hint'))"
    [ "$(state_field '.view.arrangement.midi_clips')" = "0" ] && pass "no MIDI clips yet" || fail "no MIDI clips yet"
    "$CLI" note 1 60 0 1 >/dev/null 2>&1; "$CLI" note 1 67 1 1 >/dev/null 2>&1; "$CLI" note 1 72 2 2 >/dev/null 2>&1
    [ "$(wait_text '.view.arrangement.empty_hint' false)" = "false" ] && pass "three notes hide the hint" || fail "three notes hide the hint (got $(state_field '.view.arrangement.empty_hint'))"
    [ "$(state_field '.view.arrangement.midi_clips')" = "1" ] && pass "one MIDI clip on the timeline" || fail "one MIDI clip (got $(state_field '.view.arrangement.midi_clips'))"
    [ "$(state_field '.view.arrangement.preview_notes')" = "3" ] && pass "its preview holds the three notes" || fail "preview notes (got $(state_field '.view.arrangement.preview_notes'))"
    "$CLI" note 4 40 0 1 >/dev/null 2>&1; "$CLI" note 4 41 1 1 >/dev/null 2>&1
    [ "$(wait_text '.view.arrangement.midi_clips' 2)" = "2" ] && pass "a second track makes a second clip" || fail "second clip (got $(state_field '.view.arrangement.midi_clips'))"
    [ "$(state_field '.view.arrangement.preview_notes')" = "5" ] && pass "previews hold 3 + 2 notes" || fail "previews (got $(state_field '.view.arrangement.preview_notes'))"
    "$CLI" note 1 80 3 1 >/dev/null 2>&1
    [ "$(wait_text '.view.arrangement.preview_notes' 6)" = "6" ] && pass "a new note on a clip that exists updates its preview" || fail "preview after a note on an existing clip (got $(state_field '.view.arrangement.preview_notes'))"
    for t in 1 4; do "$CLI" clear "$t" >/dev/null 2>&1; done
    [ "$(wait_text '.view.arrangement.empty_hint' true)" = "true" ] && pass "clearing the notes brings the hint back" || fail "hint after clear (got $(state_field '.view.arrangement.empty_hint'))"
    [ "$(state_field '.view.arrangement.preview_notes')" = "0" ] && pass "and no previews are left" || fail "previews left after clear"
}

test_ruler_follows_tempo() {
    echo "== the ruler counts bars at the session tempo (L3)"
    local dir="$WORK/l3" got
    "$CLI" bpm 120 >/dev/null 2>&1
    got="$(wait_field '.view.ruler.bar_seconds' 2)" && pass "120 bpm: a bar is $got s" || fail "120 bpm: bar_seconds $got, wanted 2"
    [ "$(state_field '.view.ruler.beats_per_bar')" = "4" ] && pass "four beats to the bar" || fail "beats_per_bar $(state_field '.view.ruler.beats_per_bar')"
    "$CLI" bpm 60 >/dev/null 2>&1
    got="$(wait_field '.view.ruler.bar_seconds' 4)" && pass "60 bpm: a bar is $got s" || fail "60 bpm: bar_seconds $got, wanted 4"
    "$CLI" bpm 90 >/dev/null 2>&1
    got="$(wait_field '.view.ruler.bar_seconds' 2.667)" && pass "90 bpm: a bar is $got s" || fail "90 bpm: bar_seconds $got, wanted 2.667"
    "$CLI" save "$dir" >/dev/null 2>&1; "$CLI" bpm 200 >/dev/null 2>&1
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_field '.view.ruler.bar_seconds' 2.667)" && pass "open restores the tempo and the ruler follows ($got s)" || fail "after open: bar_seconds $got, wanted 2.667"
    "$CLI" bpm 120 >/dev/null 2>&1
}

test_status_bar() {
    echo "== the status bar says what failed and clears stale messages (B46)"
    local got dir="$WORK/b46/ok"
    "$CLI" save "$dir" >/dev/null 2>&1
    "$CLI" open "$WORK/b46/nonexistent" >/dev/null 2>&1
    got="$(wait_text '.view.status | startswith("Could not open")' true)" && pass "a failed open says it failed: $(state_field '.view.status')" || fail "a failed open: status '$(state_field '.view.status')'"
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_text '.view.status' 'Session opened from the command socket')" && pass "a good open replaces the failure" || fail "after a good open: status '$got'"
    "$CLI" stop >/dev/null 2>&1
    got="$(wait_text '.view.status' 'Stopped at the beginning')" && pass "stop reports itself" || fail "after stop: status '$got'"
    got="$(wait_text '(.view | has("status")) and (.view.status == "")' true)" && pass "the message expires by itself" || fail "the message did not expire: '$(state_field '.view.status')'"
}

test_dirty_marker() {
    echo "== unsaved changes show in the state and the window title (U15)"
    local dir="$WORK/u15/sess" got dot
    dot="$(printf '\u2022')"
    "$CLI" save "$dir" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "a saved session is clean" || fail "after save: dirty '$got'"
    got="$(state_field '.view.title')"
    case "$got" in "$dot"*) fail "a clean title has a dot: $got" ;; *) pass "clean title has no dot: $got" ;; esac
    "$CLI" note 3 60 0 4 90 >/dev/null 2>&1
    got="$(wait_text '.view.dirty' true)" && pass "a note edit marks the session dirty" || fail "after a note: dirty '$got'"
    got="$(wait_text '.view.title' "$dot sess $(printf '\u2014') Seridian Studio")" && pass "dirty title: $got" || fail "dirty title: '$got'"
    "$CLI" save "$dir" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "save clears it" || fail "after save: dirty '$got'"
    got="$(wait_text '.view.title' "sess $(printf '\u2014') Seridian Studio")" && pass "title is clean again" || fail "title after save: '$got'"
    "$CLI" bpm 133 >/dev/null 2>&1
    got="$(wait_text '.view.dirty' true)" && pass "a tempo change marks it dirty" || fail "after bpm: dirty '$got'"
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "open starts clean" || fail "after open: dirty '$got'"
}

test_cli_times_out() {
    echo "== the CLI gives up after 5 s when the app does not answer (U22)"
    local fake="$WORK/u22" server_pid err code start elapsed
    mkdir -p "$fake" && chmod 700 "$fake"
    python3 -I - "$fake/seridian.sock" <<'PY' &
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(4)
conns = []
end = time.time() + 30
s.settimeout(1)
while time.time() < end:
    try:
        conns.append(s.accept()[0])
    except socket.timeout:
        pass
PY
    server_pid=$!
    for _ in $(seq 1 25); do [ -S "$fake/seridian.sock" ] && break; sleep 0.2; done
    start=$(date +%s)
    err="$(XDG_RUNTIME_DIR="$fake" timeout 15 "$CLI" stop 2>&1 >/dev/null)"; code=$?
    elapsed=$(( $(date +%s) - start ))
    kill "$server_pid" 2>/dev/null; wait "$server_pid" 2>/dev/null
    [ "$code" = "1" ] && pass "exit code 1 (not killed by the test's timeout)" || fail "exit code $code"
    [ "$err" = "error: the app did not answer in 5 s; is a dialog open?" ] && pass "message: $err" || fail "message: '$err'"
    [ "$elapsed" -ge 4 ] && [ "$elapsed" -le 8 ] && pass "gave up after ${elapsed} s" || fail "gave up after ${elapsed} s"
}

test_chooser_defaults() {
    echo "== file choosers start in the session's folder and Export proposes the session name (U21)"
    local dir="$WORK/u21/sess2" got
    "$CLI" save "$dir" >/dev/null 2>&1
    got="$(wait_text '.view.chooser_folder' "$WORK/u21")" && pass "Open and Save As start beside the session: $got" || fail "chooser folder: '$got'"
    got="$(wait_text '.view.export_folder' "$dir")" && pass "Export starts in the session folder" || fail "export folder: '$got'"
    got="$(wait_text '.view.export_name' 'sess2.wav')" && pass "Export proposes $got" || fail "export name: '$got'"
    "$CLI" open "$WORK/u21/sess2" >/dev/null 2>&1
    cp -r "$dir" "$WORK/u21/other" && "$CLI" open "$WORK/u21/other" >/dev/null 2>&1
    got="$(wait_text '.view.export_name' 'other.wav')" && pass "the proposal follows the session: $got" || fail "after open: '$got'"
}

test_title_follows_session() {
    echo "== the window title names the session after open and save as (L4)"
    local a="$WORK/l4/alpha" b="$WORK/l4/beta" got
    "$CLI" save "$a" >/dev/null 2>&1
    got="$(wait_text '.view.title' "alpha $(printf '\u2014') Seridian Studio")" && pass "save: $got" || fail "save: title '$got'"
    "$CLI" save "$b" >/dev/null 2>&1
    got="$(wait_text '.view.title' "beta $(printf '\u2014') Seridian Studio")" && pass "save as another folder: $got" || fail "save as: title '$got' (the stored project name is still alpha)"
    "$CLI" open "$a" >/dev/null 2>&1
    got="$(wait_text '.view.title' "alpha $(printf '\u2014') Seridian Studio")" && pass "open the first again: $got" || fail "open: title '$got'"
    "$CLI" open "$b" >/dev/null 2>&1
    got="$(wait_text '.view.title' "beta $(printf '\u2014') Seridian Studio")" && pass "open the second: $got" || fail "open: title '$got'"
    # a copy of a session keeps its stored project name; the title names the folder it was opened from
    cp -r "$a" "$WORK/l4/gamma-copy"
    "$CLI" open "$WORK/l4/gamma-copy" >/dev/null 2>&1
    got="$(wait_text '.view.title' "gamma-copy $(printf '\u2014') Seridian Studio")" && pass "open a copied folder: $got" || fail "open copy: title '$got'"
}

test_compact_mixer() {
    echo "== a compact mixer hides the empty tracks at the end and never changes the track count (L6)"
    local t reply want dir="$WORK/l6" sections
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; "$CLI" set "$t" arm off >/dev/null 2>&1; done
    "$CLI" note 3 60 0 1 >/dev/null 2>&1
    # a track holds something when it has notes, an instrument or is armed; the piano roll's track stays too
    expected_visible() { "$CLI" state >/dev/null 2>&1; jq '([.tracks[] | select(.instrument != "" or .midi_notes > 0 or .armed) | .index] + [.piano_roll.track] | max) + 1' "$STATE"; }
    [ "$(state_field '.view.compact')" = "false" ] && pass "no empty track is hidden at start (the start mode is the compact dock, not the density)" || fail "empty tracks are hidden at start"
    [ "$(wait_text '.view.visible_tracks' 8)" = "8" ] && pass "full shows 8 tracks" || fail "full shows $(state_field '.view.visible_tracks') tracks"
    reply="$("$CLI" view compact 2>&1)"
    [ "$reply" = "ok mixer compact (mixer shown)" ] && pass "view compact: $reply" || fail "view compact: '$reply'"
    want="$(expected_visible)"
    [ "$(wait_text '.view.visible_tracks' "$want")" = "$want" ] && pass "compact shows $want tracks (the last one with notes, an instrument or the piano roll)" || fail "compact shows $(state_field '.view.visible_tracks'), wanted $want"
    [ "$want" -lt 8 ] && pass "which is fewer than 8" || fail "nothing was hidden: every track holds something, the test cannot tell"
    [ "$(state_field '.view.mixer')" = "true" ] && pass "compact does not hide the mixer" || fail "compact hid the mixer"
    [ "$(state_field '.tracks | length')" = "8" ] && pass "state still lists all 8 tracks" || fail "state lists $(state_field '.tracks | length') tracks"
    "$CLI" note 8 60 0 1 >/dev/null 2>&1
    [ "$(wait_text '.view.visible_tracks' 8)" = "8" ] && pass "a note on track 8 brings its strip and lane back" || fail "after a note on track 8: $(state_field '.view.visible_tracks') tracks"
    "$CLI" clear 8 >/dev/null 2>&1; "$CLI" note 3 62 1 1 >/dev/null 2>&1
    want="$(expected_visible)"
    [ "$(wait_text '.view.visible_tracks' "$want")" = "$want" ] && pass "clearing it and editing track 3 hides it again ($want)" || fail "after clearing: $(state_field '.view.visible_tracks'), wanted $want"
    "$CLI" save "$dir" >/dev/null 2>&1
    sections="$(grep -c '^\[Track[0-9]\]' "$dir/project.daw")"
    [ "$sections" = "8" ] && pass "the saved project still holds 8 tracks" || fail "the saved project holds $sections tracks"
    reply="$("$CLI" view full 2>&1)"
    [ "$reply" = "ok mixer full (mixer shown)" ] && pass "view full: $reply" || fail "view full: '$reply'"
    [ "$(wait_text '.view.visible_tracks' 8)" = "8" ] && pass "full shows 8 tracks again" || fail "full shows $(state_field '.view.visible_tracks')"
    # U13: clearing the track the piano roll shows lets the compact mixer shrink again
    "$CLI" view compact >/dev/null 2>&1
    "$CLI" note 7 60 0 1 >/dev/null 2>&1
    [ "$(wait_text '.view.visible_tracks' 7)" = "7" ] && pass "a note on track 7 shows 7 tracks" || fail "after a note on track 7: $(state_field '.view.visible_tracks')"
    "$CLI" clear 7 >/dev/null 2>&1
    want="$(expected_visible)"
    [ "$(wait_text '.view.visible_tracks' "$want")" = "$want" ] && [ "$want" -lt 7 ] && pass "clear 7 shrinks the compact mixer to $want tracks" || fail "after clear 7: $(state_field '.view.visible_tracks') tracks, wanted $want (below 7)"
    [ "$(state_field '.piano_roll.track')" = "$((want - 1))" ] && pass "the piano roll follows to track $want" || fail "the piano roll shows track $(state_field '.piano_roll.track')"
    "$CLI" view full >/dev/null 2>&1
    for t in 3; do "$CLI" clear "$t" >/dev/null 2>&1; done
}

test_mixer_modes() {
    echo "== the mixer starts as the compact dock in a window up to 1100 px high; view words and layout (U15)"
    local reply
    # runs first in the full run: it reads the state the app starts in
    # the headless window is 1440x920: the default is the compact dock, and it is on screen as such
    [ "$(state_field '.view.mixer_mode')" = "compact" ] && pass "the mixer starts compact (window 920 px high)" || fail "start mode: $(state_field '.view.mixer_mode')"
    [ "$(state_field '.view.mixer_layout')" = "compact" ] && pass "and the compact dock is what is laid out" || fail "start layout: $(state_field '.view.mixer_layout')"
    reply="$("$CLI" view full 2>&1)"
    [ "$reply" = "ok mixer full (mixer shown)" ] && pass "view full keeps its reply: $reply" || fail "view full: '$reply'"
    [ "$(wait_text '.view.mixer_mode' full)" = "full" ] && pass "view full asks for the full mixer" || fail "mode after view full: $(state_field '.view.mixer_mode')"
    # 920 px keeps the arrangement its minimum (a lane and three quarters) next to the full mixer (U17, layout_math.planBody)
    [ "$(wait_text '.view.mixer_layout' full)" = "full" ] && pass "which a 920 px window lays out as the full mixer (U17)" || fail "layout after view full: $(state_field '.view.mixer_layout')"
    reply="$("$CLI" view arrange 2>&1)"
    [ "$reply" = "ok mixer hidden" ] && [ "$(wait_text '.view.mixer_mode' hidden)" = "hidden" ] && [ "$(state_field '.view.mixer_layout')" = "hidden" ] && pass "view arrange hides it: mode and layout hidden" || fail "view arrange: '$reply' mode $(state_field '.view.mixer_mode')"
    reply="$("$CLI" view toggle 2>&1)"
    [ "$reply" = "ok mixer shown" ] && [ "$(wait_text '.view.mixer_mode' full)" = "full" ] && pass "view toggle brings back what was asked for (full)" || fail "view toggle: '$reply' mode $(state_field '.view.mixer_mode')"
    reply="$("$CLI" view compact 2>&1)"
    [ "$reply" = "ok mixer compact (mixer shown)" ] && [ "$(wait_text '.view.mixer_mode' compact)" = "compact" ] && pass "view compact: mode compact, $reply" || fail "view compact: '$reply' mode $(state_field '.view.mixer_mode')"
    "$CLI" view full >/dev/null 2>&1
}

test_symlinked_session_saves() {
    echo "== a session folder that is a symlink can be opened and saved again (B39)"
    local real="$WORK/b39/real" link="$WORK/b39/lnk" reply
    mkdir -p "$WORK/b39"
    "$CLI" note 2 60 0 1 >/dev/null 2>&1
    "$CLI" save "$real" >/dev/null 2>&1 || { fail "save the real folder"; return; }
    ln -s "$real" "$link"
    "$CLI" open "$link" >/dev/null 2>&1 && pass "open through the link" || fail "open through the link"
    "$CLI" bpm 133 >/dev/null 2>&1
    reply="$("$CLI" save "$link" 2>&1)"
    [ "$reply" = "ok" ] && pass "save onto the link: $reply" || fail "save onto the link: '$reply'"
    grep -q '^bpm = 133' "$real/project.daw" && pass "the save landed in the real folder" || fail "the real folder did not get the new bpm"
    "$CLI" clear 2 >/dev/null 2>&1
}

test_arrangement_follows_the_song() {
    echo "== the arrangement is as long as the song needs, between 180 s and an hour (B43)"
    local t got
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" bpm 60 >/dev/null 2>&1
    got="$(wait_field .view.arrangement.seconds 180)" && pass "an empty session is 180 s: $got" || fail "an empty session: $got"
    "$CLI" note 3 60 700 1 >/dev/null 2>&1
    # a note ends at 701 s, a 4/4 bar is 4 s at 60 bpm: 176 bars end at 704 s, one more bar is 708 s
    got="$(wait_field .view.arrangement.seconds 708)" && pass "a note at beat 700 gives 708 s: $got" || fail "a note at beat 700: $got (wanted 708)"
    "$CLI" bpm 120 >/dev/null 2>&1
    # 120 bpm: the note ends at 350.5 s, a bar is 2 s: 176 bars is 352 s, plus one bar is 354 s
    got="$(wait_field .view.arrangement.seconds 354)" && pass "doubling the tempo gives 354 s: $got" || fail "at 120 bpm: $got (wanted 354)"
    "$CLI" clear 3 >/dev/null 2>&1; "$CLI" note 3 60 1000000 1 >/dev/null 2>&1
    got="$(wait_field .view.arrangement.seconds 3600)" && pass "a note at beat 1000000 is capped at 3600 s: $got" || fail "far note: $got (wanted 3600)"
    "$CLI" clear 3 >/dev/null 2>&1
    got="$(wait_field .view.arrangement.seconds 180)" && pass "clearing it returns to 180 s: $got" || fail "after clear: $got"
}

test_note_edit_rebuilds_one_clip() {
    echo "== a note edit redraws the clip of its track only (B38)"
    local t before after
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    for t in 2 4 6 7; do "$CLI" note "$t" 60 0 1 >/dev/null 2>&1; done
    before="$(state_field .view.arrangement.preview_rebuilds)"
    "$CLI" note 4 62 1 1 >/dev/null 2>&1
    after="$(state_field .view.arrangement.preview_rebuilds)"
    [ "$((after - before))" = "1" ] && pass "one note on a track with 4 clips on the timeline redrew $((after - before)) clip" || fail "one note redrew $((after - before)) clips, wanted 1"
    before="$after"
    "$CLI" note 7 62 1 1 >/dev/null 2>&1; "$CLI" note 7 64 2 1 >/dev/null 2>&1
    after="$(state_field .view.arrangement.preview_rebuilds)"
    [ "$((after - before))" = "2" ] && pass "two notes redrew 2 clips" || fail "two notes redrew $((after - before)) clips, wanted 2"
    before="$after"
    "$CLI" bpm 90 >/dev/null 2>&1
    after="$(state_field .view.arrangement.preview_rebuilds)"
    [ "$((after - before))" = "4" ] || [ "$((after - before))" = "0" ] && pass "a tempo change redraws every clip or none ($((after - before)))" || fail "a tempo change redrew $((after - before)) clips"
    for t in 2 4 6 7; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" bpm 120 >/dev/null 2>&1
}

test_time_signature() {
    echo "== the time signature is settable, honoured by the ruler and saved (B36, B37, G8)"
    local t reply got dir="$WORK/g8"
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" bpm 120 >/dev/null 2>&1
    reply="$("$CLI" timesig 6/8 2>&1)"
    [ "$reply" = "ok" ] && pass "timesig 6/8: $reply" || fail "timesig 6/8: '$reply'"
    got="$(wait_field .view.ruler.bar_seconds 1.5)" && pass "a 6/8 bar is 1.5 s at 120 bpm: $got" || fail "6/8 bar_seconds $got"
    [ "$(state_field '.view.ruler.beats_per_bar')" = "6" ] && [ "$(state_field '.view.ruler.beat_unit')" = "8" ] && pass "state reports 6 beats of 1/8" || fail "state reports $(state_field '.view.ruler')"
    "$CLI" save "$dir" >/dev/null 2>&1
    grep -q '^time_sig_num = 6' "$dir/project.daw" && grep -q '^time_sig_den = 8' "$dir/project.daw" && pass "the saved project holds 6/8" || fail "project.daw: $(grep time_sig "$dir/project.daw" | tr '\n' ' ')"
    "$CLI" timesig 3/4 >/dev/null 2>&1
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_field .view.ruler.bar_seconds 1.5)" && [ "$(state_field '.view.ruler.beat_unit')" = "8" ] && pass "open brings 6/8 back: $got" || fail "after open: $(state_field '.view.ruler')"
    for bad in 0/4 4/3 33/4 x 4 6/8/2; do
        reply="$(raw_send "timesig $bad\n")"
        case "$reply" in "error: time signature must be"*|"error: usage: timesig"*) pass "timesig $bad refused: $reply" ;; *) fail "timesig $bad answered '$reply'" ;; esac
    done
    [ "$(state_field '.view.ruler.beats_per_bar')" = "6" ] && pass "a refused signature changed nothing" || fail "a refused signature changed the ruler"
    sed -i 's/^time_sig_num.*/time_sig_num = 0/; s/^time_sig_den.*/time_sig_den = 3/' "$dir/project.daw"
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_field .view.ruler.bar_seconds 2.0)" && [ "$(state_field '.view.ruler.beats_per_bar')" = "4" ] && pass "a damaged signature in the file loads as 4/4: $got" || fail "damaged signature: $(state_field '.view.ruler')"
    sed -i 's/^time_sig_num.*/time_sig_num = 99/; s/^time_sig_den.*/time_sig_den = 4/' "$dir/project.daw"
    "$CLI" open "$dir" >/dev/null 2>&1
    [ "$(wait_text '.view.ruler.beats_per_bar' 4)" = "4" ] && pass "99 beats per bar loads as 4/4" || fail "99/4: $(state_field '.view.ruler')"
    "$CLI" timesig 4/4 >/dev/null 2>&1
}

test_export_is_bounded() {
    echo "== an export of a huge session is refused at once, a normal one has a tail (B44)"
    local t reply start elapsed out="$WORK/b44.wav" frames
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" bpm 120 >/dev/null 2>&1
    "$CLI" note 2 64 1000000 1 >/dev/null 2>&1
    start=$(date +%s)
    reply="$("$CLI" export "$out" 2>&1)"
    elapsed=$(( $(date +%s) - start ))
    case "$reply" in *"30 minute export limit"*) pass "refused: $reply" ;; *) fail "export answered '$reply'" ;; esac
    [ "$elapsed" -lt 10 ] && pass "answered in ${elapsed} s" || fail "took ${elapsed} s"
    [ ! -e "$out" ] && pass "no WAV left behind" || fail "a WAV was left behind"
    [ "$("$CLI" bpm 121 2>&1)" = "ok" ] && pass "the app still answers" || fail "the app does not answer"
    "$CLI" clear 2 >/dev/null 2>&1
    "$CLI" note 2 64 0 4 >/dev/null 2>&1
    reply="$("$CLI" export "$out" 2>&1)"
    case "$reply" in "ok peak "*) pass "a normal session exports: $reply" ;; *) fail "normal export: '$reply'" ;; esac
    # 4 beats at 121 bpm end at 1.98 s, plus the 2 s tail
    frames="$(python3 -I -c "import wave,sys; w=wave.open(sys.argv[1]); print(round(w.getnframes()/w.getframerate(),1))" "$out" 2>/dev/null)"
    [ "$frames" = "4.0" ] && pass "its length is the end of the note plus the tail: $frames s" || fail "length $frames s, wanted 4.0"
    "$CLI" clear 2 >/dev/null 2>&1; "$CLI" bpm 120 >/dev/null 2>&1
}

test_view_is_saved() {
    echo "== the mixer view (shown, compact) is saved in project.daw and restored by open (G7)"
    local dir="$WORK/g7" t
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" note 2 60 0 1 >/dev/null 2>&1
    "$CLI" view arrange >/dev/null 2>&1; "$CLI" view compact >/dev/null 2>&1
    "$CLI" save "$dir" >/dev/null 2>&1
    grep -q '^mixer_shown = false' "$dir/project.daw" && grep -q '^mixer_compact = true' "$dir/project.daw" && pass "project.daw holds mixer_shown = false and mixer_compact = true" || fail "project.daw: $(grep '^mixer_' "$dir/project.daw" | tr '\n' ' ')"
    "$CLI" view mixer >/dev/null 2>&1; "$CLI" view full >/dev/null 2>&1
    [ "$(state_field .view.mixer)" = "true" ] && [ "$(state_field .view.compact)" = "false" ] && pass "the view was changed after the save" || fail "setup: $(state_field .view)"
    "$CLI" open "$dir" >/dev/null 2>&1
    [ "$(wait_text .view.mixer false)" = "false" ] && [ "$(wait_text .view.compact true)" = "true" ] && pass "open restores a hidden, compact mixer" || fail "after open: mixer $(state_field .view.mixer) compact $(state_field .view.compact)"
    [ "$(wait_text .view.visible_tracks 2)" = "2" ] && pass "compact shows the 2 tracks that are used" || fail "visible tracks $(state_field .view.visible_tracks)"
    # a session saved before these keys existed opens with the mixer shown and full
    sed -i '/^mixer_shown/d; /^mixer_compact/d' "$dir/project.daw"
    "$CLI" open "$dir" >/dev/null 2>&1
    [ "$(wait_text .view.mixer true)" = "true" ] && [ "$(wait_text .view.compact false)" = "false" ] && [ "$(state_field .view.mixer_mode)" = "full" ] && pass "an older file without the keys opens shown and full" || fail "old file: mixer $(state_field .view.mixer) compact $(state_field .view.compact) mode $(state_field .view.mixer_mode)"
    "$CLI" clear 2 >/dev/null 2>&1
}

test_meters_move_in_playback() {
    echo "== the track and master meters show the signal while it plays (B45)"
    local t i peak track_peak master_peak
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" bpm 120 >/dev/null 2>&1
    "$CLI" set 1 instrument ModelPiano >/dev/null 2>&1
    for i in 0 1 2 3 4 5; do "$CLI" note 1 $((60 + i)) $((i * 2)) 2 100 >/dev/null 2>&1; done
    [ "$(state_field '.tracks[0].meter.peak')" = "0" ] || [ "$(state_field '.tracks[0].meter.peak')" = "0.0000" ] && pass "stopped: the track meter is empty" || fail "stopped meter $(state_field '.tracks[0].meter')"
    "$CLI" play >/dev/null 2>&1
    track_peak=0; master_peak=0
    for i in $(seq 1 40); do
        sleep 0.1
        "$CLI" state >/dev/null 2>&1
        peak="$(jq -r '.tracks[0].meter.peak' "$STATE" 2>/dev/null)"
        track_peak="$(awk -v a="$track_peak" -v b="${peak:-0}" 'BEGIN { print (b + 0 > a + 0) ? b : a }')"
        peak="$(jq -r '.master_meter.peak' "$STATE" 2>/dev/null)"
        master_peak="$(awk -v a="$master_peak" -v b="${peak:-0}" 'BEGIN { print (b + 0 > a + 0) ? b : a }')"
    done
    "$CLI" stop >/dev/null 2>&1
    awk -v v="$track_peak" 'BEGIN { exit !(v > 0.5) }' && pass "track 1 meter peak $track_peak > 0.5 while playing" || fail "track 1 meter peak $track_peak"
    awk -v v="$master_peak" 'BEGIN { exit !(v > 0.5) }' && pass "master meter peak $master_peak > 0.5 while playing" || fail "master meter peak $master_peak"
    [ "$(state_field '.tracks[7].meter.peak')" = "0.0000" ] && pass "an empty track's meter stays at zero" || fail "empty track meter $(state_field '.tracks[7].meter')"
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
}

test_view_fits_content() {
    echo "== opening a session shows its clips, at most 32 bars; Fit spans the clips (U16)"
    local dir="$WORK/u16" t got
    "$CLI" bpm 120 >/dev/null 2>&1
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    # bar 9 to bar 12 (16 s to 24 s at 120 bpm): the view hugs it, a quarter bar (0.5 s) either side
    "$CLI" note 3 60 32 4 90 >/dev/null 2>&1; "$CLI" note 3 64 44 4 90 >/dev/null 2>&1
    "$CLI" save "$dir" >/dev/null 2>&1
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_field '.view.arrangement.visible_start' 15.5)" && pass "short content: the view starts at $got s, just before the first clip" || fail "short content: visible_start $got, wanted 15.5"
    got="$(wait_field '.view.arrangement.visible_end' 24.5)" && pass "short content: the view ends at $got s, just after the last clip" || fail "short content: visible_end $got, wanted 24.5"
    # bar 1 to bar 60: wider than 32 bars, so 32 bars (64 s) from the first clip, scroll for the rest
    "$CLI" clear 3 >/dev/null 2>&1
    "$CLI" note 3 60 0 4 90 >/dev/null 2>&1; "$CLI" note 3 64 236 4 90 >/dev/null 2>&1
    "$CLI" save "$dir" >/dev/null 2>&1
    "$CLI" open "$dir" >/dev/null 2>&1
    got="$(wait_field '.view.arrangement.visible_end' 64)" && pass "long content: the view is 32 bars (ends at $got s)" || fail "long content: visible_end $got, wanted 64"
    [ "$(state_field '.view.arrangement.visible_start')" = "0.000" ] && pass "long content: it starts at the first clip" || fail "long content: visible_start $(state_field '.view.arrangement.visible_start')"
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
}

test_piano_roll_opens_on_notes() {
    echo "== the piano roll opens on the notes of its track, not on the empty first bars (U24)"
    local t got
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    "$CLI" note 7 60 0 1 >/dev/null 2>&1
    # notes from beat 32 to beat 48 on track 5; the roll switches to track 5 and opens a beat before the first note
    "$CLI" note 5 60 32 4 90 >/dev/null 2>&1; "$CLI" note 5 67 44 4 90 >/dev/null 2>&1
    [ "$(wait_text '.piano_roll.track' 4)" = "4" ] && pass "the roll shows track 5" || fail "piano_roll.track $(state_field '.piano_roll.track')"
    got="$(wait_field '.piano_roll.view.start_beat' 31)" && pass "it starts at beat $got, a beat before the first note" || fail "piano_roll.view.start_beat $got, wanted 31"
    awk -v v="$(state_field '.piano_roll.view.px_per_beat')" 'BEGIN { exit !(v >= 8 && v <= 40) }' && pass "zoom $(state_field '.piano_roll.view.px_per_beat') px per beat, between 8 and 40" || fail "px_per_beat $(state_field '.piano_roll.view.px_per_beat')"
    # the top row is above the highest note (67), so the notes are inside the grid
    awk -v v="$(state_field '.piano_roll.view.top_pitch')" 'BEGIN { exit !(v >= 67 && v <= 127) }' && pass "top pitch $(state_field '.piano_roll.view.top_pitch') is above the highest note" || fail "top_pitch $(state_field '.piano_roll.view.top_pitch')"
    "$CLI" note 7 61 0 1 >/dev/null 2>&1
    [ "$(wait_text '.piano_roll.track' 6)" = "6" ] && wait_field '.piano_roll.view.start_beat' 0 >/dev/null && pass "a track with notes from beat 0 starts at beat 0" || fail "track 7 view $(state_field '.piano_roll.view.start_beat')"
    "$CLI" note 5 72 40 1 >/dev/null 2>&1
    [ "$(wait_text '.piano_roll.track' 4)" = "4" ] && wait_field '.piano_roll.view.start_beat' 31 >/dev/null && pass "back on track 5 the roll returns to its notes" || fail "back on track 5 view $(state_field '.piano_roll.view.start_beat')"
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
}

test_right_card_follows_session() {
    echo "== the quick start card is for an empty session only (U25)"
    local t
    for t in 1 2 3 4 5 6 7 8; do "$CLI" clear "$t" >/dev/null 2>&1; done
    [ "$(wait_text '.view.right_card' quick_start)" = "quick_start" ] && pass "an empty session shows the quick start card" || fail "empty session: right_card $(state_field '.view.right_card')"
    "$CLI" note 2 60 0 1 >/dev/null 2>&1
    [ "$(wait_text '.view.right_card' none)" = "none" ] && pass "a session with notes and nothing selected shows no quick start" || fail "with notes: right_card $(state_field '.view.right_card')"
    "$CLI" clear 2 >/dev/null 2>&1
    [ "$(wait_text '.view.right_card' quick_start)" = "quick_start" ] && pass "clearing the notes brings the card back" || fail "after clear: right_card $(state_field '.view.right_card')"
}

# Fills tracks 1..5 with six notes each (the clip file is then 16 + 6 * 19 = 130 bytes).
fill_five_tracks() {
    local t k
    for t in 1 2 3 4 5; do
        "$CLI" clear "$t" >/dev/null 2>&1
        for k in 0 1 2 3 4 5; do "$CLI" note "$t" $((60 + k)) "$k" 1 90 >/dev/null 2>&1; done
    done
}

test_corrupt_midi_is_reported() {
    echo "== a damaged midi_trackN.bin is left out and named, never half loaded (B13)"
    local dir="$WORK/b13" t out status clips notes
    fill_five_tracks
    "$CLI" save "$dir" >/dev/null || { fail "save"; return; }
    head -c 100 "$dir/midi_track1.bin" > "$dir/cut" && mv "$dir/cut" "$dir/midi_track1.bin"   # truncated
    head -c 20000 /dev/urandom > "$dir/midi_track2.bin"                                      # random bytes
    : > "$dir/midi_track3.bin"                                                               # empty
    printf 'xxxxx' >> "$dir/midi_track4.bin"                                                 # wrong size
    for t in 1 2 3 4 5; do "$CLI" clear "$t" >/dev/null 2>&1; done
    out="$("$CLI" open "$dir" 2>&1)"
    case "$out" in
        "ok loaded with problems: "*) pass "open says it loaded with problems" ;;
        *) fail "open says it loaded with problems (got '$out')" ;;
    esac
    for t in 1 2 3 4; do
        case "$out" in *"midi_track$t.bin"*) pass "the reply names midi_track$t.bin" ;; *) fail "the reply names midi_track$t.bin (got '$out')" ;; esac
    done
    status="$(wait_text '.view.status' "Loaded with problems: ${out#ok loaded with problems: }")"
    [ $? -eq 0 ] && pass "the status bar says the same" || fail "the status bar says the same (got '$status')"
    clips="$(state_field '.view.arrangement.midi_clips')"; notes="$(state_field '.view.arrangement.preview_notes')"
    [ "$clips" = "1" ] && [ "$notes" = "6" ] && pass "only the intact track loaded: 1 clip, 6 notes" || fail "only the intact track loaded (got $clips clips, $notes notes)"
    # a session without damage opens with a plain ok
    "$CLI" save "$dir" >/dev/null || { fail "save again"; return; }
    out="$("$CLI" open "$dir" 2>&1)"
    [ "$out" = "ok" ] && pass "a clean session still answers plain ok" || fail "a clean session answers ok (got '$out')"
    for t in 1 2 3 4 5; do "$CLI" clear "$t" >/dev/null 2>&1; done
}


# Opens $2 (a folder with a damaged project.daw) with the session at 77 bpm. $1 names the case.
# Refused: the reply is the error, and the session is still at 77. Otherwise: the reply says it loaded with problems.
open_damaged() {
    local name="$1" dir="$2" want="$3" out snap="$WORK/q1/$(echo "$1" | tr -c 'a-z0-9\n' _)"
    "$CLI" bpm 77 >/dev/null 2>&1
    "$CLI" clear 1 >/dev/null 2>&1; "$CLI" note 1 60 0 1 90 >/dev/null 2>&1; "$CLI" note 1 64 1 1 80 >/dev/null 2>&1
    "$CLI" set 2 gain 0.4 >/dev/null 2>&1; "$CLI" set 3 pan -0.5 >/dev/null 2>&1
    mkdir -p "$snap/before" "$snap/after"
    "$CLI" save "$snap/before/s" >/dev/null 2>&1
    out="$("$CLI" open "$dir" 2>&1)"
    case "$want" in
        refused:*)
            [ "$out" = "error: could not open the session $dir: ${want#refused:}" ] && pass "$name: refused ('$out')" || fail "$name: refused with '${want#refused:}' (got '$out')"
            wait_field .bpm 77 >/dev/null && pass "$name: the session in memory is untouched" || fail "$name: the session in memory changed (bpm $(state_field .bpm))"
            case "$(state_field .view.status)" in "Could not open the session: ${want#refused:}") pass "$name: the status bar says why" ;; *) fail "$name: status bar '$(state_field .view.status)'" ;; esac
            "$CLI" save "$snap/after/s" >/dev/null 2>&1
            if [ -s "$snap/before/s/project.daw" ] && [ -s "$snap/before/s/midi_track0.bin" ] && diff -r "$snap/before/s" "$snap/after/s" >/dev/null; then
                pass "$name: tracks, notes and gains are byte for byte as before (project.daw and midi files)"
            else
                fail "$name: the session differs after the refused open ($(diff -rq "$snap/before/s" "$snap/after/s" 2>&1 | head -2 | tr '\n' ' '))"
            fi ;;
        *)
            case "$out" in
                "ok loaded with problems: "*"$want"*) pass "$name: loaded with problems ('$out')" ;;
                *) fail "$name: wanted 'ok loaded with problems: ...$want...' (got '$out')" ;;
            esac
            case "$(state_field .view.status)" in "Loaded with problems: "*) pass "$name: the status bar says so" ;; *) fail "$name: status bar '$(state_field .view.status)'" ;; esac ;;
    esac
}

test_corrupt_project_is_handled() {
    echo "== a corrupt or cut project.daw is refused or loaded with problems, never half garbage (B14)"
    local good="$WORK/b14good" dir t
    "$CLI" bpm 133 >/dev/null; "$CLI" set 1 gain 0.2 >/dev/null
    "$CLI" save "$good" >/dev/null || { fail "save"; return; }
    # refused: nothing usable in the file
    for t in empty junk text huge; do
        dir="$WORK/b14$t"; cp -r "$good" "$dir"
        case "$t" in
            empty) : > "$dir/project.daw" ;;
            junk) head -c 4000 /dev/urandom > "$dir/project.daw" ;;
            text) printf 'hello\nworld = 1\n[Other]\nbpm = 90\n' > "$dir/project.daw" ;;
            huge) head -c 300000 /dev/zero | tr '\0' '#' > "$dir/project.daw" ;;
        esac
    done
    open_damaged "empty file" "$WORK/b14empty" "refused:project.daw is empty"
    open_damaged "binary junk" "$WORK/b14junk" "refused:project.daw is not a text file"
    open_damaged "text with no [Project]" "$WORK/b14text" "refused:project.daw has no [Project] section"
    open_damaged "300 KB file" "$WORK/b14huge" "refused:project.daw is larger than 256 KB"
    # loaded with problems: the valid part is used, the rest is named
    dir="$WORK/b14cut"; cp -r "$good" "$dir"; head -c 600 "$good/project.daw" > "$dir/project.daw"
    open_damaged "cut file" "$dir" "are missing"
    wait_field .bpm 133 >/dev/null && pass "cut file: the bpm that was in the whole part is loaded" || fail "cut file: bpm $(state_field .bpm), wanted 133"
    dir="$WORK/b14values"; cp -r "$good" "$dir"
    sed -i -e 's/^bpm = .*/bpm = 1e30/' -e 's/^master_volume = .*/master_volume = lots/' -e 's/^volume = .*/volume = 99999999999/' "$dir/project.daw"
    printf 'this is not a setting\n' >> "$dir/project.daw"
    open_damaged "bad values" "$dir" "Project.bpm is not usable"
    wait_field .bpm 120 >/dev/null && pass "bad values: the bpm is the default 120, not 1e30 or the old 77" || fail "bad values: bpm $(state_field .bpm), wanted 120"
    dir="$WORK/b14keys"; cp -r "$good" "$dir"; printf '[Project]\nname = x\n' > "$dir/project.daw"
    open_damaged "missing keys" "$dir" "bpm is missing"
    # the app is still there and a whole session opens with a plain ok
    [ "$("$CLI" open "$good" 2>&1)" = "ok" ] && pass "a whole session still opens with a plain ok" || fail "a whole session opens with a plain ok"
    wait_field .bpm 133 >/dev/null && pass "and its bpm is back" || fail "bpm after the whole session $(state_field .bpm)"
    "$CLI" set 1 gain 0.75 >/dev/null; "$CLI" bpm 120 >/dev/null
}
# A folder session whose project.daw (or a track file) is a FIFO must not block the app (B47).
test_special_files_do_not_block() {
    echo "== a project.daw or midi file that is not a regular file is refused at once (B47)"
    local good="$WORK/b47good" dir out
    "$CLI" bpm 90 >/dev/null; "$CLI" note 1 60 0 1 90 >/dev/null
    "$CLI" save "$good" >/dev/null || { fail "save"; return; }
    dir="$WORK/b47fifo"; cp -r "$good" "$dir"; rm "$dir/project.daw"; mkfifo "$dir/project.daw"
    out="$("$CLI" open "$dir" 2>&1)"
    [ "$out" = "error: could not open the session $dir: project.daw is not a regular file" ] && pass "a FIFO project.daw is refused ('$out')" || fail "FIFO project.daw: '$out'"
    # release an app that blocked in open(2), so a failure here does not hang the tests after it
    timeout 2 bash -c "exec 3<>'$dir/project.daw'" 2>/dev/null
    [ "$("$CLI" bpm 91 2>&1)" = "ok" ] && pass "the next command still answers" || fail "the next command did not answer"
    dir="$WORK/b47dir"; cp -r "$good" "$dir"; rm "$dir/project.daw"; mkdir "$dir/project.daw"
    out="$("$CLI" open "$dir" 2>&1)"
    [ "$out" = "error: could not open the session $dir: project.daw is not a regular file" ] && pass "a folder named project.daw is refused" || fail "folder project.daw: '$out'"
    dir="$WORK/b47midi"; cp -r "$good" "$dir"; rm "$dir/midi_track0.bin"; mkfifo "$dir/midi_track0.bin"
    out="$("$CLI" open "$dir" 2>&1)"
    case "$out" in "ok loaded with problems: "*"midi_track0.bin: is not a regular file"*) pass "a FIFO midi_track0.bin is named and left out" ;; *) fail "FIFO midi file: '$out'" ;; esac
    timeout 2 bash -c "exec 3<>'$dir/midi_track0.bin'" 2>/dev/null
    [ "$("$CLI" bpm 92 2>&1)" = "ok" ] && pass "the next command still answers" || fail "the next command did not answer (midi FIFO)"
    "$CLI" clear 1 >/dev/null; "$CLI" bpm 120 >/dev/null
}

# A cut project.daw is never a plain ok when what follows the cut was lost (B48); older files have no marker and no alarm.
test_cut_project_is_never_plain_ok() {
    echo "== a project.daw cut anywhere, also in the last track, is reported (B48)"
    local good="$WORK/b48good" dir="$WORK/b48cut" size start cut out plain=0 tried=0 first_plain=""
    "$CLI" bpm 100 >/dev/null; "$CLI" set 8 gain 0.6 >/dev/null
    "$CLI" save "$good" >/dev/null || { fail "save"; return; }
    cp -r "$good" "$dir"
    size="$(stat -c %s "$good/project.daw")"
    start="$(grep -b -m1 '^\[Track7\]' "$good/project.daw" | cut -d: -f1)"
    # every 3rd byte from the start of the last track to just before the final newline, and the last few bytes one by one
    for cut in $(seq "$start" 3 $((size - 2))) $(seq $((size - 12)) $((size - 2))); do
        head -c "$cut" "$good/project.daw" > "$dir/project.daw"
        out="$("$CLI" open "$dir" 2>&1)"; tried=$((tried + 1))
        if [ "$out" = "ok" ]; then plain=$((plain + 1)); [ -z "$first_plain" ] && first_plain="$cut"; fi
    done
    [ "$plain" -eq 0 ] && pass "none of $tried cuts answered a plain ok" || fail "$plain of $tried cuts answered a plain ok (first at byte $first_plain of $size)"
    head -c $((size - 1)) "$good/project.daw" > "$dir/project.daw"
    [ "$("$CLI" open "$dir" 2>&1)" = "ok" ] && pass "only the final newline missing: nothing was lost, plain ok" || fail "final newline cut: not a plain ok"
    out="$("$CLI" open "$good" 2>&1)"
    [ "$out" = "ok" ] && pass "the whole file opens with a plain ok" || fail "whole file: '$out'"
    # a file from before the end marker (no format key, no marker) opens without a false alarm
    grep -v -e '^format = ' -e '^# end$' "$good/project.daw" > "$dir/project.daw"
    out="$("$CLI" open "$dir" 2>&1)"
    [ "$out" = "ok" ] && pass "an older file without the marker opens with a plain ok" || fail "older file: '$out'"
    "$CLI" set 8 gain 0.75 >/dev/null; "$CLI" bpm 120 >/dev/null
}

# The dirty flag after refused and loaded-with-problems opens (U31, Q1).
test_dirty_after_damaged_open() {
    echo "== a session that loaded with problems opens dirty; a refused open keeps the flag (U31)"
    local good="$WORK/u31/good" cut="$WORK/u31/cut" bad="$WORK/u31/bad" got dot
    dot="$(printf '•')"
    "$CLI" bpm 133 >/dev/null; "$CLI" save "$good" >/dev/null || { fail "save"; return; }
    cp -r "$good" "$cut"; head -c 600 "$good/project.daw" > "$cut/project.daw"
    cp -r "$good" "$bad"; : > "$bad/project.daw"
    "$CLI" open "$good" >/dev/null 2>&1
    wait_text '.view.dirty' false >/dev/null || fail "a whole session opens clean"
    "$CLI" open "$bad" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "a refused open keeps a clean session clean" || fail "after a refused open of a clean session: dirty '$got'"
    "$CLI" bpm 140 >/dev/null; wait_text '.view.dirty' true >/dev/null
    "$CLI" open "$bad" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' true)" && pass "a refused open keeps a dirty session dirty" || fail "after a refused open of a dirty session: dirty '$got'"
    out="$("$CLI" open "$cut" 2>&1)"
    case "$out" in "ok loaded with problems: "*) pass "the cut session loads with problems" ;; *) fail "cut open: '$out'" ;; esac
    got="$(wait_text '.view.dirty' true)" && pass "a session loaded with problems is dirty" || fail "with problems: dirty '$got'"
    got="$(state_field '.view.title')"
    case "$got" in "$dot"*) pass "and the title has the dot: $got" ;; *) fail "title without the dot: $got" ;; esac
    "$CLI" save "$cut" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "save clears it" || fail "after save: dirty '$got'"
    "$CLI" open "$good" >/dev/null 2>&1
    got="$(wait_text '.view.dirty' false)" && pass "a whole session opens clean again" || fail "after a whole open: dirty '$got'"
    "$CLI" bpm 120 >/dev/null
}

ALL="meters_move_in_playback mixer_modes right_card_follows_session view_fits_content piano_roll_opens_on_notes view_is_saved export_is_bounded time_signature note_edit_rebuilds_one_clip arrangement_follows_the_song symlinked_session_saves open_restores_bpm_and_master relative_paths_are_absolute one_command_per_request single_instance instruments_round_trip reverb_from_the_cli transport_replies note_limits_agree file_errors_name_the_cause state_is_fresh_after_a_command track_names effects_survive_save_and_open open_validates_track_names auto_beat_limit plain_decimals_only doc_error_texts view_commands arrangement_shows_midi ruler_follows_tempo title_follows_session compact_mixer status_bar dirty_marker cli_times_out chooser_defaults corrupt_project_is_handled corrupt_midi_is_reported special_files_do_not_block cut_project_is_never_plain_ok dirty_after_damaged_open"
SELECTED="${*:-$ALL}"
for name in $SELECTED; do
    "test_$name"
done

echo "passed: $PASSED, failed: $FAILED"
[ "$FAILED" -eq 0 ]
