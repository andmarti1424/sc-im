#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# delete a sheet that is used by other sheets, by undo, or by what was yanked (issue 937)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test22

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
# $1 file $2 commands. $3 expected output
test_output() {
    FILE="$1"; CMD="$2"
    assert 'output "$FILE" "$CMD"' "$3"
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
    KEYS="$1"$':w! test22_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

DEL='DELSHEET! "Sheet2"'

### every way of using other sheet. What refers to Sheet2 becomes @ref, and the rest is not modified
FORMULAS='movetosheet "Sheet1"\nlet A0 = @ref\nlet B0 = {"Sheet3"}!A0\nlet C0 = 3\nlet D0 = A0+1\nlet A1 = @ref*2+C0\nlet B1 = @sum({"Sheet3"}!A0:{"Sheet3"}!A1)\nlet C1 = 4\nlet A2 = @ref\nlet B2 = C0*2\nlet A3 = @ref+C0\nleftstring B3 = {"Sheet3"}!B0\nlet A4 = @if(C0>0,@ref,C0)\nlet B4 = @sum(C0:C1)\nleftstring A5 = @ref\nleftstring A6 = @ref#"x"\nlet A8 = @ref\nlet A9 = -(@ref-@ref)\nlet A10 = @ref'
SHEET3='movetosheet "Sheet3"\nlet A0 = 7\nleftstring B0 = "bye"\nlet D0 = @ref\nlet A1 = 8\nmovetosheet "Sheet1"'
test_saved "$DEL" "$FORMULAS\n$SHEET3"
# what was saved can be read again, and gives the same
test_saved "$DEL" "$FORMULAS\n$SHEET3"
mv ${NAME}_out.sc ${NAME}_in.sc
CMD="EXECUTE \"w! ${NAME}_out.sc\""
assert 'output ${NAME}_in.sc "$CMD" > /dev/null; cells' "$FORMULAS\n$SHEET3"
check_vallog
rm ${NAME}_in.sc

### values
VALUES="GETNUM B0:B2\nGETSTRING B3\nGETNUM B4\nGETEXP A0\nGETEXP A3\nGETEXP D0"
test_output ${NAME}.sc "GETNUM A0:A4\nGETSTRING A5:A6" "1\n5\n6\n9\n1\nhello\nhellox"
test_output ${NAME}.sc "$DEL\n$VALUES" "7\n15\n6\nbye\n7\n@ref\n@ref+C0\nA0+1"
test_output ${NAME}.sc "$DEL\nRECALC\n$VALUES" "7\n15\n6\nbye\n7\n@ref\n@ref+C0\nA0+1"
# the cell can be used again, and what depends on it is updated
test_output ${NAME}.sc "$DEL\nLET A0=20\nRECALC\nGETNUM A0\nGETNUM D0" "20\n21"
# a new sheet with the same name is other sheet
test_output ${NAME}.sc "$DEL\nNEWSHEET \"Sheet2\"\nLET A0 = 99\nMOVETOSHEET \"Sheet1\"\nRECALC\nGETEXP A0\nLET A0={\"Sheet2\"}!A0\nRECALC\nGETNUM A0" "@ref\n99"

### delete the other one, both, the current one, and those that cannot be deleted
test_output ${NAME}.sc "DELSHEET! \"Sheet3\"\nGETNUM A0:A3\nGETEXP B0:B2" "1\n5\n6\n9\n@ref\n@ref\nC0*2"
test_output ${NAME}.sc "$DEL\nDELSHEET! \"Sheet3\"\nGETEXP A0\nGETEXP B0:B2" "@ref\n@ref\n@ref\nC0*2"
test_output ${NAME}.sc "MOVETOSHEET \"Sheet2\"\nDELSHEET!\nMOVETOSHEET \"Sheet1\"\nGETEXP A0\nGETNUM B0" "@ref\n7"
test_output ${NAME}.sc "DELSHEET!\nMOVETOSHEET \"Sheet2\"\nGETEXP C0\nGETNUM A0" "@ref\n1"
test_output ${NAME}.sc "DELSHEET \"Sheet9\"\nGETNUM A0" "No sheet exists with that name\n1"
test_output ${NAME}.sc "$DEL\nDELSHEET! \"Sheet3\"\nDELSHEET!\nGETNUM C0" "Cannot delete the only sheet of document\n3"

### undo. Only what was done in the sheet that was deleted is lost
IN2="MOVETOSHEET \"Sheet2\"\nLET A0=11\nMOVETOSHEET \"Sheet1\""
test_output ${NAME}.sc "$IN2\n$DEL\nUNDO\nREDO\nGETNUM C0" "No UNDO's left.\nNo REDO's left.\n3"
# Sheet1, Sheet2, Sheet1
MIX="LET C0=30\n$IN2\nLET C1=40\n$DEL"
test_output ${NAME}.sc "$MIX\nUNDO\nGETNUM C0:C1\nUNDO\nGETNUM C0:C1\nUNDO" "30\n4\n3\n4\nNo UNDO's left."
test_output ${NAME}.sc "$MIX\nUNDO\nUNDO\nREDO\nGETNUM C0:C1\nREDO\nGETNUM C0:C1\nREDO" "30\n4\n30\n40\nNo REDO's left."
# delete the sheet when there are changes already undone
test_output ${NAME}.sc "LET C0=30\n$IN2\nLET C1=40\nUNDO\nUNDO\n$DEL\nREDO\nGETNUM C0:C1\nUNDO\nUNDO\nGETNUM C0:C1" "30\n40\n3\n4"
test_output ${NAME}.sc "LET C0=30\nUNDO\n$DEL\nREDO\nGETNUM C0\nREDO" "30\nNo REDO's left."
# new changes after deleting it
test_output ${NAME}.sc "$MIX\nLET C1=50\nUNDO\nGETNUM C1\nUNDO\nGETNUM C1" "40\n4"
# a formula that comes back with undo or redo cannot refer to the sheet
test_output ${NAME}.sc "LET A0=5\n$DEL\nUNDO\nGETEXP A0" "@ref"
test_output ${NAME}.sc "LET E0={\"Sheet2\"}!A0\nUNDO\n$DEL\nREDO\nGETEXP E0" "@ref"
test_output ${NAME}.sc "LET A2=5\n$DEL\nUNDO\nGETEXP A2\nUNDO" "@ref\nNo UNDO's left."
# there are changes to save, even after undoing everything
test_output ${NAME}.sc "LET C0=30\n$DEL\nUNDO\nEXECUTE \"load ${NAME}.sc\"" "Changes were made since last save. Use '!' to force the load"

### yanked cells
PASTE='PASTEYANKED {"Sheet1"} 0 "a"'
test_output ${NAME}.sc "YANKAREA {\"Sheet1\"}!A0:A2 \"a\"\n$DEL\n$PASTE\nGETEXP E5:E7" "@ref\n@ref*2+C0\n@ref"
test_output ${NAME}.sc "YANKAREA {\"Sheet2\"}!A0:A1 \"a\"\n$DEL\n$PASTE\nGETNUM E5:E6" "1\n5"

### with the interface, that shows the content of the cell. The first one is the case of the issue
AFTER="$FORMULAS\n$SHEET3"
# when the current sheet is deleted, Sheet3 is the one that remains selected
AFTER3="${AFTER%\\n*}"
test_keys $'gg0:delsheet! "Sheet2"\n' "$AFTER"
test_keys $'gg0jjjjj:delsheet! "Sheet2"\nkkkjjjjjj' "$AFTER"
# undo
test_keys $':movetosheet "Sheet2"\n=9\n:delsheet!\nu\x12u' "$AFTER3"
# repeat a search
test_keys $':movetosheet "Sheet2"\n/"hello"\n:delsheet!\nnNn' "$AFTER3"

rm -f ${NAME}_out.sc
assert_end ${NAME}
