#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# a new change after some undo: only the changes that were undone have to be removed

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test25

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
    KEYS="$1"$':w! test25_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

GET='GETNUM A0:C0'

# two changes, one undo, and then other changes: the first one must remain in the list
CH='LET A0=10\nLET B0=20\nUNDO\nLET C0=30\nLET C0=40'
test_output "$CH\n$GET" "10\n2\n40"
test_output "$CH\nUNDO\n$GET" "10\n2\n30"
test_output "$CH\nUNDO\nUNDO\n$GET" "10\n2\n3"
test_output "$CH\nUNDO\nUNDO\nUNDO\n$GET" "1\n2\n3"
test_output "$CH\nUNDO\nUNDO\nUNDO\nUNDO" "No UNDO's left."
test_output "$CH\nUNDO\nUNDO\nUNDO\nREDO\nREDO\nREDO\n$GET\nREDO" "10\n2\n40\nNo REDO's left."

# undo everything. all of them are removed
ALL='LET A0=10\nLET B0=20\nUNDO\nUNDO\nLET C0=30'
test_output "$ALL\n$GET\nREDO" "1\n2\n30\nNo REDO's left."
test_output "$ALL\nUNDO\n$GET\nUNDO" "1\n2\n3\nNo UNDO's left."

# only one change
test_output "LET A0=10\nUNDO\nLET B0=20\nUNDO\n$GET\nREDO\n$GET" "1\n2\n3\n1\n20\n3"

# three changes, and two undo
THREE='LET A0=10\nLET B0=20\nLET C0=30\nUNDO\nUNDO\nLET C0=40'
test_output "$THREE\n$GET\nREDO" "10\n2\n40\nNo REDO's left."
test_output "$THREE\nUNDO\nUNDO\n$GET\nUNDO" "1\n2\n3\nNo UNDO's left."

# with the keyboard
SAVED() { echo "movetosheet \"Sheet1\"\nlet A0 = $1\nlet B0 = $2\nlet C0 = $3"; }
test_keys $'gg0=10\nl=20\nul=30\n' "$(SAVED 10 2 30)"
test_keys $'gg0=10\nl=20\nul=30\nuu' "$(SAVED 1 2 3)"

rm -f ${NAME}_out.sc
assert_end ${NAME}
