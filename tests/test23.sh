#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# delsheet warns when formulas of other sheets use the sheet, and delsheet! deletes it anyway

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test23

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
    KEYS="$1"$':w! test23_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

# $1 number of cells $2 first one. Print the message
msg() {
    local s="s"
    if [ "$1" == 1 ]; then s=""; fi
    echo "Sheet is used by $1 cell$s of other sheets. First one: $2. Use '!' to force"
}

ALL='movetosheet "Sheet1"\nlet C0 = 3\nlet C2 = @if(C0>0,{"Data"}!A0,C0)+@sum({"Data"}!A0:{"Data"}!A1)\nlet D5 = C0*2\nmovetosheet "Data"\nlet A0 = 1\nlet B0 = @sum({"Data"}!A0:{"Data"}!A1)\nlet C0 = {"Alone"}!A0\nlet A1 = {"Data"}!A0+1\nmovetosheet "Sheet3"\nlet B7 = {"Data"}!A1\nmovetosheet "Alone"\nlet A0 = 4\nlet A1 = {"Alone"}!A0*2\nlet A2 = C0\nmovetosheet "Sheet1"'

### the sheet is used: nothing changes, and it says how many cells there are
test_output 'DELSHEET "Data"\nGETEXP C2' "$(msg 2 'C2')\n@if(C0>0,{\"Data\"}!A0,C0)+@sum({\"Data\"}!A0:{\"Data\"}!A1)"
# without name, it is the current one
test_output 'MOVETOSHEET "Data"\nDELSHEET\nGETNUM A1' "$(msg 2 'C2')\n2"
# only one. It is not in the first sheet
test_output 'DELSHEET "Alone"\nMOVETOSHEET "Alone"\nGETNUM A1' "$(msg 1 '{"Data"}!C0')\n8"
test_output 'DELSHEET "Sheet1"' "$(msg 1 '{"Alone"}!A2')"
test_saved 'DELSHEET "Data"' "$ALL"
# undo keeps working
test_output 'LET C0=9\nDELSHEET "Data"\nUNDO\nGETNUM C0' "$(msg 2 'C2')\n3"
# what was not deleted is not a change that has to be saved
test_output 'DELSHEET "Data"\nEXECUTE "load test23.sc"\nGETNUM C0' "$(msg 2 'C2')\n3"

### the sheet is not used: formulas of the same sheet are not taken into account
test_output 'DELSHEET "Sheet3"\nDELSHEET "Data"' "$(msg 1 'C2')"
test_output 'MOVETOSHEET "Sheet3"\nDELSHEET\nGETNUM A0' "4"
test_output 'DELSHEET "Sheet3"\nLET C2=1\nRECALC\nDELSHEET "Data"\nMOVETOSHEET "Data"\nDELSHEET "Alone"\nDELSHEET' "Cannot delete the only sheet of document"
# formulas that are only in undo or in what was yanked do not prevent it
test_output 'DELSHEET "Sheet3"\nYANKAREA {"Sheet1"}!C2:C2 "a"\nLET C2=1\nDELSHEET "Data"\nGETNUM C2\nUNDO\nGETEXP C2' "1\n@if(C0>0,@ref,C0)+@ref"

### delsheet!
FORCED='movetosheet "Sheet1"\nlet C0 = 3\nlet C2 = @if(C0>0,@ref,C0)+@ref\nlet D5 = C0*2\nmovetosheet "Sheet3"\nlet B7 = @ref\nmovetosheet "Alone"\nlet A0 = 4\nlet A1 = {"Alone"}!A0*2\nlet A2 = C0\nmovetosheet "Sheet1"'
test_saved 'DELSHEET! "Data"' "$FORCED"
test_output 'MOVETOSHEET "Data"\nDELSHEET!\nMOVETOSHEET "Sheet1"\nGETEXP C2' "@if(C0>0,@ref,C0)+@ref"
# what is already @ref does not count
test_output 'DELSHEET! "Data"\nNEWSHEET "Data"\nDELSHEET "Data"\nDELSHEET! "Sheet3"\nDELSHEET! "Alone"\nDELSHEET!' "Cannot delete the only sheet of document"
test_output 'DELSHEET! "Nothing"\nDELSHEET "Nothing"' "No sheet exists with that name\nNo sheet exists with that name"

### with the interface
test_keys $':delsheet "Data"\n' "$ALL"
test_keys $':delsheet! "Data"\n' "$FORCED"
test_keys $':delsheet "Data"\n:delsheet! "Data"\n' "$FORCED"

rm -f ${NAME}_out.sc
assert_end ${NAME}
