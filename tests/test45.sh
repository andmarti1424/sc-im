#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# marks that are set again while the range that they define is selected, and fcopy up to the last row

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test45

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
    KEYS="$1"' :e!\x20csv\x20test45_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test45_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# marks. Rab selects the range defined by the marks a and b
SEL='ma j j mb Rab'
# a mark of the range is set again, so now it refers to the range
test_keys "$SEL ma gg0 G l =7\n"                    '1.00,2.00\n2.00\n3.00\n4.00,7.00'
test_keys "$SEL mb gg0"                             '1.00,2.00\n2.00\n3.00\n4.00'
test_keys "$SEL ma mb mc gg0"                       '1.00,2.00\n2.00\n3.00\n4.00'
# the range is still selected after that
test_keys "$SEL ma 5 +"                             '6.00,12.00\n7.00\n8.00\n4.00'
test_keys "$SEL mb mc 5 +"                          '6.00,12.00\n7.00\n8.00\n4.00'
# the marks are used after that
test_keys "$SEL ma gg0 l l ca"                      '1.00,2.00,1.00\n2.00,,2.00\n3.00,,3.00\n4.00'
test_keys "$SEL mb gg0 l l cb"                      '1.00,2.00,1.00\n2.00,,2.00\n3.00,,3.00\n4.00'
test_keys "$SEL ma gg0 ma l l ma"                   '1.00,2.00\n2.00\n3.00\n4.00'
# other mark that refers to the same range remains
test_keys "$SEL mc ma gg0 l l cc"                   '1.00,2.00,1.00\n2.00,,2.00\n3.00,,3.00\n4.00'
test_keys "$SEL mc gg0 ma l l cc"                   '1.00,2.00,1.00\n2.00,,2.00\n3.00,,3.00\n4.00'
# the marks are written to a file
test_keys "$SEL ma gg0 :w!\\x20${NAME}_m.sc\n"    '1.00,2.00\n2.00\n3.00\n4.00'
assert "grep '^mark a' ${NAME}_m.sc"                'mark a "Sheet1" A0 A2'
rm -f ${NAME}_m.sc
# more than one range: the selected one is not the last one that was created
TWO='ma j mb Rab gg0 j j mc j md Rcd gg0'
test_keys "$TWO Rab 5 +"                            '6.00,12.00\n7.00\n3.00\n4.00'
test_keys "$TWO Rcd 5 +"                            '1.00,2.00\n2.00\n8.00\n9.00'
test_keys "$TWO Rab gg0 Rcd 5 +"                    '1.00,2.00\n2.00\n8.00\n9.00'
test_keys "$TWO Rab me gg0 Rcd mf gg0 l l ce"       '1.00,2.00,1.00\n2.00,,2.00\n3.00\n4.00'

### fcopy with no range selected copies the formula while there is something at the left, up to the last row
test_output 'GOTO B0\nFCOPY\nGETNUM B0:B3\nGETEXP B3'   '2\n4\n6\n8\nA3*2'
test_output 'GOTO B0\nFCOPY\nUNDO\nGETNUM B0:B3'        '2'
test_output 'GOTO B0\nFCOPY\nFILL A3:A3 9 1\nGETNUM B3' '18'
# it stops where there is nothing at the left
test_output 'LET A5=6\nGOTO B0\nFCOPY\nGETNUM B3:B5'    '8'
# from the last row there is nothing to copy
test_output 'LET B3=A3*2\nGOTO B3\nFCOPY\nGETNUM B3'    '8'
test_keys ':fcopy\n'                                    '1.00,2.00\n2.00\n3.00\n4.00'
test_keys 'l :fcopy\n'                                  '1.00,2.00\n2.00,4.00\n3.00,6.00\n4.00,8.00'

rm -f ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
