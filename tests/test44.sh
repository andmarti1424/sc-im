#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# evaluation of a range and of the cells that depend on it, each one just once, after FILL, FCOPY, + and -

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test44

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
out, limit = b"", time.time() + 12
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
    KEYS="$1"' :e!\x20csv\x20test44_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test44_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# $1 awk program that writes a file. $2 commands. $3 expected output. everything has to end in less than 20 seconds
test_big() {
    awk "BEGIN { $1 }" > ${NAME}_in.sc
    echo -e "$2" > ${NAME}_cmds
    assert 'timeout -s KILL 20 ../src/sc-im ${NAME}_in.sc --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v "^$\|Interp"' "$3"
    rm ${NAME}_in.sc
}

### FILL. the ones that depend on the range are updated, also the ones of other sheet
ALL='GETNUM A0:A3\nGETNUM B0\nGETNUM C0:C2\nMOVETOSHEET "TWO"\nGETNUM A0:A1'
test_output 'GETNUM C0:C2\nMOVETOSHEET "TWO"\nGETNUM A0:A1'     '10\n30\n4\n10\n20'
test_output "FILL A0:A3 10 1\n$ALL"                             '10\n11\n12\n13\n20\n46\n138\n20\n46\n92'
test_output "FILL A1:A1 10 1\n$ALL"                             '1\n10\n3\n4\n2\n18\n54\n10\n18\n36'
test_output "FILL A0:A3 10 1\nFILL A0:A3 1 1\n$ALL"             '1\n2\n3\n4\n2\n10\n30\n4\n10\n20'
# undo and redo
test_output "FILL A0:A3 10 1\nUNDO\n$ALL"                       '1\n2\n3\n4\n2\n10\n30\n4\n10\n20'
test_output "FILL A0:A3 10 1\nUNDO\nREDO\n$ALL"                 '10\n11\n12\n13\n20\n46\n138\n20\n46\n92'
# formulas of the range that are replaced do not depend on others any more
test_output 'FILL B0:B1 7 1\nLET A0=100\nRECALC\nGETNUM B0:B1'  '7\n8'
# cells that depend on others that are below, and on more than one path
test_output 'LET D0=D1+D2\nLET D1=D2+1\nLET D2=A0\nFILL A0:A0 5 1\nGETNUM D0:D2' '11\n6\n5'

### FCOPY. the formulas that were copied were never evaluated again
test_output 'FCOPY\nGETNUM B0:B2'                               '2\n4\n6'
test_output 'FCOPY\nLET A1=50\nRECALC\nGETNUM B0:B2'            '2\n100\n6'
test_output 'FCOPY\nFILL A0:A2 10 10\nGETNUM B0:B2\nGETNUM C2'  '20\n40\n60\n60'
test_output 'FCOPY\nUNDO\nFILL A0:A2 10 10\nGETNUM B0:B2'       '20\n0\n0'
test_output 'FCOPY\nUNDO\nREDO\nFILL A0:A2 10 10\nGETNUM B0:B2' '20\n40\n60'
# the same when the cells did not exist, and nothing else refers to them
echo -e 'let A0 = 1\nlet A1 = 2\nlet A2 = 3\nlet A3 = 4\nlet B0 = A0*2\ngoto B0' > ${NAME}_in.sc
for change in 'LET A1=50\nRECALC' 'FILL A1:A1 50 1' 'FILL A2:A2 3 1\nFILL A1:A1 50 1' 'UNDO\nREDO\nFILL A1:A1 50 1'; do
    CMD="FCOPY\n$change\nGETNUM B0:B2\nGETEXP B2"
    assert 'output ${NAME}_in.sc "$CMD"' '2\n100\n6\nA2*2'
    check_vallog
done
rm ${NAME}_in.sc
# what they depended on before is forgotten
test_output 'LET B1=D5\nFCOPY\nFILL D5:D5 9 1\nGETNUM B1\nFILL A1:A1 8 1\nGETNUM B1' '4\n16'
# ranges, and formulas with text
test_output 'LET B0=@sum(A0:A1)\nFCOPY\nFILL A2:A2 30 1\nGETNUM B0:B2' '3\n32\n34'
test_output 'RIGHTSTRING B0="x"#@fmt("%.0f",A0)\nFCOPY\nFILL A1:A1 30 1\nGETSTRING B1' 'x30'

### rows and columns deleted. the range gets smaller, and what takes the place of the deleted one is not part of it
for DEL in 'DELETEROW 3' 'DELETEROW 1'; do
    echo -e 'let A0 = 1\nlet A1 = 2\nlet A2 = 3\nlet A3 = 4\nlet A4 = 5\nlet B0 = @sum(A0:A3)' > ${NAME}_in.sc
    CMD="$DEL\nGETEXP B0\nFILL A3:A3 100 1\nGETNUM B0\nFILL A2:A2 200 1\nGETNUM B0"
    case $DEL in
        *3) assert 'output ${NAME}_in.sc "$CMD"' '@sum(A0:A2)\n6\n203' ;;
        *1) assert 'output ${NAME}_in.sc "$CMD"' '@sum(A0:A2)\n8\n204' ;;
    esac
    check_vallog
