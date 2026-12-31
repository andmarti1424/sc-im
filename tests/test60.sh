#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# a mark set in VISUAL mode ends the selection (issue 798). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test60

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

# $1 keys. $2 expected content of the sheet. python escapes can be used, and \x20 for a space
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test60_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# select A0:B1
SEL='gg v l j'

### after the mark, x deletes one cell and not the range
test_keys "$SEL mp x"                       ',2.00\n3.00,4.00\n5.00,6.00'
# the keys of the mark are received together or not
test_keys "$SEL m p x"                      ',2.00\n3.00,4.00\n5.00,6.00'
# with a mapping, as in the issue
test_keys ":vnoremap\\x20\"b\"\\x20\"mp\"\n $SEL b x"    ',2.00\n3.00,4.00\n5.00,6.00'
test_keys ":vnoremap\\x20\"b\"\\x20\"mpy\"\n $SEL b x"   ',2.00\n3.00,4.00\n5.00,6.00'
# other commands that work with the selected range, or with the cell if there is none
test_keys "$SEL mp 5 +"                     '6.00,2.00\n3.00,4.00\n5.00,6.00'
test_keys "$SEL mp 5 -"                     '-4.00,2.00\n3.00,4.00\n5.00,6.00'
# the range with only one cell
test_keys 'gg v mp j x'                     '1.00,2.00\n,4.00\n5.00,6.00'
# the cursor returns to the cell where the selection started
test_keys 'gg l j v h k mp x'               '1.00,2.00\n3.00\n5.00,6.00'
# a mark that is set after it refers to the cell
test_keys "$SEL mp mq gg j j l l cq"        '1.00,2.00\n3.00,4.00\n5.00,6.00,1.00'

### the mark refers to the range
test_keys "$SEL mp gg l l cp"               '1.00,2.00,1.00,2.00\n3.00,4.00,3.00,4.00\n5.00,6.00'
test_keys "$SEL mp x gg l l cp"             ',2.00,,2.00\n3.00,4.00,3.00,4.00\n5.00,6.00'
# also if it is set again
test_keys "$SEL mp gg v j mp gg l l cp"     '1.00,2.00,1.00\n3.00,4.00,3.00\n5.00,6.00'
# two marks
test_keys "$SEL mp gg j j v l mq x gg l l cp gg j j l l cq"  '1.00,2.00,1.00,2.00\n3.00,4.00,3.00,4.00\n,6.00,,6.00'

### what does not change
# other ways to leave VISUAL mode
test_keys "$SEL y x"                        ',2.00\n3.00,4.00\n5.00,6.00'
test_keys "$SEL \\x1b x"                    ',2.00\n3.00,4.00\n5.00,6.00'
# commands in VISUAL mode work with the range
test_keys "$SEL x"                          '\n\n5.00,6.00'
# a range selected with R is selected until the cursor moves, also when it is marked
test_keys 'gg ma l j mb Rab x'              '\n\n5.00,6.00'
test_keys 'gg ma l j mb Rab mc x'           '\n\n5.00,6.00'
# a range selected with R, and other one marked in VISUAL mode
test_keys "gg ma l j mb Rab $SEL mp x"      ',2.00\n3.00,4.00\n5.00,6.00'

rm -f ${NAME}_out.csv
assert_end ${NAME}
