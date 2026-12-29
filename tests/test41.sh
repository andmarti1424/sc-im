#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# search of the cells in the dependency graph: big files are loaded fast (issue 998), and the cells that depend on
# others are updated after adding, removing and moving cells

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test41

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
    KEYS="$1"' :e!\x20csv\x20test41_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 file. $2 keys. $3 expected content of the sheet
test_keys() {
    FILE=$1
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$2"' gg :e!\x20csv\x20test41_out.csv\n :q!\n'
    assert 'keys $FILE "" "$KEYS" ""' "$3"
    check_vallog curses
}

# $1 awk program that writes a file. $2 commands. $3 expected output. it has to be loaded in less than 15 seconds
test_big() {
    awk "BEGIN { $1 }" > ${NAME}_in.sc
    CMD="$2"
    assert 'echo -e "$CMD" | timeout -s KILL 15 ../src/sc-im ${NAME}_in.sc --nocurses --nodebug --quit_afterload 2>&1 | grep -v "^$\|Interp"' "$3"
    rm ${NAME}_in.sc
}

### big files
N=12000
# each cell depends on the previous one
test_big "print \"let A0 = 1\"; for (i = 1; i < $N; i++) printf \"let A%d = A%d+1\n\", i, i-1" "GETNUM A$((N-1))" "$N"
# each cell depends on the next one, that is not loaded yet. it is short because it takes a lot to be calculated
test_big "for (i = 0; i < 300; i++) printf \"let A%d = A%d+1\n\", i, i+1; print \"let A300 = 1\"" "GETNUM A0" "301"
# ranges, and two cells per row
test_big "for (i = 0; i < $N; i++) printf \"let A%d = %d\nlet B%d = @sum(A%d:A%d)\n\", i, i, i, (i > 9) ? i-9 : 0, i" "GETNUM B$((N-1))\nGETNUM B5" "$((N*10-55))\n15"

### cells that are updated
test_output 'GETNUM C0:C1\nMOVETOSHEET "TWO"\nGETNUM B0:B1'         '131\n231\n101\n21'
test_output 'LET A0=2\nRECALC\nGETNUM C0:C1\nMOVETOSHEET "TWO"\nGETNUM B0:B1' '192\n292\n102\n22'
# rows and columns added and removed, undo, redo, sort, paste, etc.
test_keys ${NAME}.sc '=2\n' '2.00,20.00,192.00\n2.00,22.00,292.00\n3.00,25.00\n4.00,29.00\n5.00,34.00\n6.00,40.00'
test_keys ${NAME}.sc 'j ir =7\n' '1.00,10.00,138.00\n7.00\n2.00,12.00,238.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j ir u' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j dr' '1.00,10.00,       REF\n3.00,       REF\n4.00,       REF\n5.00,       REF\n6.00,       REF'
test_keys ${NAME}.sc 'j dr u' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j dr u \x12' '1.00,10.00,       REF\n3.00,       REF\n4.00,       REF\n5.00,       REF\n6.00,       REF'
test_keys ${NAME}.sc 'j ic =7\n' ',1.00,10.00,131.00\n7.00,2.00,12.00,231.00\n,3.00,15.00\n,4.00,19.00\n,5.00,24.00\n,6.00,30.00'
test_keys ${NAME}.sc 'l dc u' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'l ic u =5\n' '1.00,5.00,101.00\n2.00,7.00,201.00\n3.00,10.00\n4.00,14.00\n5.00,19.00\n6.00,25.00'
test_keys ${NAME}.sc 'j j x' '1.00,10.00,116.00\n2.00,12.00,216.00\n,12.00\n4.00,16.00\n5.00,21.00\n6.00,27.00'
test_keys ${NAME}.sc 'j j x u' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'v j j :sort\x20a#0\n' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j j =50\n k k v j j j j j :sort\x20"-#A"\n' '50.00,500.00,3135.00\n6.00,506.00,3235.00\n5.00,511.00\n4.00,515.00\n2.00,517.00\n1.00,518.00'
test_keys ${NAME}.sc 'j v j x G p' '1.00,10.00,81.00\n,10.00,181.00\n,10.00\n4.00,14.00\n5.00,19.00\n6.00,2.00\n,3.00'
test_keys ${NAME}.sc 'v j j y l l l p' '1.00,10.00,131.00,1.00\n2.00,12.00,231.00,2.00\n3.00,15.00,,3.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j =@avg(A3:A5)\n' '1.00,10.00,149.00\n5.00,15.00,249.00\n3.00,18.00\n4.00,22.00\n5.00,27.00\n6.00,33.00'
test_keys ${NAME}.sc 'j ir ir dr =9\n u dr' '1.00,10.00,131.00\n2.00,12.00,231.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j ir gg0 =5\n j dr j dr' '5.00,50.00,       REF\n2.00,52.00,       REF\n4.00,       REF\n5.00,       REF\n6.00,       REF'
test_keys ${NAME}.sc 'G j =A0+B5\n gg0 =9\n' '9.00,90.00,619.00\n2.00,92.00,719.00\n3.00,95.00\n4.00,99.00\n5.00,104.00\n6.00,110.00\n,119.00'
# cells shifted
test_keys ${NAME}.sc 'j sj' '1.00,10.00,125.00\n,12.00,225.00\n2.00,15.00\n3.00,19.00\n4.00,24.00\n5.00,30.00\n6.00'
test_keys ${NAME}.sc 'j v l sk' '1.00,10.00,       REF\n3.00,       REF,       REF\n4.00,       REF\n5.00,       REF\n6.00,       REF'
test_keys ${NAME}.sc 'l sl =7\n' '1.00,7.00,10.00,128.00\n2.00,12.00,228.00\n3.00,15.00\n4.00,19.00\n5.00,24.00\n6.00,30.00'
test_keys ${NAME}.sc 'j v l sk u =9\n' '1.00,10.00,173.00\n9.00,19.00,273.00\n3.00,22.00\n4.00,26.00\n5.00,31.00\n6.00,37.00'
test_keys ${NAME}.sc 'l j sj j =8\n gg0 =3\n' '3.00,30.00,107.00\n2.00,,207.00\n3.00,8.00\n4.00,11.00\n5.00,15.00\n6.00,20.00\n,26.00'

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
