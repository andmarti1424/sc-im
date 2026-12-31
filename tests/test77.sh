#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# colors in terminals with 256 colors, and just 256 pairs of them, or 8 colors: nothing blinks or is inverted. Issue #767. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test77

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out* ${NAME}_ti; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im
RC=$XDG_CONFIG_HOME/sc-im/scimrc

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

# ncurses itself has blocks "possibly lost"
check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}

# open ${NAME}_in.sc, and print how its texts are shown: "text foreground background attributes". d is the default color.
# $1 terminal. $2 texts to look for, separated by a space. "attributes": print just all the ones that are used in the screen
screen() {
    python3 -c 'import fcntl, os, pty, re, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 120, 0, 0))
    os.environ["TERM"] = sys.argv[1]
    os.execvp(sys.argv[3], sys.argv[3:])
out, limit, quitting = b"", time.time() + 40, False
while time.time() < limit:
    if not select.select([fd], [], [], 0.7)[0]:
        if b"NORMAL" in out and not quitting:
            quitting, screen = True, out
            os.write(fd, b":q!\r")
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)

fg = bg = "d"
attrs, used, found = set(), set(), {}
names = {1: "bold", 2: "dim", 3: "italic", 4: "underline", 5: "blink", 7: "reverse"}
# sequences that set attributes; other sequences; and texts
for sgr, other, text in re.findall(r"\x1b\[([0-9;]*)m|(\x1b(?:\[[?>0-9;]*[A-Za-z]|[()].|[=>78M]|\][^\x07\x1b]*(?:\x07|\x1b\\))|[\x00-\x1f])|([^\x00-\x1f]+)", screen.decode("utf-8", "replace")):
    if text:
        if text.strip(): used |= attrs
        for t in sys.argv[2].split(" "):
            if t in text: found.setdefault(t, " ".join([t, str(fg), str(bg)] + sorted(attrs)))
        continue
    if other: continue
    codes = [int(c or 0) for c in sgr.split(";")]
    while codes:
        c = codes.pop(0)
        if c == 0: fg, bg, attrs = "d", "d", set()
        elif c in names: attrs = attrs | {names[c]}
        elif 30 <= c <= 37: fg = c - 30
        elif 40 <= c <= 47: bg = c - 40
        elif 90 <= c <= 97: fg = c - 82
        elif 100 <= c <= 107: bg = c - 92
        elif c == 39: fg = "d"
        elif c == 49: bg = "d"
        elif c in (38, 48):
            codes.pop(0)
            if c == 38: fg = codes.pop(0)
            else: bg = codes.pop(0)
        elif 22 <= c <= 27: attrs = attrs - ({"bold", "dim"} if c == 22 else {names[c - 20]})
if sys.argv[2] == "attributes": print(" ".join(sorted(used - {"bold"})))
else: print("\n".join(found.get(t, t + " not found") for t in sys.argv[2].split(" ")))' "$1" "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}_in.sc --nodebug
}

# a terminal with 256 colors that can use just 256 pairs of foreground and background at the same time
mkdir ${NAME}_ti
infocmp xterm-256color | sed 's/^xterm-256color|/pairs-256color|/; s/pairs#[^,]*,/pairs#256,/' > ${NAME}_in.ti
tic -o ${NAME}_ti ${NAME}_in.ti
for T in xterm-256color linux; do infocmp $T | tic -o ${NAME}_ti -; done
export TERMINFO=$PWD/${NAME}_ti
assert "infocmp pairs-256color | grep -o 'colors#[^,]*\|pairs#[^,]*' | sort" 'colors#0x100\npairs#0x100'
TERMS="xterm-256color pairs-256color linux"

### every combination of colors
COLORS=(DEFAULT_COLOR BLACK RED GREEN YELLOW BLUE MAGENTA CYAN WHITE)
CODES=(d 0 1 2 3 4 5 6 7)
rm -f $RC
: > ${NAME}_in.sc
TEXTS=""
EXPECTED=""
for f in {0..8}; do
    for b in {0..8}; do
        CELL=$(printf "\\x$(printf %x $((65 + b)))")$f
        echo "leftstring $CELL = \"f${f}b$b\"
cellcolor $CELL \"fg=${COLORS[f]} bg=${COLORS[b]}\"" >> ${NAME}_in.sc
        TEXTS="$TEXTS f${f}b$b"
        EXPECTED="$EXPECTED\nf${f}b$b ${CODES[f]} ${CODES[b]}"
    done
done
echo 'goto A15' >> ${NAME}_in.sc
for T in $TERMS; do
    # the last one, white on white, is out of the pairs that linux can use
    if [ $T == linux ]; then
        TEXTS=${TEXTS% f8b8}
        EXPECTED=${EXPECTED%\\nf8b8 7 7}
    fi
    assert "screen $T '${TEXTS:1}'"                         "${EXPECTED:2}"
    check_vallog
done

### nothing blinks, is underlined or inverted if it was not asked. Both with the default colors and with the themes
for T in $TERMS; do
    for THEME in '' ../themes/*.sc; do
        rm -f $RC
        [ -z "$THEME" ] || cp $THEME $RC
        assert "screen $T attributes"                       ""
        check_vallog
    done
done

### the ones that were asked are shown, together with the color
echo 'color "type=NUMB fg=WHITE bg=BLUE underline=1"
color "type=STRG fg=RED bg=WHITE reverse=1"
color "type=EXPRESSION fg=YELLOW bg=GREEN blink=1"
color "type=HEADINGS fg=WHITE bg=BLACK"
color "type=HEADINGS_ODD fg=BLACK bg=CYAN"' > $RC
echo 'let A1 = 123
leftstring B1 = "text"
let C1 = A1+100
goto E9' > ${NAME}_in.sc
for T in xterm-256color pairs-256color; do
    assert "screen $T '123.00 text 223.00 G'"               '123.00 7 4 underline\ntext 1 7 reverse\n223.00 3 2 blink\nG 7 0'
    check_vallog
done

### colors defined by the user are after the 8 ones of the terminal
echo 'define_color "c1" 10 20 30
define_color "c2" 40 50 60
define_color "c3" 40 50 60
define_color "c4" 40 50 60
define_color "c5" 40 50 60
define_color "c6" 40 50 60
color "type=NUMB fg=c1 bg=c6"
color "type=STRG fg=c6 bg=WHITE"
color "type=EXPRESSION fg=WHITE bg=c2"' > $RC
for T in xterm-256color pairs-256color; do
    assert "screen $T '123.00 text 223.00'"                 '123.00 8 13\ntext 13 7\n223.00 7 9'
    check_vallog
done
# up to 24 of them
for i in {7..24}; do echo "define_color \"c$i\" 40 50 60"; done >> $RC
echo 'color "type=NUMB fg=c24 bg=c23"' >> $RC
assert "screen xterm-256color '123.00 text 223.00'"         '123.00 31 30\ntext 13 7\n223.00 7 9'
check_vallog
# with 256 pairs there is no place for more than 6: the other ones are not defined, and the previous ones still work
sed -i '/c24 bg/d' $RC
assert "screen pairs-256color '123.00 text 223.00'"         '123.00 8 13\ntext 13 7\n223.00 7 9'
check_vallog

clean
assert_end ${NAME}
