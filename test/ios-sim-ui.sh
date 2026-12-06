#!/bin/sh
# ios-sim-ui.sh -- drive the booted iOS Simulator's UI and check what it shows.
#
#   kiln/test/ios-sim-ui.sh [UDID]       the booted simulator by default
#
# The helpers below are for a suite that calls them: tap LABEL, expect LABEL, expect_not LABEL,
# tap_at X Y, shot NAME.  A suite is a shell function named suite_NAME; the script runs the one given
# by SUITE (default: every suite_*).
#
# TAPS ARE HELD: `axe touch --down --up --delay 0.3`.  A quick `axe tap` does not register on the modus
# desk or on a native button in this app (memory: ios-sim-ui-testing).  LABELS come from the
# accessibility tree (`axe describe-ui`).  Native views have labels; desk windows draw their text into
# the framebuffer, so a desk step is a tap_at at a point read off a screenshot.
set -eu

UDID=${1:-${UDID:-$(xcrun simctl list devices booted | awk -F'[()]' '/Booted/ { print $2; exit }')}}
[ -n "$UDID" ] || { echo "no booted simulator" >&2; exit 2; }
SHOTS=${SHOTS:-/tmp/ios-sim-ui}
mkdir -p "$SHOTS"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "PASS $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; shot "fail-$FAIL"; }
shot() { xcrun simctl io "$UDID" screenshot "$SHOTS/$1.png" >/dev/null 2>&1 || true; }

tree() { axe describe-ui --udid "$UDID"; }

# The centre of the element whose AXLabel is LABEL, in points: "X Y"; nothing if there is none.
center_of() {
  tree | python3 -c '
import json, sys
want = sys.argv[1]
def walk(node):
    if isinstance(node, dict):
        if node.get("AXLabel") == want and node.get("frame"):
            f = node["frame"]
            print(int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2))
            raise SystemExit(0)
        for child in node.get("children") or []:
            walk(child)
    elif isinstance(node, list):
        for child in node:
            walk(child)
walk(json.load(sys.stdin))
' "$1" 2>/dev/null || true
}

# The centre of row N of the list: "X Y".  The accessibility tree also lists cells that are not laid out yet,
# and those sit at the list's origin (x 24); a laid-out row is inset 20 (x 44), so only those count.
row_center() {
  tree | python3 -c '
import json, sys
want = sys.argv[1]
def walk(node):
    if isinstance(node, dict):
        if node.get("AXLabel") == want and node.get("frame") and node["frame"]["x"] > 30:
            f = node["frame"]
            print(int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2))
            raise SystemExit(0)
        for child in node.get("children") or []:
            walk(child)
    elif isinstance(node, list):
        for child in node:
            walk(child)
walk(json.load(sys.stdin))
' "row $1" 2>/dev/null || true
}

on_screen() { tree | grep -qF "\"AXLabel\" : \"$1\""; }

# back LABEL SHOWN: a navigation back button, labelled LABEL, pressed until SHOWN is on screen.  A short press pops;
# a press UIKit takes as held opens the back menu instead, whose item of the same label (the last in the tree) pops.
back() {
  p=$(center_of "$1"); axe touch -x "${p% *}" -y "${p#* }" --down --up --delay 0.05 --udid "$UDID" >/dev/null
  sleep 1
  on_screen "$2" && return 0
  p=$(tree | python3 -c '
import json, sys
want, last = sys.argv[1], None
def walk(node):
    global last
    if isinstance(node, dict):
        if node.get("AXLabel") == want and node.get("frame"):
            f = node["frame"]; last = (int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2))
        for child in node.get("children") or []:
            walk(child)
    elif isinstance(node, list):
        for child in node:
            walk(child)
walk(json.load(sys.stdin))
if last: print(*last)
' "$1" 2>/dev/null)
  [ -n "$p" ] && tap_at "${p% *}" "${p#* }"
}

tap_at() {  # tap_at X Y: a held touch at a point, in points
  axe touch -x "$1" -y "$2" --down --up --delay 0.3 --udid "$UDID" >/dev/null
  sleep 1
}

tap() {  # tap LABEL: a held touch at the centre of the element labelled LABEL
  p=$(center_of "$1")
  if [ -z "$p" ]; then fail "tap: no element labelled '$1'"; return 1; fi
  tap_at "${p% *}" "${p#* }"
}

