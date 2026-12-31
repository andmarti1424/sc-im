#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# formulas that have an error when they are entered: they remain in the cell, as in Excel, and get a value once the error is gone. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test67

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file' | sed 's/{"ONE"}!//g; s/{"Sheet1"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys sent before sc-im starts. $3 keys to send, separated by a space. Print the content of ${NAME}_out.csv
keys() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    time.sleep(0.5)
    if sys.argv[3]:
        r, w = os.pipe()
        os.write(w, sys.argv[3].encode().decode("unicode_escape").encode())
        os.close(w)
        os.dup2(r, 0)
    os.execvp(sys.argv[4], sys.argv[4:])
os.write(fd, sys.argv[1].encode())
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[2].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.3)[0]:
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}


test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    KEYS="$1"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# A0 is 6, A1 is 8, B0 is empty, B1 is 0, C0 is A0*2, D0 is C0+1. In the sheet Two, A0 is 0
### the formula remains, and the cell shows the error. $1 formula
for f in 'A0/B0' 'A0/B1' '1/0' '@sqrt(0-A0)' '@ln(B0)' '1/B0+A0' '@sum(A0:A1)/B0' '@if(B0=0,A0/B0,3)'; do
    test_output "LET E0=$f\nGETEXP E0\nGETNUM E0"           "$f\nERROR"
done
# the same if the cell had a number, a formula or a text
test_output 'LET A1=A0/B0\nGETEXP A1\nGETNUM A1'            'A0/B0\nERROR'
test_output 'LET C0=A0/B0\nGETEXP C0\nGETNUM C0:D0'         'A0/B0\nERROR\nERROR'

### it gets a value when the cells that it needs change
test_output 'LET E0=A0/B0\nLET B0=2\nGETNUM E0'             '3'
test_output 'LET E0=A0/B1\nLET B1=3\nGETNUM E0'             '2'
test_output 'LET E0=A0/B0\nLET B0=2\nLET B0=0\nGETNUM E0\nLET B0=3\nGETNUM E0'   'ERROR\n2'
test_output 'LET E0=@sqrt(A0-10)\nLET A0=19\nGETNUM E0'     '3'
test_output 'LET E0=@if(B0=0,A0/B0,3)\nLET B0=4\nGETNUM E0' '3'
test_output 'LET C0=A0/B0\nLET B0=2\nGETNUM C0:D0'          '3\n4'
test_output 'LET E0=A0/{"Two"}!A0\nMOVETOSHEET "Two"\nLET A0=3\nMOVETOSHEET "ONE"\nGETNUM E0'  '2'
# a formula that uses a cell with an error
test_output 'LET E0=A0/B0\nLET E1=E0+1\nGETEXP E1\nGETNUM E1\nLET B0=2\nGETNUM E0:E1'  'E0+1\nERROR\n3\n4'
test_output 'LET E0=A0/B0\nLET E1=@sum(E0:E0)\nLET B0=2\nGETNUM E1'  '3'
# without autocalc, with RECALC
test_output 'SET noautocalc\nLET E0=A0/B0\nGETEXP E0\nLET B0=2\nRECALC\nGETNUM E0'  'A0/B0\n3'
# other value in the cell
test_output 'LET E0=A0/B0\nLET E0=5\nLET B0=2\nGETNUM E0'   '5'
test_output 'LET E0=A0/B0\nLET E0=A0+1\nLET B0=2\nGETNUM E0' '7'

# a circular reference is still found if one of the formulas has other error. $1 commands
for f in 'LET E0=B0/B1\nLET B0=E0' 'LET E0=B0/B1\nLET B0=@sum(E0:E1)' 'LET E0=B0/B1\nLET E1=E0+1\nLET B0=E1' 'LET E0=E0/B1'; do
    CMD="$f\nGETNUM A1"
    assert "output ${NAME}.sc \"\$CMD\" | sed 's/ (cell.*//' | uniq"  'Circular reference in eval\n8'
    check_vallog
done

### undo
test_output 'LET C0=A0/B0\nUNDO\nGETEXP C0\nGETNUM C0:D0\nREDO\nGETEXP C0\nGETNUM C0:D0'  'A0*2\n12\n13\nA0/B0\nERROR\nERROR'
test_output 'LET A1=A0/B0\nUNDO\nGETNUM A1\nREDO\nGETEXP A1\nLET B0=2\nGETNUM A1'  '8\nA0/B0\n3'
test_output 'LET E0=A0/B0\nLET B0=2\nUNDO\nGETNUM E0\nREDO\nGETNUM E0'  'ERROR\n3'
test_output 'LET C0=A0/B0\nUNDO\nLET A0=7\nGETNUM C0'       '14'

### it is saved in the file
F="${NAME}_out.sc"
CMD='LET E0=A0/B0\nLET E1=1/0\nEXECUTE "w! '$F'"'
assert 'output ${NAME}.sc "$CMD"; grep "^let E" $F | sed "s,{\"ONE\"}!,,g"' "File \"$F\" written\nlet E0 = A0/B0\nlet E1 = 1/0"
check_vallog
assert "output $F 'GETNUM E0:E1\nLET B0=2\nGETNUM E0:E1'"   'ERROR\nERROR\n3\nERROR'
check_vallog
rm -f $F

### with the keyboard
test_keys 'l =A0/B0\n'                                      '6.00,ERROR,12.00,13.00\n8.00,0.00' 
test_keys 'l l l l =A0/B1\n h h h j =2\n'                   '6.00,,12.00,13.00,3.00\n8.00,2.00'
# copy it: in E1 it is A1/B1, and in E2 it is A2/B2
test_keys 'l l l l =A0/B0\n yy j Pc h h h =4\n'              '6.00,,12.00,13.00,ERROR\n8.00,4.00,,,2.00'
# edit it
test_keys 'l l l l =A0/B0\n e \n h h h =2\n'                '6.00,2.00,12.00,13.00,3.00\n8.00,0.00'

rm -f ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
