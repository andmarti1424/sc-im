#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# marks with capital letters: they are saved in the file, and are not the ones with lower case. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test68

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


# $1 lines to add to the sheet. $2 marks that are expected when it is saved, in alphabetical order. $3 other output
test_marks() {
    { cat ${NAME}.sc; echo -e "$1"; } > ${NAME}_in.sc
    CMD='EXECUTE "w! '${NAME}'_out.sc"'
    assert 'output ${NAME}_in.sc "$CMD"; grep ^mark ${NAME}_out.sc | LC_ALL=C sort' "${3}File \"${NAME}_out.sc\" written${2:+\\n$2}"
    check_vallog
    rm -f ${NAME}_in.sc ${NAME}_out.sc
}

# $1 keys. python escapes can be used, and \x20 for a space. $2 expected content of the sheet. $3 marks that are saved. $4 other lines of the file
test_keys() {
    { cat ${NAME}.sc; echo -e "$4"; } > ${NAME}_in.sc
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :w!\x20'${NAME}'_out.sc\n :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert 'keys ${NAME}_in.sc "$KEYS"; grep ^mark ${NAME}_out.sc | LC_ALL=C sort' "$2${3:+\\n$3}"
    check_vallog curses
    rm -f ${NAME}_in.sc ${NAME}_out.sc
}
SAME='1.00,10.00\n2.00,20.00\n3.00,30.00'

### marks in a file
test_marks 'mark A A0\nmark Z "ONE" B2'                 'mark A "ONE" A0\nmark Z "ONE" B2'
test_marks 'mark B "TWO" C5\nmark C "ONE" A0 B1'        'mark B "TWO" C5\nmark C "ONE" A0 B1'
test_marks 'mark C A0 B1'                               'mark C "ONE" A0 B1'
# the same letter is other mark in lower case, whatever the order is
test_marks 'mark a A0\nmark A B1'                       'mark A "ONE" B1\nmark a "ONE" A0'
test_marks 'mark A B1\nmark a A0'                       'mark A "ONE" B1\nmark a "ONE" A0'
test_marks 'mark b "ONE" A0 B1\nmark B "ONE" A1 B2'     'mark B "ONE" A1 B2\nmark b "ONE" A0 B1'
test_marks 'mark A A0 B1\nmark A A2'                    'mark A "ONE" A2'
# not valid
test_marks 'mark AF A0\nmark Af "ONE" A0 B1\nmark AA A0\nmark aa A0\nmark A A1' 'mark A "ONE" A1' 'Invalid mark\nInvalid mark\nInvalid mark\nInvalid mark\n'
test_marks 'mark A "NONE" A0'                           ''
# all of them
ALL=; EXP=
for m in {A..Z} {a..z}; do ALL="${ALL}mark $m \"ONE\" A1\n"; EXP="$EXP${EXP:+\\n}mark $m \"ONE\" A1"; done
test_marks "$ALL"                                       "$EXP"

### with the keyboard
test_keys "j mA"                        "$SAME"                               'mark A "ONE" A1'
test_keys "j mA G ma"                   "$SAME"                               'mark A "ONE" A1\nmark a "ONE" B2'
test_keys "v j mZ"                      "$SAME"                               'mark Z "ONE" A0 A1'
test_keys "j mA gg0 l mB RAB x"         '\n\n3.00,30.00'                      'mark A "ONE" A1\nmark B "ONE" B0'
# marks that were in the file
test_keys "'A =9\n"                     '1.00,10.00\n9.00,20.00\n3.00,30.00'  'mark A "ONE" A1\nmark a "ONE" A2'  'mark A "ONE" A1\nmark a "ONE" A2'
test_keys "'a =9\n"                     '1.00,10.00\n2.00,20.00\n9.00,30.00'  'mark A "ONE" A1\nmark a "ONE" A2'  'mark A "ONE" A1\nmark a "ONE" A2'
test_keys "l cA"                        '1.00,3.00\n2.00,20.00\n3.00,30.00'   'mark A "ONE" A2'                   'mark A "ONE" A2'
test_keys "RAB x"                       '\n\n3.00,30.00'                      'mark A "ONE" A0\nmark B "ONE" B1'  'mark A "ONE" A0\nmark B "ONE" B1'

rm -f ${NAME}_in.sc ${NAME}_out.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
