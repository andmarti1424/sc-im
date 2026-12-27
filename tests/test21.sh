#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# copy to clipboard, and other commands that are applied over a range (issue 996)
#
# The size of the buffer was wrong when the range was added to the command. It is only
# noticed ("buffer overflow detected") if sc-im is built as many distributions do:
#   make -C src clean
#   make -C src CC="gcc -O2 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3"

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test21

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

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

# $1 cell. $2 options. Copy the cell and print the clipboard. '|' shows where it ends
ccopy() {
    rm -f ${NAME}_clip
    echo -e "GOTO $1\nEXECUTE \"ccopy\"" | eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload "--default_copy_to_clipboard_cmd='cat > ${NAME}_clip <'" $2 > /dev/null 2>&1
    [ -f ${NAME}_clip ] && echo "$(cat ${NAME}_clip)|"
}

# $1 keys to send. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.sc
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.1)[0]: continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
    if not sent and b"Sheet1" in out:
        os.write(fd, sys.argv[1].encode())
        sent = True
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug $OPTIONS
    [ -f ${NAME}_out.sc ] && grep -E '^(let|leftstring|rightstring|label|fmt|format|cellcolor|pad) ' ${NAME}_out.sc
}

# $1 cell. $2 options. $3 expected content of the clipboard
test_ccopy() {
    CELL="$1"; OPT="$2"
    assert 'ccopy "$CELL" "$OPT"' "$3"
    check_vallog
}

# $1 keys. $2 options. $3 expected cells once saved
test_keys() {
    KEYS="$1"$':w! test21_out.sc\n:q!\n'; OPTIONS="$2"
    assert 'keys "$KEYS"' "$3"
    check_vallog curses
}

### only one cell: number, strings aligned to the left and to the right, format, empty
test_ccopy A0 "" "      3.00|"
test_ccopy B0 "" "hello     |"
test_ccopy B1 "" "       a b|"
test_ccopy D0 "" "     1.500|"
test_ccopy H9 "" "          |"
test_ccopy A0 "--copy_to_clipboard_delimited_tab" "3.00\t|"
test_ccopy B0 "--copy_to_clipboard_delimited_tab" "hello\t|"
test_ccopy H9 "--copy_to_clipboard_delimited_tab" "\t|"

### a range selected with the keyboard
A0="let A0 = 3\nleftstring B0 = \"hello\"\nleftstring C0 = \"12\"\nlet D0 = 1.5\nfmt D0 \"0.000\""
SHEET="$A0\nlet A1 = 1\nrightstring B1 = \"a b\"\nlet A2 = 2"
CLIP="--default_copy_to_clipboard_cmd=cat>${NAME}_clip<"
rm -f ${NAME}_clip
test_keys $'gg0vlj:ccopy\n' "$CLIP" "$SHEET"
assert "cat ${NAME}_clip" "      3.00hello     \n      1.00       a b"
# after the other command, to check that nothing was left from it
test_keys $'gg0lvj:cellcolor "fg=RED"\ngg0:ccopy\n' "$CLIP" "$SHEET\ncellcolor B0 \"fg=RED\"\ncellcolor B1 \"fg=RED\""
assert "cat ${NAME}_clip" "      3.00"

### the other commands that add a range had the same problem. If sc-im crashes there is nothing saved
test_keys $'gg0vjj:fill 10 5\n' "" "let A0 = 10\nleftstring B0 = \"hello\"\nleftstring C0 = \"12\"\nlet D0 = 1.5\nfmt D0 \"0.000\"\nlet A1 = 15\nrightstring B1 = \"a b\"\nlet A2 = 20"
test_keys $'gg0vjj:sort "+#A"\n' "" "let A0 = 1\nleftstring B0 = \"hello\"\nleftstring C0 = \"12\"\nlet D0 = 1.5\nfmt D0 \"0.000\"\nlet A1 = 2\nrightstring B1 = \"a b\"\nlet A2 = 3"
test_keys $'gg0ll:strtonum\n' "" "let A0 = 3\nleftstring B0 = \"hello\"\nleftstring C0 = \"\"\nlet C0 = 12\nlet D0 = 1.5\nfmt D0 \"0.000\"\nlet A1 = 1\nrightstring B1 = \"a b\"\nlet A2 = 2"
test_keys $'gg0vj:format "0.0"\n' "" "let A0 = 3\nfmt A0 \"0.0\"\nleftstring B0 = \"hello\"\nleftstring C0 = \"12\"\nlet D0 = 1.5\nfmt D0 \"0.000\"\nlet A1 = 1\nfmt A1 \"0.0\"\nrightstring B1 = \"a b\"\nlet A2 = 2"
test_keys $'gg0vl:formatcol 12 3 0\n' "" "format A 12 3 0\nformat B 12 3 0\n$SHEET"
# it is applied to the whole column
test_keys $'gg0vj:pad 2\n' "" "$SHEET\npad 2 A0:A2"
test_keys $'gg0vj:cellcolor "fg=RED"\ngg0vj:unformat\n' "" "$SHEET"
test_keys $'gg0vj:datefmt "%d/%m/%Y"\n' "" "$SHEET"
test_keys $'gg0lvl:autofit\n' "" "$SHEET"
test_keys $':addfilter "#A > 1"\ngg0vjj:filteron\n' "" "$SHEET"

rm -f ${NAME}_out.sc ${NAME}_clip
assert_end ${NAME}