key() {  # key LABEL [X Y]: a keyboard key, by its label, pressed briefly (a held key opens its accents: H gives Ħ);
          # at X Y if no element has the label
  p=$(center_of "$1"); [ -n "$p" ] || p="${2:-} ${3:-}"
  [ -n "${p% *}" ] || { fail "key: no key labelled '$1'"; return 1; }
  axe touch -x "${p% *}" -y "${p#* }" --down --up --delay 0.05 --udid "$UDID" >/dev/null
  sleep 1
}

expect() {  # expect LABEL [SECONDS]: LABEL is on screen within SECONDS (default 5)
  i=0
  while [ "$i" -lt "${2:-5}" ]; do
    if on_screen "$1"; then ok "on screen: $1"; return 0; fi
    sleep 1
    i=$((i + 1))
  done
  fail "not on screen: $1"
  return 1
}

expect_not() {  # expect_not LABEL: LABEL is not on screen
  if on_screen "$1"; then fail "still on screen: $1"; return 1; fi
  ok "gone: $1"
}

# The width of the app's screen, in points: 402 on an iPhone 17 Pro, 834 on an 11-inch iPad Pro.
screen_width() {
  tree | python3 -c 'import json, sys; t = json.load(sys.stdin); t = t[0] if isinstance(t, list) else t; print(int(t["frame"]["width"]))'
}

# The X that closes the system's out-of-process pickers (photos, files): a sheet's top left on a phone, the full
# screen's on an iPad.  "X Y", in points.
picker_close() {  # an out-of-process picker's X (the photo picker's; an iPad's document picker's), top left
  if [ "$(screen_width)" -gt 600 ]; then echo "31 63"; else echo "38 100"; fi
}

document_close() {  # iOS 27's phone document picker, out of process too: its X is top right
  echo "$(( $(screen_width) - 94 )) 100"
}

swipe_points() {  # swipe_points X1 Y1 X2 Y2: a drag, in points (a slider moves by dragging)
  # a second, not half of one: a quicker drag does not scroll a UIScrollView (it does move a slider)
  axe swipe --start-x "$1" --start-y "$2" --end-x "$3" --end-y "$4" --duration 1.0 --udid "$UDID" >/dev/null
  sleep 1
}

# Sourced for these helpers alone (test/watch-sim-ui.sh): no suites, and no launch.
[ -z "${SIM_UI_LIB:-}" ] || return 0

# ---- the suites -------------------------------------------------------------------------------------