done
echo -e 'let A0 = 1\nlet B0 = 2\nlet C0 = 3\nlet D0 = 4\nlet A1 = @sum(A0:C0)' > ${NAME}_in.sc
CMD='DELETECOL C\nGETEXP A1\nFILL C0:C0 100 1\nGETNUM A1\nFILL B0:B0 200 1\nGETNUM A1'
assert 'output ${NAME}_in.sc "$CMD"' '@sum(A0:B0)\n3\n201'
check_vallog
rm ${NAME}_in.sc
# some cells of the range do not exist yet
for DEL in 'DELETECOL C' 'DELETEROW 0'; do
    echo -e 'let A3 = 1\nlet B3 = @sum(C1:F4)\nlet C1 = 3\nlet D1 = 4\nlet A1 = @sum(C0:G0)' > ${NAME}_in.sc
    case $DEL in
        *C) assert "output ${NAME}_in.sc '$DEL\nGETEXP B3\nFILL C1:E4 1 0\nGETNUM B3'" '@sum(C1:E4)\n12' ;;
        *0) assert "output ${NAME}_in.sc '$DEL\nGETEXP B2\nFILL C0:F3 1 0\nGETNUM B2'" '@sum(C0:F3)\n16' ;;
    esac
    check_vallog
    rm ${NAME}_in.sc
done
# the same with keys, and with rows added inside the range
test_keys 'gg0 j j j dr =50\n'                                  '1.00,2.00,6.00\n2.00,0.00,18.00\n3.00,0.00,3.00\n50.00'
test_keys 'gg0 j ir =50\n'                                      '1.00,2.00,60.00\n50.00\n2.00,0.00,180.00\n3.00,0.00,50.00\n4.00,0.00'
test_keys 'gg0 j ir =50\n u u j =50\n'                          '1.00,2.00,57.00\n2.00,0.00,171.00\n50.00,0.00,50.00\n4.00,0.00'

### ranges with a limit that is calculated
LIM='LET E0=1\nLET D0=@sum(A0:@getent(E0,0))\nRECALC\nGETNUM D0'
test_output "$LIM\nLET E0=2\nRECALC\nGETNUM D0"                 '3\n6'
# A3 is part of the range just after changing the limit
test_output "$LIM\nLET E0=3\nRECALC\nFILL A3:A3 40 1\nGETNUM D0" '3\n46'

### with the interface
S='10.00,20.00,46.00\n11.00,0.00,138.00\n12.00,0.00,20.00\n13.00,0.00'
test_keys 'gg0 ma j j j mb Rab 9 +'                                     "$S"
test_keys 'gg0 ma j j j mb Rab 9 + 9 -'                       '1.00,2.00,10.00\n2.00,0.00,30.00\n3.00,0.00,4.00\n4.00,0.00'
test_keys 'gg0 ma j j j mb Rab 9 + u'                                   '1.00,2.00,10.00\n2.00,0.00,30.00\n3.00,0.00,4.00\n4.00,0.00'
test_keys 'gg0 ma j j j mb Rab 9 + u \x12'                              "$S"
test_keys ':fcopy\n h j =50\n'                                  '1.00,2.00,58.00\n50.00,100.00,174.00\n3.00,6.00,100.00\n4.00,0.00'
# all the actions of fcopy, and a change after each one
test_keys 'v j j j :fcopy\x20c\n gg0 j =50\n'                   '1.00,2.00,58.00\n50.00,100.00,174.00\n3.00,6.00,100.00\n4.00,8.00'
test_keys 'l l l =A0+1\n k j k v l l :fcopy\x20r\n gg0 =50\n' \
    '50.00,100.00,59.00,,51.00,101.00,60.00\n2.00,0.00,177.00\n3.00,0.00,100.00\n4.00,0.00'
test_keys 'l l l =A0+1\n k j k v l j :fcopy\x20cells\n gg0 j =50\n' \
    '1.00,2.00,58.00,,2.00,3.00\n50.00,0.00,174.00,,51.00,1.00\n3.00,0.00,50.00\n4.00,0.00'

### big ranges
N=6000
BIG="for (i = 0; i < $N; i++) printf \"let A%d = 1\n\", i; printf \"let B0 = @sum(A0:A%d)\nlet C0 = B0*2\n\", $N-1"
test_big "$BIG" "FILL A0:A$((N-1)) 1 1\nGETNUM B0:C0"           "$((N*(N+1)/2))\n$((N*(N+1)))"
# the range is not checked cell by cell each time the formula is evaluated
test_big "$BIG" "$(for i in $(seq 1500); do echo -n "FILL A5:A5 $i 1\n"; done)GETNUM B0:C0" "$((N+1499))\n$((2*N+2998))"

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
