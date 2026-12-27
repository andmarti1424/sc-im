#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# yank 10 rows x 1 column of formulas, and paste its values (Pv) in the same place

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test10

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

# print the sheets and cells of the file that was saved
cells() {
    [ -f ${NAME}_out.sc ] || return 0
    sed -n -e 's/{"Sheet1"}!//g' -e '/^\(movetosheet\|let\|leftstring\|rightstring\) /p' ${NAME}_out.sc
}

# $1 file $2 commands. Print the output, without the name of the first sheet in the formulas
output() {
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written' | sed 's/{"Sheet1"}!//g'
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
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    cells
}
# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 commands. $2 expected cells once saved
test_saved() {
    rm -f ${NAME}_out.sc
    CMD="$1\nEXECUTE \"w! ${NAME}_out.sc\""
    assert 'output ${NAME}.sc "$CMD" > /dev/null; cells' "$2"
    check_vallog
}

# $1 keys. $2 expected cells once saved
test_keys() {
    KEYS="$1"$':w! test10_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

GET='GETNUM B0:B9\nGETNUM C9\nGETEXP B9\nGETEXP C9'
NUMS="2\n6\n12\n20\n30\n42\n56\n72\n90\n110\n111"
PV='YANKAREA {"Sheet1"}!B0:B9 "a"\nGOTO B0\nPASTEYANKED {"Sheet1"} 0 "v"'
BEFORE="$NUMS\nA9*2+B8\nB9+1"
# there are no formulas in B, and those that refer to it are not modified
AFTER="$NUMS\nB9+1"

test_output "$GET" "$BEFORE"
test_output "$PV\n$GET" "$AFTER"
test_output "$PV\nRECALC\n$GET" "$AFTER"
test_output "$PV\nUNDO\n$GET" "$BEFORE"
test_output "$PV\nUNDO\nREDO\n$GET" "$AFTER"
test_output "$PV\n$PV\nUNDO\nUNDO\n$GET" "$BEFORE"
# B does not depend on A any more
test_output "$PV\nLET A9=100\nRECALC\nGETNUM B9:C9" "110\n111"
test_output "$PV\nUNDO\nLET A9=100\nRECALC\nGETNUM B9:C9" "290\n291"

# the same with the keyboard
FORMULAS='movetosheet "Sheet1"\nlet A0 = 1\nlet B0 = A0*2\nlet C0 = B0+1\nlet A1 = 2\nlet B1 = A1*2+B0\nlet C1 = B1+1\nlet A2 = 3\nlet B2 = A2*2+B1\nlet C2 = B2+1\nlet A3 = 4\nlet B3 = A3*2+B2\nlet C3 = B3+1\nlet A4 = 5\nlet B4 = A4*2+B3\nlet C4 = B4+1\nlet A5 = 6\nlet B5 = A5*2+B4\nlet C5 = B5+1\nlet A6 = 7\nlet B6 = A6*2+B5\nlet C6 = B6+1\nlet A7 = 8\nlet B7 = A7*2+B6\nlet C7 = B7+1\nlet A8 = 9\nlet B8 = A8*2+B7\nlet C8 = B8+1\nlet A9 = 10\nlet B9 = A9*2+B8\nlet C9 = B9+1'
VALUES='movetosheet "Sheet1"\nlet A0 = 1\nlet B0 = 2\nlet C0 = B0+1\nlet A1 = 2\nlet B1 = 6\nlet C1 = B1+1\nlet A2 = 3\nlet B2 = 12\nlet C2 = B2+1\nlet A3 = 4\nlet B3 = 20\nlet C3 = B3+1\nlet A4 = 5\nlet B4 = 30\nlet C4 = B4+1\nlet A5 = 6\nlet B5 = 42\nlet C5 = B5+1\nlet A6 = 7\nlet B6 = 56\nlet C6 = B6+1\nlet A7 = 8\nlet B7 = 72\nlet C7 = B7+1\nlet A8 = 9\nlet B8 = 90\nlet C8 = B8+1\nlet A9 = 10\nlet B9 = 110\nlet C9 = B9+1'
test_keys $'gg0lvjjjjjjjjjygg0lPv' "$VALUES"
test_keys $'gg0lvjjjjjjjjjygg0lPvu' "$FORMULAS"
test_keys $'gg0lvjjjjjjjjjygg0lPvu\x12' "$VALUES"

rm -f ${NAME}_out.sc
assert_end ${NAME}
