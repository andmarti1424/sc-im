#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# @stindex over other sheet (issue 968), and dependencies of string formulas: @stindex, @substr, @slen, @index, lookups

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test34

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

# $1 file $2 commands. Print the output, without the name of the sheet ONE in the formulas
output() {
    echo -e "$2" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: ' | sed 's/{"ONE"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys to send. Print the cell F1 as it is seen, at the end. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.csv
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
        if not sent and b"ONE" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && sed -n 2p ${NAME}_out.csv | cut -d, -f6
    rm -f ${NAME}_out.csv
}

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# the file ${NAME}.sc, adding $1 (cells) before the content of the sheets. so the formulas are loaded before the cells they need
file_before() {
    { sed -n '1,2p' ${NAME}.sc; echo 'movetosheet "ONE"'; echo -e "$1"; sed -n '3,$p' ${NAME}.sc; echo "goto ${2:-A0}"; } > ${NAME}_in.sc
}

# $1 cells to load. $2 commands. $3 expected output
test_load() {
    file_before "$1"
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

# $1 cells to load. $2 cell where the cursor is. $3 keys. $4 expected content of F1. No recalc is done
test_keys() {
    file_before "$1" $2
    KEYS="$3"$':int movetosheet "ONE"\n:e! csv test34_out.csv\n:q!\n'
    assert 'keys ${NAME}_in.sc "$KEYS"' "$4"
    check_vallog curses
    rm ${NAME}_in.sc
}

# formula of the issue
ISSUE='@stindex({"TWO"}!$C$1:{"TWO"}!$C$4,@vlookup({"TWO"}!$B$1:{"TWO"}!$B$4,{"ONE"}!H1+1,-1))'
T2='{"TWO"}!'

### @stindex: sheet of the range
test_output "LEFTSTRING F1=$ISSUE\nRECALC\nGETSTRING F1" 'two-c3'
test_output "LEFTSTRING F1=$ISSUE\nLET H1=10\nRECALC\nGETSTRING F1" 'two-c1'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,3)\nRECALC\nGETSTRING F1" 'two-c3'
test_output "LEFTSTRING F1=@stindex(3,${T2}C1:C4)\nRECALC\nGETSTRING F1" 'two-c3'
test_output "LEFTSTRING F1=@stindex(C1:C4,3)\nRECALC\nGETSTRING F1" 'one-c3'
test_output "LEFTSTRING F1=@stindex(${T2}A3:C3,3)\nRECALC\nGETSTRING F1" 'two-c3'
# the formula is in other sheet
test_output "MOVETOSHEET \"TWO\"\nLEFTSTRING F1=@stindex({\"ONE\"}!C1:C4,A2)\nRECALC\nGETSTRING F1" 'one-c2'
# the index belongs to the sheet of the formula, and not to the one of the range
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,H2)\nRECALC\nGETSTRING F1" 'two-c2'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,@getent(2,7))\nLET F2=@index(${T2}B1:B4,@getent(2,7))\nRECALC\nGETSTRING F1\nGETNUM F2" 'two-c2\n20'

### @stindex: ways of giving the index
test_output "LEFTSTRING F1=@stindex(${T2}B1:C4,2,2)\nRECALC\nGETSTRING F1" 'two-c2'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,2,1)\nRECALC\nGETSTRING F1" 'two-c2'
test_output "LEFTSTRING F1=@stindex(${T2}A3:C3,1,3)\nRECALC\nGETSTRING F1" 'two-c3'
# same message as @index, shown once. it was a segfault
test_output "LEFTSTRING F1=@stindex(B1:C4,2)\nGETEXP F1" "Improper indexing operation\n@stindex(B1:C4,2)"
# out of range, or a cell with no text
test_output "LEFTSTRING F1=@stindex(C1:C4,9)#\"x\"\nLEFTSTRING F2=@stindex(C1:C4,0)#\"x\"\nLEFTSTRING F3=@stindex(D1:D4,2)#\"x\"\nRECALC\nGETSTRING F1\nGETSTRING F2\nGETSTRING F3" 'x\nx\nx'
# circular. it is shown when it is entered, and in the recalc
test_output 'LEFTSTRING C2=@stindex(C1:C4,1)\nRECALC\nGETSTRING C1\nGETEXP C2' "$(printf 'Circular reference in seval (cell C2)\\n%.0s' 1 2)one-c1\n@stindex(C1:C4,1)"
# same position but in other sheet is not
test_output "LEFTSTRING C2=@stindex(${T2}C1:C4,2)\nRECALC\nGETSTRING C2" 'two-c2'

### @stindex: changes in the cells it needs
test_output "LEFTSTRING F1=@stindex(C1:C4,2)\nRECALC\nLEFTSTRING C2=\"new\"\nRECALC\nGETSTRING F1\nUNDO\nRECALC\nGETSTRING F1\nREDO\nRECALC\nGETSTRING F1" 'new\none-c2\nnew'
test_output "LEFTSTRING F1=@stindex(C1:C4,H2)\nRECALC\nLET H2=4\nRECALC\nGETSTRING F1" 'one-c4'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,3)\nRECALC\nUNDO\nREDO\nRECALC\nGETSTRING F1\nGETEXP F1" 'two-c3\n@stindex({"TWO"}!C1:{"TWO"}!C4,3)'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,3)\nLET G1=@slen(F1)\nRECALC\nGETNUM G1" '6'
test_output "LEFTSTRING F1=@stindex(${T2}C1:C4,3)\nRECALC\nDELSHEET! \"TWO\"\nRECALC\nGETEXP F1" '@ref'

