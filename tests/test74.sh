#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# the colors that a sheet has (color, define_color and redefine_color) are kept when it is saved. Issue #835. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test74

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im
RC=$XDG_CONFIG_HOME/sc-im/scimrc

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

# $1 "curses" if the interface was used: ncurses itself has blocks "possibly lost"
check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    [ "$1" == "curses" ] || assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}

# $1 file. $2 commands. Without the interface
run() {
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$2" 2>&1 | grep -v '^$\|Interp\|Writing file\|written' || true
}

# $1 file. $2 keys, separated by a space. With the interface, in a terminal that can change its colors
keys() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.5)[0]:
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}

# print the lines of colors of a file, as they are written
colors() { grep -i '^ *\(re\|\)\(define_\|\)color ' $1 || true; }
# and the other ones
others() { grep -v -i '^ *\(re\|\)\(define_\|\)color ' $1; }

O=${NAME}_out.sc
O2=${NAME}_out2.sc
COLORS="$(colors ${NAME}.sc)"
assert "colors ${NAME}.sc | wc -l"                            "6"

### without the interface: the colors are not used, but they are not lost. They are as they were written, and in the same order
run ${NAME}.sc "EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          "$COLORS"
check_vallog
# they are before the cells, that can use them
assert "grep -n '^let\|^COLOR' $O | cut -d: -f2 | cut -d' ' -f1 | uniq" "COLOR\nlet"
# the rest of the file is the same as if there were no colors
others ${NAME}.sc > ${NAME}_in.sc
run ${NAME}_in.sc "EXECUTE \"w! $O2\"" > /dev/null
assert "others $O"                                          "$(cat $O2)"
assert "colors $O2"                                         ""
check_vallog
# they are not repeated when it is saved again
run $O "LET A0=6
EXECUTE \"w! $O2\"
EXECUTE \"w! $O2\"" > /dev/null
assert "colors $O2"                                         "$COLORS"
assert "grep -c '^let A0 = 6' $O2"                          "1"
check_vallog

### only the ones of the sheet are saved: not the ones of scimrc, and not the ones of commands
echo 'color "type=STRG fg=RED bg=BLACK"
define_color "mine" 1 2 3
redefine_color "BLUE" 1 2 3' > $RC
run ${NAME}.sc "COLOR \"type=STRG fg=BLUE bg=BLACK\"
DEFINE_COLOR \"other\" 4 5 6
EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          "$COLORS"
check_vallog
run ${NAME}_in.sc "COLOR \"type=STRG fg=BLUE bg=BLACK\"
EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          ""
check_vallog
rm $RC

### a theme is a sheet with just colors
for THEME in ../themes/*.sc; do
    run $THEME "LET A0=1
EXECUTE \"w! $O\"" > /dev/null
    assert "colors $O"                                      "$(colors $THEME)"
    assert "grep -c '^let A0 = 1' $O"                       "1"
    check_vallog
done

### other documents have not the colors of the previous one
run ${NAME}.sc "EXECUTE \"load ${NAME}_in.sc\"
EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          ""
check_vallog
run ${NAME}_in.sc "EXECUTE \"load ${NAME}.sc\"
EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          "$COLORS"
check_vallog
echo '1,2' > ${NAME}_in.csv
run ${NAME}.sc "EXECUTE \"load ${NAME}_in.csv\"
EXECUTE \"w! $O\"" > /dev/null
assert "colors $O"                                          ""
check_vallog

### with the interface, as in the issue: edit and :x
cp ${NAME}.sc $O
keys $O '=1\r :x\r' > /dev/null
assert "colors $O"                                          "$COLORS"
check_vallog curses
# the cells that use a color defined in the sheet keep it, also when the file is opened again
assert "grep cellcolor $O"                                  'cellcolor A0 "fg=sky bg=sand"'
keys $O '=2\r :x\r' > /dev/null
assert "colors $O; grep cellcolor $O"                       "$COLORS\ncellcolor A0 \"fg=sky bg=sand\""
check_vallog curses
# :color changes the color of the session, and it is not saved
keys $O ':color\x20"type=STRG\x20fg=RED\x20bg=BLACK"\r =3\r :x\r' > /dev/null
assert "colors $O"                                          "$COLORS"
check_vallog curses

clean
assert_end ${NAME}
