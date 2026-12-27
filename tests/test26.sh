#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# dependencies between cells after a formula is replaced: no false circular references, and everything is updated

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test26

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
    KEYS="$1"$':w! test26_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

CIRC="Circular reference in eval (cell"
GET='RECALC\nGETNUM A0:C0'

### a formula is replaced, and what it needed can now depend on it
test_output "LET B0=5\nLET A0=B0+1\n$GET\nGETEXP A0" "6\n5\n6\nB0+1"
# through other cell
test_output "LET C0=7\nLET A0=C0\n$GET" "7\n8\n7"
test_output "LET B0=5\nLET A0=C0\n$GET" "6\n5\n6"
# by other formula
test_output "LET B0=A2+1\nLET A0=B0+1\n$GET" "6\n5\n6"
test_output "LET B0=@sum(A2:B2)\nLET A0=B0+1\n$GET" "9\n8\n9"
# text formulas
test_output "LEFTSTRING B4=\"z\"\nLEFTSTRING A4=B4#\"w\"\nRECALC\nGETSTRING A4:B4" "zw\nz"
# twice
test_output "LET B0=5\nLET A0=B0+1\nLET A0=2\nLET B0=A0+1\n$GET" "2\n3\n4"
# undo and redo
INV='LET B0=5\nLET A0=B0+1'
test_output "$INV\nUNDO\nUNDO\n$GET" "1\n2\n3"
test_output "$INV\nUNDO\nUNDO\nREDO\nREDO\n$GET" "6\n5\n6"
test_output "$INV\nUNDO\nUNDO\nLET A0=20\n$GET" "20\n21\n22"

### a real circular reference is still detected
test_output "LET A0=A0+1" "${CIRC} A0)\n${CIRC} A0)"
test_output "LET A0=B0" "${CIRC} B0)"
test_output "LET A0=C0" "${CIRC} C0)"
test_output "$INV\nLET B0=C0" "${CIRC} C0)"

### C2 depends on A2 by two ways. If one is removed, the other one remains
test_output "LET B2=1\nLET A2=10\nRECALC\nGETNUM A2:C2" "10\n1\n11"
test_output "LET C2=B2+1\nLET A2=10\nRECALC\nGETNUM A2:C2" "10\n10\n11"

### ranges of other sheet: the cell with the same name is not the same cell
test_output "LET A0=@sum({\"Sheet2\"}!A0:A1)\n$GET" "300\n301\n302"
test_output "LET A0=@sum({\"Sheet2\"}!A0:A1)\nMOVETOSHEET \"Sheet2\"\nFILL A0:A0 5 0\nMOVETOSHEET \"Sheet1\"\nGETNUM A0:C0" "205\n206\n207"
test_output "LET A0=@sum(A0:A1)" "${CIRC} A0)"

### paste
YANK='LET E0=5\nLET F0=E0+1\nYANKAREA {"Sheet1"}!E0:F0 "a"\nGOTO A0\nPASTEYANKED {"Sheet1"} 0'
test_output "$YANK \"c\"\nGETNUM A0:C0" "5\n6\n7"
# E0:F0 refer to each other in the opposite direction than A0:B0
YANK2='LET F0=5\nLET E0=F0+1\nYANKAREA {"Sheet1"}!E0:F0 "a"\nGOTO A0\nPASTEYANKED {"Sheet1"} 0 "c"'
test_output "$YANK2\nGETNUM A0:C0" "6\n5\n6"
test_output "$YANK2\nUNDO\nGETNUM A0:C0\nREDO\nGETNUM A0:C0" "1\n2\n3\n6\n5\n6"
test_output "$YANK2\nUNDO\nLET A0=3\n$GET" "3\n4\n5"
# over a text, with a cell that needs the one below
test_output 'LET A6=A7+1\nLET A7=9\nYANKAREA {"Sheet1"}!A6:A7 "a"\nGOTO B4\nPASTEYANKED {"Sheet1"} 0 "c"\nGETNUM B4:B5' "10\n9"

### with the keyboard
SHEET='let A2 = 4\nlet B2 = A2\nlet C2 = B2+A2\nleftstring A4 = "x"\nleftstring B4 = A4#"y"\nmovetosheet "Sheet2"\nlet A0 = 100\nlet A1 = 200\nmovetosheet "Sheet1"'
test_keys $'gg0l=5\nh=B0+1\n' "movetosheet \"Sheet1\"\nlet A0 = B0+1\nlet B0 = 5\nlet C0 = B0+1\n$SHEET"
test_keys $'gg0lxh=B0+1\n' "movetosheet \"Sheet1\"\nlet A0 = B0+1\nlet C0 = B0+1\n$SHEET"
test_keys $'gg0lx=9\nh=C0\n' "movetosheet \"Sheet1\"\nlet A0 = C0\nlet B0 = 9\nlet C0 = B0+1\n$SHEET"

rm -f ${NAME}_out.sc
assert_end ${NAME}
