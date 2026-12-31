#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# marks: the ones that are not valid (issue 1020), and marks of ranges

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test39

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
out, limit = b"", time.time() + 60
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
    KEYS="$1"' :e!\x20csv\x20test39_out.csv\n :q!\n'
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

# $1 lines to add to the sheet. $2 marks that are expected when it is saved, after $3: other output
test_marks() {
    { cat ${NAME}.sc; echo -e "$1"; echo 'let D0 = 7'; } > ${NAME}_in.sc
    CMD='GETNUM D0\nEXECUTE "w! test39_out.sc"'
    assert 'output ${NAME}_in.sc "$CMD"; grep ^mark ${NAME}_out.sc' "${3}7\nFile \"test39_out.sc\" written${2:+\\n$2}"
    check_vallog
    rm -f ${NAME}_in.sc ${NAME}_out.sc
}

### marks in a file
test_marks 'mark a A0\nmark z "ONE" B2'                 'mark a "ONE" A0\nmark z "ONE" B2'
test_marks 'mark b "TWO" C5\nmark c "ONE" A0 B1'        'mark b "TWO" C5\nmark c "ONE" A0 B1'
test_marks 'mark b A0 B1\nmark b A2'                    'mark b "ONE" A2'
test_marks 'mark b A2\nmark b A0 B1'                    'mark b "ONE" A0 B1'
# a sheet that does not exist
test_marks 'mark a "NONE" A0\nmark b "NONE" A0 B1'      ''
# issue 1020: other than a to z
for m in AA AE AF AG BA IV ZZ; do
    test_marks "mark $m A0"                             ''  'Invalid mark\n'
    test_marks "mark $m A0 B1"                          ''  'Invalid mark\n'
    test_marks "mark $m \"ONE\" A0"                     ''  'Invalid mark\n'
    test_marks "mark $m \"TWO\" A0 B1"                  ''  'Invalid mark\n'
done
test_marks 'mark a A1\nmark AF A0\nmark c A2'           'mark a "ONE" A1\nmark c "ONE" A2' 'Invalid mark\n'
# ranges with hidden rows or columns. they are written this way by sc-im
test_marks 'hiderow 0\nmark a A0 B1'                    'mark a "ONE" A0 B1'
test_marks 'hiderow 1\nmark a "ONE" A0 B1'              'mark a "ONE" A0 B1'
test_marks 'hidecol B\nmark a A0 B1\nmark b A0'         'mark a "ONE" A0 B1\nmark b "ONE" A0'

### with the keyboard. $1 keys. $2 expected content of the sheet. $3 expected marks once saved
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :w!\x20test39_out.sc\n :e!\x20csv\x20test39_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"; grep ^mark ${NAME}_out.sc' "$2${3:+\\n$3}"
    check_vallog curses
    rm -f ${NAME}_out.sc
}
SAME='1.00,10.00\n2.00,20.00\n3.00,30.00'
# valid marks
test_keys "ma G 'a =9\n"                '9.00,10.00\n2.00,20.00\n3.00,30.00'  'mark a "ONE" A0'
test_keys "mA j m1 G 'A =9\n '1 =8\n"   '9.00,10.00\n8.00,20.00\n3.00,30.00'  'mark A "ONE" A0'
test_keys "ma l j ca"                   '1.00,10.00\n2.00,1.00\n3.00,30.00'   'mark a "ONE" A0'
test_keys "v j ma gg0l ca"              '1.00,1.00\n2.00,2.00\n3.00,30.00'    'mark a "ONE" A0 A1'
test_keys "ma j l mb Rab x"             '\n\n3.00,30.00'                      'mark a "ONE" A0\nmark b "ONE" B1'
test_keys "j ma gg0 v 'a x"             ',10.00\n,20.00\n3.00,30.00'          'mark a "ONE" A1'
test_keys "v j ma G j 0 =@sum(\x12a)\n"   "$SAME\n3.00"                         'mark a "ONE" A0 A1'
# issue 1020: n with tilde, a with ogonek, and the euro sign
for m in '\xc3\xb1' '\xc4\x85' '\xe2\x82\xac'; do
    test_keys "j m$m gg0 '$m =9\n"      '9.00,10.00\n2.00,20.00\n3.00,30.00'
    test_keys "'$m =9\n"                '9.00,10.00\n2.00,20.00\n3.00,30.00'
    test_keys "v j m$m \x1b"                 "$SAME"
    test_keys "v '$m j x"               ',10.00\n,20.00\n3.00,30.00'
    test_keys "l c$m"                   "$SAME"
    test_keys "R${m}a x"                ',10.00\n2.00,20.00\n3.00,30.00'
    test_keys "Ra$m x"                  ',10.00\n2.00,20.00\n3.00,30.00'
    test_keys "=5\x12$m\n"              '5.00,10.00\n2.00,20.00\n3.00,30.00'
    test_keys ":int\x20let\x20A0=5\x12$m\n" '5.00,10.00\n2.00,20.00\n3.00,30.00'
done
# a special key
test_keys "m\x1bOB '\x1b[15~ =9\n"      '9.00,10.00\n2.00,20.00\n3.00,30.00'
# a range can not be made with the mark of other range
test_keys "v j ma gg0 l mb Rab x"       '1.00\n2.00,20.00\n3.00,30.00'        'mark a "ONE" A0 A1\nmark b "ONE" B0'
# mark a range that was made with other two marks, and change one of them
test_keys "ma j l mb Rab mc G ma"       "$SAME"                               'mark a "ONE" B2\nmark b "ONE" B1\nmark c "ONE" A0 B1'
test_keys "ma j l mb Rab mc G ma gg0 G j 0 cc" "$SAME\n1.00,10.00\n2.00,20.00" 'mark a "ONE" B2\nmark b "ONE" B1\nmark c "ONE" A0 B1'

rm -f ${NAME}_in.sc ${NAME}_out.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
