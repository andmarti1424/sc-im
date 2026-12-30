#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# text formulas that could return a number, FILL over errors and formulas, edit mode with an empty line, and resize when starting

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test46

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

# $1 file. $2 keys that are pressed before sc-im starts. $3 keys to send, separated by a space. each one is sent when nothing else is shown.
# $4 if set, commands that sc-im receives with a pipe. Print the content of ${NAME}_out.csv. python is used just to have a terminal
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

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet. python escapes can be used, and \x20 for a space
test_keys() {
    KEYS="$1"' :e!\x20csv\x20test46_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test46_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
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

### a formula returns a text or a number, but not one of them depending on a condition
MSG='formula not entered, as it could return a text or a number'
# it is rejected with any value of B0. what the cell had before remains
for f in '@if(B0>0,"si",5)' '@if(B0>5,"si",5)' '@if(B0>0,5,"si")' '@if(B0>0,"si",B0+1)' '@if(B0>0,C0,D0*2)' '"x"#@if(B0>0,"a",5)' \
         '@if(B0>0,"a",@if(B0>1,"b",3))' '@upper(@if(B0>0,"a",5))' '@substr(@if(B0>0,"abc",5),1,2)' 'B0>0 ? "si" : 5'; do
    test_output "RIGHTSTRING E0=$f\nGETSTRING E0\nRIGHTSTRING C0=$f\nGETSTRING C0" "E0: $MSG\nC0: $MSG\nno"
done
test_output 'RIGHTSTRING E0=C0#"!"\nRIGHTSTRING E0=@if(B0>0,"si",5)\nRECALC\nGETEXP E0\nGETSTRING E0' "E0: $MSG\nC0#\"!\"\nno!"
# undo after that
test_output 'RIGHTSTRING E0="a"\nRIGHTSTRING E0=@if(B0>0,"si",5)\nUNDO\nGETSTRING E0' "E0: $MSG"
# the same when loading a file, whatever the order of the cells is
test_file 'leftstring A0 = @if(B0>0,"si",5)\nlet B0 = 1'    'GETEXP A0\nGETNUM B0'  "A0: $MSG\n1"
test_file 'let B0 = 1\nleftstring A1 = @if(B0>0,"si",5)'    'GETEXP A1\nGETNUM B0'  "A1: $MSG\n1"
# a number
test_output 'RIGHTSTRING E0=B0+1'       "Illegal string expression\nThe formula is numeric, and not a text. Enter it with '='"
test_output 'RIGHTSTRING E0=@if(B0>0,5,6)' "Illegal string expression\nThe formula is numeric, and not a text. Enter it with '='"
# the ones that just return a text are accepted, also if they have numbers inside
for f in '@if(B0>0,"si","5")=si' '@if(B0>0,"si",C0)=si' '@if(B0>5,"si",C0)=no' '@if(B0>5,"a",@if(B0>0,"b","c"))=b' 'C0#@if(B0>0,"a","b")=noa' \
         '@substr("abc",B0,B0+1)=ab' '@fmt("%.0f",D0*2)=18' '@chr(D0+56)=A' '@coltoa(D0)=J' '@stindex(C0:C1,B0)=no' '@sval("C",B0-1)=no' \
         '@replace("abc","b","x")=axc' '@capital("ab")=Ab' '@if(@eqs(C0,"no"),"si",C0)=si'; do
    test_output "RIGHTSTRING E0=${f%=*}\nRECALC\nGETSTRING E0" "${f##*=}"
    test_file "rightstring A5 = ${f%=*}\nlet B0 = 1\nlet D0 = 9\nrightstring C0 = \"no\"" 'GETSTRING A5' "${f##*=}"
done
# numeric formulas do not change
test_output 'LET E0=@if(B0>0,1,"")\nRECALC\nGETNUM E0'              '1'

### FILL over a cell with an error
test_output 'LET E0="a"+1\nFILL E0:E1 5 1\nGETNUM E0:E1'    'Illegal numeric expression\n5\n6'
test_file 'let A0 = "a"+1\nlet B0 = @sum(A0:A1)'            'FILL A0:A1 5 1\nGETNUM A0:B1' 'Illegal numeric expression\n5\n11\n6'
test_file 'let A0 = "a"+1\nlet B0 = A0*2'                   'FILL A0:A0 5 1\nGETNUM A0:B0' 'Illegal numeric expression\n5\n10'
test_file 'let A0 = 1\nlet B0 = A0*2\nlet C0 = B0+1'          'FILL B0:B0 5 1\nUNDO\nREDO\nGETNUM B0:C0\nUNDO\nLET A0=4\nRECALC\nGETNUM B0:C0' '5\n6\n8\n9'
# FILL over formulas. they do not depend on other cells any more, so there is no circular reference
test_file 'let A0 = 1\nlet B0 = A0*2'                       'FILL B0:B0 7 1\nLET A0=B0+1\nRECALC\nGETNUM A0:B0' '8\n7'
test_file 'let A0 = 1\nlet B0 = @sum(A0:A3)'                'FILL B0:B1 7 1\nLET A1=B0+B1\nRECALC\nGETNUM A1' '15'

### edit mode with an empty line. D deletes all the line
for move in e E b B w W '\x24' l h 0 ''; do
    test_keys "e 0 D $move \x20 i 5 \n"         '5.00,1.00,no,9.00'
    test_keys "e 0 D $move A 7 \n"              '7.00,1.00,no,9.00'
    # there is nothing to replace or to delete
    test_keys "e 0 D $move r7 x X i 4 \n"       '4.00,1.00,no,9.00'
done
test_keys 'e 0 D dw de db d\x24 d0 i 5 \n'      '5.00,1.00,no,9.00'
# with content
test_keys 'e 0 r4 \n'                           '423.00,1.00,no,9.00'
test_keys 'e 0 l l l l r4 \n'                   '124.00,1.00,no,9.00'
test_keys 'e \x24 a 4 \n'                       '1234.00,1.00,no,9.00'
test_keys 'e \x24 b i 9 \n'                      '9123.00,1.00,no,9.00'
test_keys 'e \x24 B i 9 \n'                      '9123.00,1.00,no,9.00'
test_keys 'e \x24 db \n'                        '3.00,1.00,no,9.00'
test_keys 'e \x24 dF7 r4 \n'                     '124.00,1.00,no,9.00'
test_keys 'e 0 D R45\n \n'                      '45.00,1.00,no,9.00'

### the window is resized while sc-im starts
# print how many times it ended by a signal. python is used just to have a terminal
resize() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
bad = 0
for n in range(40):
    pid, fd = pty.fork()
    if pid == 0:
        os.environ["TERM"] = "xterm"
        os.execv("../src/sc-im", ["../src/sc-im", "--nodebug"] + sys.argv[1:])
    size, quit, end, start = 0, 0, time.time() + 20, time.time()
    while time.time() < end:
        if time.time() < start + 0.1: # the terminal is resized all the time
            size += 1
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24 + size % 2, 80 + size % 40, 0, 0))
            wait = 0.0002 * (n % 5)
        else: wait = 0.2
        if not select.select([fd], [], [], wait)[0]:
            if wait == 0.2: os.write(fd, b":q!\n")
            continue
        try: data = os.read(fd, 65536)
        except OSError: break
        if not data: break
    else: os.kill(pid, 9)
    if os.waitpid(pid, 0)[1] != 0: bad += 1
print(bad)' $1
}
assert 'resize ${NAME}.sc'                      '0'
assert 'resize'                                 '0'

rm -f ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
