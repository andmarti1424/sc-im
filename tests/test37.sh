#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# cells emptied with "let A0 =" when others depend on them (issues 980, 981, 982), long lines with errors (issue 979),
# goto of a text that does not exist (issue 983), and formulas and texts of more than 1024 characters

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test37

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file' | sed 's/{"ONE"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys to send, separated by a space. each one is sent when nothing else is shown. Print the content of ${NAME}_out.csv. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 90
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if keys and b"ONE" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet. python escapes can be used, and \x20 for a space
test_keys() {
    KEYS="$1"' :e!\x20csv\x20test37_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 content of a file. $2 commands. $3 expected output
test_file() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

# $1 character. $2 times
rep() { printf "%.0s$1" $(seq 1 $2); }

# $1 from. $2 to. $3 separator. $4 prefix. for instance: 0 2 + E  ->  E0+E1+E2
join() { seq -f "${4}%g" -s "$3" $1 $2; }

### issues 980, 981, 982: empty a cell that others need
test_output 'LET A0=\nRECALC\nGETNUM A0:C0'                          '0\n1'
test_output 'LET A0=\nLET B0=5\nRECALC\nGETNUM A0:C0'                '5\n6'
test_output 'LET A0=\nLET B0=C5\nLET C5=8\nRECALC\nGETNUM B0:C0'     '8\n9'
# the dependency is still there
test_output 'LET A0=\nLET A0=4\nRECALC\nGETNUM A0:C0'                '4\n4\n5'
test_output 'LET A0=\nLET A0=4\nRECALC\nMOVETOSHEET "TWO"\nGETNUM A0' '40'
# a formula in the middle: it does not depend anymore on D0, and B1 still depends on it
test_output 'LET A1=\nLET D0=7\nRECALC\nGETNUM A1:B1\nLET A1=6\nRECALC\nGETNUM B1' '0\n12'
test_output 'LET A1=\nLET D0=B1+1\nLET A1=2\nRECALC\nGETNUM D0'      '5'
# the last one of a chain, one with no dependents, the same one twice, and one that is empty
test_output 'LET C0=\nLET A0=3\nRECALC\nGETNUM B0:C0'                '3'
test_output 'LET A0=\nLET A0=\nLET H9=\nLET B0=\nLET B0=A0+1\nRECALC\nGETNUM B0:C0' '1\n2'
# undo and redo
test_output 'LET A0=\nUNDO\nRECALC\nGETNUM A0:C0\nREDO\nRECALC\nGETNUM B0:C0\nUNDO\nLET A0=2\nRECALC\nGETNUM B0:C0' '1\n1\n2\n0\n1\n2\n3'
test_output 'LET A1=\nUNDO\nLET D0=4\nRECALC\nGETNUM A1:B1'          '4\n8'
# when loading a file
test_file 'let A0 = 1\nlet B0 = A0\nlet A0 =\nlet B0 = 5' 'GETNUM B0' '5'
test_file 'let B0 = A0+C0\nlet A0 = 2\nlet A0 =\nlet D0 = B0\nlet E0 = D0+1' 'GETNUM D0:E0' '0\n1'
test_file 'let A4 = @avg(A1:B2)\nlet A4 = @avg(A1:A3)\nlet A2 =\nlet A4 = 7' 'GETNUM A4' '7'
test_file 'let A4 = @sum(A1:A3)\nlet A2 =\nlet A1 = 10\nlet A2 = A1\nlet A3 = A2+A1' 'GETNUM A4' '40'
test_file 'let A4 = @sum(A1:A3)\nlet A2 = r\nlet A1 = 10' 'GETNUM A4' 'syntax error: let A2 = r\n10'

### issue 979: errors in long lines
LONG=$(rep x 1500)
test_file "let A0 = 1\n@$LONG\nlet A1 = 2" 'GETNUM A0:A1' "syntax error: @$LONG\n1\n2"
test_file "let A0 = 1\n@$LONG$LONG$LONG\nlet A1 = 2" 'GETNUM A0:A1' "syntax error: @$LONG$LONG$LONG\n1\n2"

### issue 983: goto
test_file 'goto "nothing"\nlet A0 = 1' 'GETNUM A0' 'String not found\n1'
test_file 'let A0 = 1\nleftstring B3 = "here"\ngoto "here"\nlet A1 = 2' 'GETNUM A0:A1' '1\n2'
# a wrong line does not affect the next one
for bad in 'goto #A2' 'goto' 'let A0 = @sum(' 'let A0 = 1.2.'; do
    test_file "$bad\nlet A1 = 5\nleftstring A2 = \"x\"\nlet A3 = @sum(A1:A1)" 'GETNUM A1\nGETSTRING A2\nGETNUM A3' "syntax error: $bad\n5\nx\n5"
done

### formulas that are longer than 1024 characters once written. $1 cells to load. $2 commands to run once loaded. $3 expected output
# the file is saved, loaded again, and saved again: both files have to be the same
test_long() {
    echo -e "$1" > ${NAME}_in.sc
    rm -f ${NAME}_1.sc ${NAME}_2.sc
    CMD='EXECUTE "w! test37_1.sc"'
    assert 'output ${NAME}_in.sc "$CMD"' 'File "test37_1.sc" written'
    check_vallog
    CMD="$2"
    assert 'output ${NAME}_1.sc "$CMD"' "$3"
    check_vallog
    CMD='EXECUTE "w! test37_2.sc"'
    assert 'output ${NAME}_1.sc "$CMD"' 'File "test37_2.sc" written'
    check_vallog
    assert 'cmp ${NAME}_1.sc ${NAME}_2.sc' ''
    assert_raises '[ $(wc -L < ${NAME}_1.sc) -gt 1024 ]'
    rm -f ${NAME}_in.sc ${NAME}_1.sc ${NAME}_2.sc
}

CELLS=$(for i in $(seq 0 299); do echo "let E$i = $i\nleftstring F$i = \"t$i\""; done | tr '\n' '#' | sed 's/#/\\n/g')
Q='{"Sheet1"}!E'
test_long "${CELLS}let A0 = $(join 0 99 + E)"  'GETNUM A0\nGETEXP A0' "4950\n$(join 0 99 + "$Q")"
test_long "${CELLS}let A0 = $(join 0 249 + E)" 'GETNUM A0\nLET E0=1000\nRECALC\nGETNUM A0' '31125\n32125'
test_long "${CELLS}let A0 = @max($(join 0 199 , E))+@if(E1=1,@sum(E0:E9),0)" 'GETNUM A0' '244'
test_long "${CELLS}leftstring A0 = $(join 0 149 '#' F)" 'GETSTRING A0' "$(join 0 149 '' t)"
# all the numbers and texts of the formula are kept
test_long "let A0 = $(join 1 400 + '')" 'GETNUM A0' '80200'
test_long "leftstring A0 = \"$LONG\"#\"$LONG\"" 'GETSTRING A0' "$LONG$LONG"
# texts
test_long "leftstring A0 = \"$LONG$LONG\"\nlabel A1 = \"$LONG\"\nlet A2 = 1" 'GETSTRING A0:A1\nGETNUM A2' "$LONG$LONG\n$LONG\n1"
# functions over long texts
test_long "leftstring A0 = \"$LONG$LONG\"\nlet A1 = @slen(A0)\nleftstring A2 = @substr(A0,1499,1501)#\"y\"\nleftstring A3 = @upper(A0)" 'GETNUM A1\nGETSTRING A2:A3' "3000\nxxxy\n$(rep X 3000)"
# copy, undo, redo
test_long "${CELLS}let A0 = $(join 0 99 + E)" 'YANKAREA {"Sheet1"}!A0:A0 "a"\nGOTO B1\nPASTEYANKED {"Sheet1"} 0 "a"\nLET A0=2\nUNDO\nREDO\nUNDO\nRECALC\nGETNUM A0\nGETNUM B1' '4950\n4950'
# export the values
echo -e "leftstring A0 = \"$LONG\"\nlet B0 = 1" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "EXECUTE \"e! csv test37_out.csv\""; cat ${NAME}_out.csv' "File \"test37_out.csv\" written\n$LONG,1.00"
check_vallog
rm -f ${NAME}_in.sc ${NAME}_out.csv

### with the keyboard
test_keys() {
    KEYS="$2"' :e!\x20csv\x20test37_out.csv\n :q!\n'
    FILE=$1
    assert 'keys $FILE "$KEYS"' "$3"
    check_vallog curses
}
test_keys ${NAME}.sc '=\n l =7\n'         ',7.00,8.00,3.00\n3.00,6.00\ntext'
test_keys ${NAME}.sc '=\n'                ',0.00,1.00,3.00\n3.00,6.00\ntext'
test_keys ${NAME}.sc '=\n l x'            ',,1.00,3.00\n3.00,6.00\ntext'
test_keys ${NAME}.sc '=\n =4\n'           '4.00,4.00,5.00,3.00\n3.00,6.00\ntext'
test_keys ${NAME}.sc '=\n u'              '1.00,1.00,2.00,3.00\n3.00,6.00\ntext'
test_keys ${NAME}.sc 'j =\n k $ =9\n'     '1.00,1.00,2.00,9.00\n,0.00\ntext'

# the cursor is over the long content. it can not be edited, so it is not modified: Enter goes down
echo -e "newsheet \"ONE\"\nmovetosheet \"ONE\"\nlet A0 = $(join 1 400 + '')\nleftstring A1 = \"$LONG\"\ngoto A0" > ${NAME}_in.sc
test_keys ${NAME}_in.sc 'j k e \x1b E'    "80200.00\n$LONG"
# fit the width of the column (ctrl j)
test_keys ${NAME}_in.sc 'j \n k \n'      "80200.00\n$LONG"
test_keys ${NAME}_in.sc 'j E \x1b k'      "80200.00\n$LONG"

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
