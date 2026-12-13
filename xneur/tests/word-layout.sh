#!/bin/bash
# Usage: tests/word-layout.sh /path/to/built/xneur
# Requires Xvfb, xauth, setxkbmap, xdotool, Python 3 with PyGObject, python-xlib and GTK 3.
set -euo pipefail
binary=$(realpath "${1:?Pass the built XNeur executable}")
test -x "$binary"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" XDG_CONFIG_HOME="$tmp/.config"
export GTK_IM_MODULE=gtk-im-context-simple GDK_BACKEND=x11 NO_AT_BRIDGE=1
mkdir -p "$HOME"/.xneur/languages/{us,ua,ru}
cd "$HOME"
cat >.xneur/xneurrc <<'CONF'
Version 0.21.0
ManualMode No
LayoutRememberMode No
CorrectCapitalLetterAfterDot No
CorrectSpaceWithPunctuation No
CompatibilityWithCompletion No
LogLevel Trace
AddBind ChangeWord Break
CheckOnProcess No
CheckSimilarWords No
LogSave No
PlaySounds No
TrackingInput Yes
Autocompletion No
EducationMode No
ShowPopup No
ShowOSD No
CONF
# Minimal fixtures keep the regression independent of installed dictionaries.
echo '^(дяку|дякую|дуб|привіт|будинок|юрист|тут)$' >.xneur/languages/ua/dictionary
echo '^hello$' >.xneur/languages/us/dictionary
echo '^привет$' >.xneur/languages/ru/dictionary
xvfb-run -a -s "-noreset -nolisten tcp" bash -eu -s -- "$binary" <<'TEST'
setxkbmap -layout us,ua,ru,us -variant ,winkeys,,
python3 -u - <<'PY' >result &
import gi
gi.require_version('Gtk', '3.0')
from gi.repository import Gtk
window = Gtk.Window(title='XNeurTest')
entry = Gtk.Entry()
window.add(entry)
entry.connect('changed', lambda widget: print(widget.get_text()))
window.show_all()
Gtk.main()
PY
editor=$!
timeout 10 xdotool search --sync --onlyvisible --name XNeurTest windowfocus
stdbuf -oL "$1" >daemon.log 2>&1 &
daemon=$!
trap 'kill "$daemon" "$editor" 2>/dev/null || true; wait || true' EXIT
sleep 3
expected=''
check() {
    expected+="$1 "
    shift
    # Inject physical keys without xdotool temporarily switching to US.
    python3 - "$@" <<'KEYS'
import sys, time
from Xlib import X, XK, display
from Xlib.ext import xtest
d = display.Display()
for chord in sys.argv[1:]:
    keys = [int(k) if k.isdigit() else d.keysym_to_keycode(XK.string_to_keysym(k))
            for k in chord.split('+')]
    for key in keys:
        xtest.fake_input(d, X.KeyPress, key)
    for key in reversed(keys):
        xtest.fake_input(d, X.KeyRelease, key)
    d.sync()
    time.sleep(.045)
KEYS
    for attempt in {1..60}; do
        kill -0 "$daemon" || { cat daemon.log; exit 1; }
        if [[ $(tail -1 result) == "$expected" ]]; then return; fi
        sleep .05
    done
    tail -40 daemon.log >&2
    printf 'Expected <%s>, got <%s>\n' "$expected" "$(tail -1 result)" >&2
    exit 1
}
# Physical keys 59, 60, 61 are comma, period, slash in US.
check дякую l z r e 60 space
expected=''
check lzre. Pause
check дякую. l z r e 60 60 space
check hello, h e l l o Shift_L+61 space
check дуб l e 59 space
check hello. h e l l o 61 space
check будинок, 59 e l b y j r 59 space
check hello h e l l o space
check юрист. 60 h b c n 60 space
check тут, n e n Shift_L+61 space
check привет g h b d t n space
check hello h e l l o space
expected=${expected%hello }
check руддщ Pause
check hello h e l l o space
check привіт... g h b d s n 60 60 60 space
echo "Passed: $expected"
TEST