### the formulas are loaded before the cells they need
test_load "leftstring F1 = $ISSUE" 'GETSTRING F1' 'two-c3'
test_load 'leftstring F1 = C3' 'GETSTRING F1' 'one-c3'
test_load 'leftstring F1 = @upper(C3)' 'GETSTRING F1' 'ONE-C3'
test_load 'leftstring F1 = @lower({"TWO"}!C3)#@capital(C2)' 'GETSTRING F1' 'two-c3One-C2'
test_load 'let F1 = @slen(C3)' 'GETNUM F1' '6'
test_load 'let F1 = @ston(C5)\nleftstring G1 = @substr(C3,5,6)\nleftstring C5 = "12"' 'GETNUM F1\nGETSTRING G1' '12\nc3'
test_load 'let F1 = @eqs(C3,"one-c3")' 'GETNUM F1' '1'
# a cell with no text at the beginning
test_output 'LEFTSTRING F1=D9\nLEFTSTRING F2=@upper(F1)\nLET F3=@slen(F2)\nLEFTSTRING D9="abc"\nRECALC\nGETSTRING F1:F2\nGETNUM F3' 'abc\nABC\n3'
test_output "LEFTSTRING F1=${T2}D9\nMOVETOSHEET \"TWO\"\nLEFTSTRING D9=\"abc\"\nRECALC\nMOVETOSHEET \"ONE\"\nGETSTRING F1" 'abc'
test_output 'LEFTSTRING F1=D9\nLEFTSTRING D9="abc"\nUNDO\nRECALC\nGETSTRING F1\nREDO\nRECALC\nGETSTRING F1' 'abc'
# a chain, in reverse order
test_load 'leftstring F1 = F2#"1"\nleftstring F2 = F3#"2"\nleftstring F3 = F4#"3"\nleftstring F4 = C4' 'GETSTRING F1' 'one-c4321'

### @substr
SUB='@substr({"ONE"}!D9,@slen({"ONE"}!D9)-7,@slen({"ONE"}!D9))'
D9='leftstring D9 = "file-20260101"'
test_load "leftstring F1 = $SUB\n$D9" 'GETSTRING F1\nLEFTSTRING D9="longer-name-19991231"\nRECALC\nGETSTRING F1' '20260101\n19991231'
test_load "$D9\nleftstring F1 = $SUB" 'GETSTRING F1' '20260101'
test_output "LEFTSTRING F1=$SUB\nLEFTSTRING D9=\"file-20260101\"\nRECALC\nGETSTRING F1" '20260101'
test_output 'LEFTSTRING F1=@substr(C3,H5,H6)\nLET H5=1\nLET H6=3\nRECALC\nGETSTRING F1\nLET H5=5\nLET H6=6\nRECALC\nGETSTRING F1' 'one\nc3'
# the limits depend on other cell than the text
test_load 'leftstring F1 = @substr(C3,1,H9)\nlet H9 = H8+1\nlet H8 = 2' 'GETSTRING F1' 'one'

### without a recalc, with the keyboard
test_keys "leftstring F1 = $SUB\n$D9"                   D9 $'\\longer-name-19991231\n' '19991231'
test_keys "leftstring F1 = $SUB"                        D9 $'\\longer-name-19991231\n' '19991231'
test_keys "leftstring F1 = $SUB\n$D9"                   D9 $'x' ''
test_keys "leftstring F1 = $SUB\n$D9"                   D9 $'xu' '20260101'
test_keys 'leftstring F1 = @substr(C3,1,H2)'            H2 $'=3\n' 'one'
test_keys 'leftstring F1 = @substr(C3,H2,6)'            H2 $'=5\n' 'c3'
test_keys 'leftstring F1 = @substr(C3,1,@slen(D9))'     D9 $'\\abc\n' 'one'
test_keys "leftstring F1 = $ISSUE"                      H1 $'=20\n' 'two-c2'
test_keys "leftstring F1 = $ISSUE"                      H1 $':int movetosheet "TWO"\n:int goto C3\n\\new\n' 'new'
test_keys 'leftstring F1 = @stindex(C1:C4,H2)'          H2 $'=4\n' 'one-c4'
test_keys 'leftstring F1 = @stindex(B1:C4,H2,2)'        H2 $'=4\n' 'one-c4'
test_keys 'leftstring F1 = @stindex(C1:C4,2)'           C2 $'\\new\n' 'new'
test_keys 'leftstring F1 = C3'                          C3 $'\\new\n' 'new'
test_keys 'let F1 = @slen(C3)'                          C3 $'\\new\n' '3.00'
test_keys 'let F1 = @index({"TWO"}!B1:B4,H2)'           H2 $'=4\n' '40.00'
test_keys 'let F1 = @index({"TWO"}!A1:B4,H2,2)'         H2 $'=4\n' '40.00'
test_keys 'let F1 = @vlookup({"TWO"}!B1:B4,H1,-1)'      H1 $'=20\n' '2.00'
test_keys 'let F1 = @vlookup(C1:C4,D9,-1)'              D9 $'\\one-c2\n' '200.00'
test_keys 'let F1 = @hlookup({"TWO"}!A1:C1,H2,2)'       H2 $'=10\n' '30.00'
test_keys 'let F1 = @lookup(B1:C4,H1)'                  H1 $'=20\n' '0.00'

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
