#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# ranges of other sheets in formulas (issues 850 and 965)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test28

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
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if not sent and b"Sheet1" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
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
    KEYS="$1"$':w! test28_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

# $1 formula. $2 its value. $3 value after changing cells of Data. $4 how it is saved
test_formula() {
    for i in "$1" "${1/:/:{\"Data\"\}!}"; do
        test_output "LET D0=$i\nRECALC\nGETNUM D0\nGETEXP D0" "$2\n$4"
        # without RECALC
        test_output "LET D0=$i\nRECALC\nMOVETOSHEET \"Data\"\nFILL A1:B1 5 0\nMOVETOSHEET \"Sheet1\"\nGETNUM D0" "$3"
        test_output "LET D0=$i\nRECALC\nMOVETOSHEET \"Data\"\nGETNUM {\"Sheet1\"}!D0" "$2"
    done
}
test_formula '@sum({"Data"}!B0:B2)' 60 45 '@sum({"Data"}!B0:{"Data"}!B2)'
test_formula '@avg({"Data"}!B0:B2)' 20 15 '@avg({"Data"}!B0:{"Data"}!B2)'
test_formula '@max({"Data"}!A0:B1)' 20 10 '@max({"Data"}!A0:{"Data"}!B1)'
test_formula '@min({"Data"}!B0:B2)' 10 5 '@min({"Data"}!B0:{"Data"}!B2)'
test_formula '@prod({"Data"}!A0:A2)' 6 15 '@prod({"Data"}!A0:{"Data"}!A2)'
test_formula '@count({"Data"}!A0:B2)' 6 6 '@count({"Data"}!A0:{"Data"}!B2)'
test_formula '@vlookup({"Data"}!A0:B2,2,1)' 20 10 '@vlookup({"Data"}!A0:{"Data"}!B2,2,1)'
test_formula '@index({"Data"}!B0:B2,2)' 20 5 '@index({"Data"}!B0:{"Data"}!B2,2)'

### @rows and @cols do not depend on the value of any cell. they have to be evaluated when the file is loaded
for i in 'A0:C4' '{"Data"}!A0:C4'; do
    test_output "LET D0=@rows($i)\nLET D1=@cols($i)\nRECALC\nGETNUM D0:D1" "5\n3"
    rm -f ${NAME}_out.sc
    CMD="LET D0=@rows($i)\nLET D1=@cols($i)\nLET D2=D0*D1\nEXECUTE \"w! ${NAME}_out.sc\""
    assert 'output ${NAME}.sc "$CMD" > /dev/null; output ${NAME}_out.sc "GETNUM D0:D2"' "5\n3\n15"
    check_vallog
done

### a formula in the same position than the range, and with values in the same cells of its sheet
test_output 'LET A0=@sum({"Data"}!A0:A2)\nRECALC\nGETNUM A0\nGETEXP A0' '6\n@sum({"Data"}!A0:{"Data"}!A2)'

### save and load
SUM='@sum({"Data"}!B0:{"Data"}!B2)'
for i in '{"Data"}!B0:B2' '{"Data"}!B0:{"Data"}!B2'; do
    rm -f ${NAME}_out.sc
    CMD="LET D0=@sum($i)\nEXECUTE \"w! ${NAME}_out.sc\""
    assert 'output ${NAME}.sc "$CMD" > /dev/null; cells | grep D0' "let D0 = $SUM"
    check_vallog
    mv ${NAME}_out.sc ${NAME}_in.sc
    assert 'output ${NAME}_in.sc "RECALC\nGETNUM D0\nGETEXP D0"' "60\n$SUM"
    check_vallog
    rm ${NAME}_in.sc
done

### copy the formula to a third sheet. It does not have anything to do with the first one
COPY='LET D0=@sum({"Data"}!B0:B2)\nYANKAREA {"Sheet1"}!D0:D0 "a"\nMOVETOSHEET "Sheet3"\nGOTO A0\nPASTEYANKED {"Sheet3"} 0 "a"'
test_output "$COPY\nGETNUM A0\nGETEXP A0" "60\n$SUM"
test_output "$COPY\nDELSHEET \"Sheet1\"\nMOVETOSHEET \"Sheet3\"\nGETEXP A0\nGETNUM A0" "$SUM\n60"
test_output "$COPY\nMOVETOSHEET \"Sheet1\"\nDELSHEET! \"Data\"\nGETEXP D0" "@ref"
# relative references
test_output 'LET D0=@sum({"Data"}!A0:A2)\nYANKAREA {"Sheet1"}!D0:D0 "a"\nGOTO E0\nPASTEYANKED {"Sheet1"} 0 "c"\nGETNUM E0\nGETEXP E0' "60\n$SUM"

### undo
test_output 'LET D0=@sum({"Data"}!B0:B2)\nLET D0=1\nUNDO\nGETEXP D0\nRECALC\nGETNUM D0' "$SUM\n60"
test_output 'LET D0=@sum({"Data"}!B0:B2)\nMOVETOSHEET "Data"\nLET B0=1\nRECALC\nGETNUM {"Sheet1"}!D0\nUNDO\nRECALC\nGETNUM {"Sheet1"}!D0' "51\n60"

### rows and columns of the other sheet. $1 keys in Data. $2 expected formula. $3 its value
test_move() {
    for i in '{"Data"}!B0:B2' '{"Data"}!B0:{"Data"}!B2'; do
        KEYS="gg0lll=@sum($i)"$'\n:movetosheet "Data"\n'"$1"
        assert 'keys "$KEYS"$'"'"':w! test28_out.sc\n:q!\n'"'"' | grep "^let D0"' "let D0 = $2"
        assert 'output ${NAME}_out.sc "RECALC\nGETNUM {\"Sheet1\"}!D0"' "$3"
        check_vallog
        # and undo
        KEYS="gg0lll=@sum($i)"$'\n:movetosheet "Data"\n'"$1u"
        assert 'keys "$KEYS"$'"'"':w! test28_out.sc\n:q!\n'"'"' | grep "^let D0"' "let D0 = $SUM"
        check_vallog curses
    done
}
test_move 'gg0jir'  '@sum({"Data"}!B0:{"Data"}!B3)' 60
test_move 'gg0ir'   '@sum({"Data"}!B1:{"Data"}!B3)' 60
test_move 'gg0jdr'  '@sum({"Data"}!B0:{"Data"}!B1)' 40
test_move 'gg0ic'   '@sum({"Data"}!C0:{"Data"}!C2)' 60
test_move 'gg0dc'   '@sum({"Data"}!A0:{"Data"}!A2)' 60
test_move 'gg0ljsj' '@sum({"Data"}!B0:{"Data"}!B3)' 60

### rows and columns of the sheet where the formula is do not change the range
KEYS=$'gg0lll=@sum({"Data"}!B0:B2)\ngg0icjir'
assert 'keys "$KEYS"$'"'"':w! test28_out.sc\n:q!\n'"'"' | grep "@sum"' "let E0 = $SUM"

rm -f ${NAME}_out.sc
assert_end ${NAME}
