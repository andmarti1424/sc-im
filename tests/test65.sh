#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# paste rows and columns in other sheet. As the help says: with p a new row is created below, and a new column to the left. With t, the row
# is created above, and the column to the right. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test65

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


# $1 keys $2 expected content of the sheet where they end
test_keys() {
    KEYS="$1"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert "keys ${NAME}.sc '' \"\$KEYS\" ''" "$2"
    check_vallog curses
}
# the sheet two has 7, 8 and 9 in A0:A2, and 6 in B2. its cursor is in A1. D0 is @sum(A0:A2) and D1 is A2*10
# the row 0 of the sheet one is: 1, empty, 3
TWO='7.00,,,24.00\n8.00,,,90.00\n9.00,6.00'
test_keys 'gt'                              "$TWO"
### rows. the range of D0 is extended, as the new row is inside of it, and D1 follows A2
BELOW='7.00,,,25.00\n8.00,,,90.00\n1.00,,3.00\n9.00,6.00'
ABOVE='7.00,,,25.00\n1.00,,3.00\n8.00,,,90.00\n9.00,6.00'
test_keys 'yr gt p'                         "$BELOW"
test_keys 'yr gt t'                         "$ABOVE"
test_keys 'yr gt Pv'                        "$BELOW"
test_keys 'yr gt Tv'                        "$ABOVE"
test_keys 'yr gt Pc'                        "$BELOW"
test_keys 'dr gt p'                         "$BELOW"
# undo and redo
test_keys 'yr gt p u'                       "$TWO"
test_keys 'yr gt p u \x12'                  "$BELOW"
test_keys 'yr gt t u \x12 u'                "$TWO"
# the sheet where it was yanked does not change
test_keys 'j k yr gt p gT'                  "1.00,,3.00\n4.00,100.00$(printf ',%.0s' $(seq 50))5.00"
# two rows. one has a formula, that refers to the same cell as the original one, and a cell in a column that the other sheet does not have yet
test_keys '2yr gt p'                        "7.00,,,29.00\n8.00,,,90.00\n1.00,,3.00\n4.00,100.00$(printf ',%.0s' $(seq 50))5.00\n9.00,6.00"
# it is pasted twice, and then in the first sheet
test_keys 'yr gt p p'                       '7.00,,,26.00\n8.00,,,90.00\n1.00,,3.00\n1.00,,3.00\n9.00,6.00'
test_keys 'yr gt p gT p'                    "1.00,,3.00\n1.00,,3.00\n4.00,100.00$(printf ',%.0s' $(seq 50))5.00"
# the marks of the sheet where the row is created follow their cells. the ones of the other sheet do not change
rm -f ${NAME}_out.sc
KEYS='j mb k yr gt j ma k p :w!\x20'${NAME}'_out.sc\n :q!\n'
assert "keys ${NAME}.sc '' \"\$KEYS\" ''; grep '^mark' ${NAME}_out.sc" 'mark a "two" A3\nmark b "one" A1'
check_vallog curses
rm -f ${NAME}_out.sc
### columns
test_keys 'yc gt p'                         '1.00,7.00,,,24.00\n4.00,8.00,,,90.00\n,9.00,6.00'
test_keys 'yc gt t'                         '7.00,1.00,,,24.00\n8.00,4.00,,,90.00\n9.00,,6.00'
test_keys 'yc gt p u'                       "$TWO"
KEYS='l mb h yc gt j ma k p :w!\x20'${NAME}'_out.sc\n :q!\n'
assert "keys ${NAME}.sc '' \"\$KEYS\" ''; grep '^mark' ${NAME}_out.sc" 'mark a "two" B2\nmark b "one" B0'
check_vallog curses
rm -f ${NAME}_out.sc ${NAME}_out.csv

assert_end ${NAME}