# The storybook (vessel/src/ios-storybook.lisp).  It must be open: the Actions grid's "storybook" opens
# it, and this suite checks it is there rather than driving the desk to it.  Coordinates are points on
# the iPhone 17 Pro simulator (402x874); the story buttons sit in a row at y 120-156.
suite_storybook() {
  expect "storybook" 5 || return 0
  expect "A plain label." 5
  tap "switch";    expect "off" 3
  tap_at 49 255;   expect "on" 3         # the switch's centre
  tap_at 49 255;   expect "off" 3
  tap "button";    expect "tapped 0 times" 3
  tap "tap me";    expect "tapped 1 times" 3
  tap "tap me";    expect "tapped 2 times" 3
  tap "slider";    expect "value 50" 3
  swipe_points 199 255 300 255; expect_not "value 50" 3    # from the thumb (at 50) to the right
  tap "stack";     expect "third" 3       # a stack lays its children out in a column
  tap "scroll";    expect "item 1" 3
  # the accessibility tree lists items below the fold too, so compare where item 30 is: below the scroll
  # view's bottom edge (y 760) before a drag up, and inside it after.  The drag comes before the text
  # story: a focused text field keeps the keyboard up, and the keyboard covers the scroll view's bottom.
  p=$(center_of "item 30"); by=${p#* }
  swipe_points 200 740 200 200             # a long drag: the deceleration varies, so a short one lands near the edge
  p=$(center_of "item 30"); ay=${p#* }
  if [ "${ay:-0}" -gt 760 ]; then swipe_points 200 740 200 200; p=$(center_of "item 30"); ay=${p#* }; fi   # fell short: one more
  if [ "${by:-0}" -gt 760 ] && [ "${ay:-0}" -lt 760 ]; then ok "scrolled: item 30 at y $by, then $ay"
  else fail "scroll: item 30 at y $by, then $ay"; fi
  tap "image";     expect "star.fill" 3
  tap "list";      expect "row 1" 3
  # cells are made as they scroll into view, and the accessibility tree lists the prefetched ones too,
  # so compare where row 18 is: below the list's bottom edge (y 760) before a drag up, inside it after
  # a row that is not in the tree yet is below the fold: a laid-out row inside the list is always listed
  p=$(row_center 18); ry=${p#* }
  # short drags, stopping as soon as row 18 is inside the list: one long drag can carry it past the top edge
  for i in 1 2 3 4; do
    p=$(row_center 18)
    if [ -n "$p" ] && [ "${p#* }" -lt 700 ]; then break; fi
    swipe_points 200 700 200 400
  done
  p=$(row_center 18); ry2=${p#* }
  if [ "${ry:-9999}" -gt 760 ] && [ "${ry2:-9999}" -lt 760 ]; then ok "rows scroll: row 18 at y ${ry:-absent}, then $ry2"
  else fail "rows: row 18 at y ${ry:-absent}, then ${ry2:-absent}"; fi
  expect "row 18" 3
  p=$(row_center 18); tap_at "${p% *}" "${p#* }"; expect "selected: row 18" 3   # a tap on a row is a select event with its index
  tap "text";      tap_at 199 218          # the field takes focus, and the keyboard comes up
  key "H"; key "i" 300 618                 # the keys, by label (i at its place on the phone's key row if unlabelled)
  expect "Hi" 3                            # the field's text, mirrored by the story (keys are lowercase after the first)
  tap "done";    expect_not "shift" 3      # "done" gives the keyboard up: its "shift" key is gone (OPEN: it does not yet)
  shot storybook-done
  # the second page: "more" shows it, and "back" returns to the first
  tap "next";      expect "segment" 3
  tap "segment";   expect "selected: one" 3
  tap_at 199 216;  expect "selected: two" 3     # the middle segment: the control's centre, 16 below its top (200)
  tap "progress";  expect "spinning" 3
  tap "toggle";    expect "stopped" 3
  tap "toggle";    expect "spinning" 3
  tap "textview";  expect "chars: 34" 3         # the initial text: 22 + a newline + 11 characters
  tap "stepper";   expect "value 50" 3
  tap_at 94 216;   expect "value 51" 3          # the increment half: the stepper's centre (71 + 47/2, 200 + 32/2)
  tap_at 47 216;   expect "value 50" 3          # the decrement half
  tap "pages";     expect "page 1" 3
  tap "turn";      expect "page 2" 3            # the page control's own button (the shelf's is "next")
  tap "date";      expect "seconds: 1000000000" 3
  tap "hold";      expect "not held" 3
  axe touch -x 199 -y 230 --down --up --delay 1.0 --udid "$UDID" >/dev/null   # a hold of a second: a long press
  sleep 1
  expect "held" 3
  tap "alert";     expect "show alert" 3
  tap "show alert"; expect "Delete" 3          # the alert's buttons are on screen
  tap "Delete";    expect "chose: Delete" 3
  tap "tabs";      expect "tab: one" 3
  tap "two";       expect "tab: two" 3
  tap "refresh";   expect "refreshes: 0" 3
  # a pull sent as the refresh control sends it: a one-shot swipe does not start a pull in the simulator
  tap "pull";      expect "refreshes: 1" 3
  tap "next";      expect "show sheet" 3          # the third page
  tap "sheet";     expect "show sheet" 3
  tap "show sheet"; expect "Mail" 3              # the action sheet's buttons are on screen
  tap "Mail";      expect "chose: Mail" 3
  tap "toolbar";   expect "tapped: nothing" 3
  tap "bold";      expect "tapped: bold" 3
  tap "italic";    expect "tapped: italic" 3
  tap "search";    expect "put" 3
  tap "put";       expect "text: hello" 3
  tap "picker";    expect "colour: red" 3
  tap "select blue"; expect "colour: blue" 3     # the button selects the wheel's blue row, and the readout follows
  tap_at 199 236;  expect "colour: green" 3     # a tap on the row above the wheel's middle (green) chooses it
  tap "blur";      expect "blurred" 3
  tap "pan";       expect "dragged: none" 3
  swipe_points 100 230 330 230                  # a horizontal drag across the label
  expect_not "dragged: none" 3
  tap "grid";      expect "tile 1" 3
  tap "tile 3";    expect "tile: 3" 3
  tap "menu";      expect "options" 3
  tap "options";   expect "paste" 3             # the menu's choices are on screen
  tap "paste";     expect "chose: paste" 3
  tap "color";     expect "color: #8A2BE2" 3
  tap "set green"; expect "color: #00FF00" 3
  tap "next";      expect "push" 3              # the fourth page, its navigation story first
  tap "nav";       expect "push" 3
  tap "push";      expect "adds: 0" 3
  tap "add";       expect "adds: 1" 3          # the right button of the pushed step
  tap "push";      expect "step 2" 3
  tap "pop";       expect "pops: 1" 3          # a pop from code: the bar's pop event follows
  tap "context";   expect "hold for a menu" 3
  axe touch -x 199 -y 230 --down --up --delay 1.0 --udid "$UDID" >/dev/null   # a long press opens the menu
  sleep 1
  tap "delete";    expect "menu: delete" 3
  tap "animate";   expect "move me" 3
  p=$(center_of "move me"); bx=${p% *}
  tap "move";      sleep 1
  p=$(center_of "move me"); ax=${p% *}
  if [ "${ax:-0}" -gt "${bx:-0}" ]; then ok "animated: move me from x $bx to x $ax"
  else fail "animate: move me at x $bx, then $ax"; fi
  tap "shapes";    expect "two shapes" 3
  tap "swipe";     expect "swipe me left" 3
  # the swipe recognizer is not exercised: AXe's one-shot swipe, at 0.1 to 1.0 s, does not register as a swipe
  # here (a slower drag starts a pan, which is tested).  A swipe needs a device or a different input path.
  tap "buzz";      expect "buzzed: none" 3
  tap "heavy";     expect "buzzed: heavy" 3      # the feedback itself is felt, not seen: the story reports the tap
  tap "a11y";      expect "custom name" 3        # the accessibility label, not the text, is in the tree
  tap "fade";      expect "fade it" 3           # the shelf's button opens the story; its own button is "fade it"
  expect "faded: no" 3                          # before the tap: the fade's completion follows it
  tap "fade it"
  sleep 1
  expect "faded: yes" 3                          # the fade's completion, a second after the tap
  tap "modal";     expect "open modal" 3
  tap "open modal"; expect "inside the sheet" 3
  tap "done";      expect "dismissed: yes" 3
  tap "share";     expect "share now" 3
  tap "share now"; expect "share: none yet" 3
  sleep 2
  # the share sheet is out of process, so its items are not in the tree: a tap on the dimmed screen above it
  # dismisses it, and its completion (no activity chosen) is the readout's change
  axe touch -x 200 -y 300 --down --up --delay 0.3 --udid "$UDID" >/dev/null
  sleep 2
  expect "shared: no" 3
  tap "next";      expect "page 1" 3             # the fifth page: the paging story first
  tap "paging";    expect "at page 1" 3
  # a drag left: the page scroll comes to rest on the next page; a short drag may not turn it, so retry
  for i in 1 2 3; do if on_screen "at page 2"; then break; fi; swipe_points 300 260 60 260; done
  expect "at page 2" 3
  tap "rows";      expect "mail 1" 3
  swipe_points 330 262 150 262                   # a drag left across a row reveals its swipe actions
  tap "archive";   expect "action: archive" 3
  tap "announce";  expect "announced: no" 3
  tap "say it";    expect "announced: yes" 3     # the announcement is spoken, not seen: the story reports it
  tap "tabctl";    expect "open tabs" 3
  tap "open tabs"; expect "home tab" 3           # a tab bar controller, shown as a sheet
  tap "search";    expect "search tab" 3        # its tab bar is the controller's own
  tap "dismiss";   expect "last tab: search" 3
  tap "navctl";    expect "open nav" 3
  tap "open nav";  expect "root view" 3          # a navigation controller, shown as a sheet
  tap "push view"; expect "second view" 3
  # the back button pops on a short press; a held one (the 0.3 s used elsewhere) opens its menu of earlier titles
  back "start" "root view"
  expect "root view" 3
  tap "dismiss";   expect "closed: yes" 3
  tap "next";      expect "underlined text" 3    # the sixth page: attributed text first
  tap "dynamic";   expect "dynamic title" 3      # a text style that follows the user's text size
  tap "safe";      expect "inset ok" 3           # the top safe-area inset is not zero (the status bar, the notch)
  tap "parallax";  expect "parallax card" 3      # a parallax motion effect, which needs tilt to see
  tap "zoom";      expect "zoom: 100" 3          # its readout starts at 100%; pinching it needs two fingers
  tap "drawn";     expect "drawn" 3              # an image drawn in code: the shelf button is the check
  tap "sections";  expect "today" 3              # a section header
  tap "row 5";     expect "selected: 5" 3        # the row's number is its place in all the rows, across sections
  tap "pagevc";    expect "open pages" 3
  tap "open pages"; expect "pager 1" 3           # a page view controller, shown as a sheet
  for i in 1 2 3; do if on_screen "pager 2"; then break; fi; swipe_points 300 400 60 400; done   # a drag left turns the page
  expect "pager 2" 3
  tap "done pages"; expect "closed: yes" 3
  tap "file";      expect "file" 3               # a shape saved to a file and shown from it: the button is the check
  tap "next";      expect "edit rows" 3          # the seventh page: its first story, a list in editing mode
  tap "edit rows"; sleep 1
  expect "item 1" 3
  tap "editmenu";  expect "long press for edit menu" 3
  p=$(center_of "long press for edit menu"); axe touch -x "${p% *}" -y "${p#* }" --down --up --delay 1.0 --udid "$UDID" >/dev/null
  sleep 1
  tap "paste";     expect "edit: paste" 3       # an edit menu opened by a long press
  tap "popover";   expect "show popover" 3
  tap "show popover"; expect "in the popover" 3  # a popover: a sheet on a phone
  tap "done popover"; expect "popover: closed" 3
  tap "split";     expect "show split" 3
  tap "show split"; expect "secondary view" 3   # a split view: on a phone the secondary column shows first
  back "Back" "primary view"
  expect "primary view" 3                       # and Back shows the primary
  tap "done split"; expect "show split" 3       # which closes the sheet
  tap "dynamics";  expect "drop me" 3
  p=$(center_of "drop me"); dy=${p#* }
  tap "drop";      sleep 2                       # the fall runs on the animator: two seconds is ample
  p=$(center_of "drop me"); ey=${p#* }
  if [ "${ey:-0}" -gt "${dy:-0}" ]; then ok "fell: drop me from y $dy to y $ey"
  else fail "dynamics: drop me at y $dy, then $ey"; fi
  tap "keyboard";  expect "bottom field" 3
  p=$(center_of "bottom field"); ky=${p#* }
  tap "pretend keyboard up"; sleep 1                  # posts the keyboard's notification: the field lifts out of its way
  p=$(center_of "bottom field"); ry=${p#* }
  tap "pretend keyboard down"; sleep 1                  # and the keyboard going down returns it
  p=$(center_of "bottom field"); ly=${p#* }
  if [ "${ry:-9999}" -lt "${ky:-0}" ] && [ "${ly:-0}" -eq "${ky:-0}" ]; then ok "keyboard: field lifted from y $ky to y $ry, then back to $ly"
  else fail "keyboard: field at y $ky, raised to $ry, lowered to $ly"; fi
  tap "files";     expect "open files" 3
  tap "open files"; expect "Cancel" 3           # the system's document picker, over the app
  p=$(center_of "Cancel")
  if [ "$(screen_width)" -gt 600 ]; then
    # an iPad's picker is full screen and out of process (the tree's "Cancel" is a 1-point stub): its X, top left
    c=$(picker_close); axe touch -x "${c% *}" -y "${c#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null
  else
    axe touch -x "${p% *}" -y "${p#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null
    sleep 1
    # iOS 27's phone picker is out of process too (the tree's "Cancel" a stub that does nothing): its X, top right;
    # the stub comes and goes while the picker settles, so look again after each try
    for i in 1 2 3; do
      sleep 1
      [ -n "$(center_of "Cancel")" ] || break
      c=$(document_close); axe touch -x "${c% *}" -y "${c#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null
    done
  fi
  sleep 1
  expect "open files" 3                         # its Cancel closes it
  expect_not "Cancel"                           # and it is gone (on an iPad "open files" shows behind it too)
  tap "collection"; expect "alpha" 3            # a collection view of sections: the header is on screen
  tap "b2";        expect "tile: 5" 3           # the fifth tile of all six, in the beta section
  expect "beta" 3
  tap "photos";    expect "pick photo" 3
  # the system's photo picker is out of process: the accessibility tree does not list it (checked by a screenshot,
  # where it shows the library), so it is closed by its X, at the top left, and the story is back under it
  tap "pick photo"; sleep 2
  c=$(picker_close); axe touch -x "${c% *}" -y "${c#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null
  sleep 1
  expect "pick photo" 3
  tap "next";      expect "tap this label" 3     # the eighth page
  tap "tap this label"; expect "label taps: 1" 3 # a tap gesture on a label
  tap "edge";      expect "edge: no" 3
  # the edge pan itself is not exercised: AXe's edge swipe (its preset, or a drag from x 1) does not start a screen-edge
  # pan here; the touch reaches the desk under the story instead
  tap "calendar";  expect "November 2026" 3
  tap "Friday, November 20"; expect "day: 20" 3  # a day picked in the calendar
  tap "empty";     expect "No mail" 3            # a content-unavailable view
  tap "keys";      expect "typed: nothing" 3
  tap_at 199 218                                 # the field: its keyboard is the story's input view
  tap "2";         expect "typed: 2" 3           # a key of the input view types into the field
  tap "colors";    expect "color: none" 3
  # the colour and font pickers are out of process, not in the tree: a tap on a swatch or a font, by place,
  # then the picker's X (top left) closes it, and the readout under it has the pick
  # on a phone they are sheets from the bottom; on an iPad, form sheets in the middle of the screen
  # the font is the list's FIRST row: once a font has been picked the list opens with a Recents section, which
  # moves every other row, but its first row sits where the A section's first row did
  if [ "$(screen_width)" -gt 600 ]; then swatch="393 508" shut="159 224" font="230 416"
  else swatch="224 620" shut="38 100" font="52 263"; fi
  tap "pick color"; sleep 2
  axe touch -x "${swatch% *}" -y "${swatch#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null; sleep 1
  axe touch -x "${shut% *}" -y "${shut#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null; sleep 1
  expect "color: picked" 3
  tap "fonts";     expect "font: none" 3
  tap "pick font"; sleep 2
  axe touch -x "${font% *}" -y "${font#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null; sleep 2   # picking closes it
  expect "font: picked" 3
  tap "gpu";       expect "gpu: drawing" 5       # Metal: ten frames of a turning triangle, drawn by the GPU
  shot storybook-gpu
  # the platform's voice and ear, without a microphone: a sentence said into a file, then the file transcribed.  The
  # first use asks for speech recognition (simctl cannot grant it); the alert is in the tree, so Allow is tapped.  A
  # Simulator has no recognizer that runs (SFSpeechRecognizer: kLSRErrorDomain 300; SpeechAnalyzer: no locales), so
  # here the check is the VOICE and that the ear says so; on a phone the readout is the sentence
  tap "speech";    expect "said: nothing yet" 3
  tap "round trip"; sleep 3
  if on_screen "Allow"; then tap "Allow"; fi
  expect "said: to a file" 15
  i=0; while [ $i -lt 30 ] && on_screen "heard: ..."; do sleep 1; i=$((i + 1)); done
  if on_screen "heard: the quick brown fox jumps over the lazy dog"; then ok "heard: the sentence it said"
  elif on_screen "heard: no recognizer here"; then ok "heard: no recognizer in this Simulator (as expected)"
  else fail "heard: neither the sentence nor 'no recognizer'"; fi
  # the app-grade components (ios-native.lisp), on the last page
  for i in 1 2 3; do if on_screen "nalert"; then break; fi; tap "next"; sleep 1; done
  tap "nalert";    expect "answer: none" 3
  tap "ask";       expect "Your name" 3          # an alert with a field, its text there already
  tap "OK";        expect "answer: 0 Ada" 3      # the button's index, then each field's text
  tap "form";      expect "form: none" 3
  tap "edit";      expect "Host" 3               # a form, presented: its fields' labels
  expect "A note under the form." 3
  tap "Check"; sleep 1                          # its button: a :tap
  tap "Save";      expect "form: 1 example.org 443 1 1 checked" 3   # each control's value, read as it closes
  tap "invoice";   expect "invoice: none" 3
  tap "pay";       expect "5,000 sats" 3         # the sheet: the amount, the QR code, Copy, Open in Wallet
  expect "Waiting for the storybook..." 3       # the status line Lisp set
  tap "Done";      expect "invoice: closed" 3
  tap "look";      expect "previewed: no" 3
  tap "open note"; sleep 2                      # Quick Look over the app
  tap "close";     expect "previewed: yes" 3     # iOS 27's Quick Look: its X, "close" (the story's own is under it)
  # a table asking Lisp for each cell as it scrolls in, synchronously (modus's mailbox): rows far down appear
  tap "live";      expect "live 1" 3
  for i in 1 2 3; do if on_screen "live 30"; then break; fi; swipe_points 200 700 200 250; done
  expect "live 30" 3
  # an ordinary iPhone app over the storybook (darwin-nav/-table/-browser.lisp): its navigation, a table of sections,
  # a pushed screen and the back swipe, a menu and the status ring, a swipe action, a chat's compose bar, a browser's
  # folders and its preview shelf; the readout under it says what it heard last
  tap "app";       expect "app: none" 3
  tap "open app";  expect "Story App" 3
  expect "Places" 3; expect "folders and a file" 3   # a section header, a row's subtitle
  tap "Inbox";     expect "Inbox" 3; expect "Back" 3
  swipe_points 2 400 300 400; sleep 1             # the system's back swipe
  expect "Places" 3
  tap "More";      expect "Show Status" 3
  tap "Show Status"; expect "Status" 3             # the ring, in the bar
  tap "Status";    expect "40%" 3                  # its panel follows the work
  tap "Cancel";    sleep 1
  swipe_points 330 265 80 265; sleep 1            # a row's swipe actions, Delete at the edge
  expect "Flag" 3
  tap "Flag";      sleep 1
  tap "Chat";      expect "No Messages" 3
  # the field: left of Send (its placeholder is no label of its own)
  send_at=$(tree | python3 -c 'import json,sys
def walk(n):
    if isinstance(n,dict):
        if n.get("AXLabel")=="Send" and n.get("frame"): f=n["frame"]; print(int(f["x"])-120, int(f["y"]+f["height"]/2)); raise SystemExit
        for c in n.get("children") or []: walk(c)
    elif isinstance(n,list):
        for c in n: walk(c)
walk(json.load(sys.stdin))')
  [ -n "$send_at" ] && axe touch -x "${send_at% *}" -y "${send_at#* }" --down --up --delay 0.3 --udid "$UDID" >/dev/null; sleep 1
  axe type "hello" --udid "$UDID" >/dev/null; sleep 1
  tap "Send";      sleep 1
  if on_screen "Hello" || on_screen "hello"; then ok "the compose bar's message, a row"; else fail "the compose bar's message"; fi
  tap "Back";      sleep 1
  tap "Browse";    expect "notes.txt" 3
  tap "docs";      expect "plan.md" 3              # a folder slides in under the bar that holds still
  swipe_points 60 500 350 500; sleep 1            # the browser's own swipe goes up a folder
  expect_not "plan.md"
  tap "notes.txt"; expect "A second line." 3      # the file in the shelf
  tap "Close";     expect_not "A second line."
  tap "Back";      expect "Story App" 3            # out of the browser
  tap "Close";     expect "app: closed" 3
  # round to the first page (the GPU view went; its frame hook too), past any pages after this one
  for i in 1 2 3 4; do tap "next"; sleep 1; if on_screen "A plain label."; then break; fi; done
  expect "A plain label." 3
  tap "close";     expect_not "storybook"
}

# LAUNCH=1: (re)launch the app with the storybook open (KILN_STORYBOOK, passed through simctl as SIMCTL_CHILD_*),
# instead of expecting it open: the desk's way in has places that depend on the screen, an iPhone's or an iPad's.
if [ -n "${LAUNCH:-}" ]; then
  xcrun simctl terminate "$UDID" org.modus-lisp.modus >/dev/null 2>&1 || true
  SIMCTL_CHILD_KILN_STORYBOOK=1 xcrun simctl launch "$UDID" org.modus-lisp.modus >/dev/null
  sleep 12
fi

SUITE=${SUITE:-}
for name in $(sed -n 's/^suite_\([A-Za-z0-9_]*\)() {.*/\1/p' "$0"); do
  if [ -z "$SUITE" ] || [ "$SUITE" = "$name" ]; then
    echo "== suite $name"
    "suite_$name" || true
  fi
done

echo "== $PASS passed, $FAIL failed (screenshots in $SHOTS)"
[ "$FAIL" -eq 0 ]
