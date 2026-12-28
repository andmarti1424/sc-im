#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# pasted formulas are updated when the cells they need change, also with noautocalc (issue 915), and special keys after a command
# of EDIT mode that waits for a character

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test36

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: ' | sed 's/{"ONE"}!//g'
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
    KEYS="$1"' :e!\x20csv\x20test36_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

NOAUTO=':set\x20noautocalc\n'
YANK='YANKAREA {"ONE"}!B0:B0 "a"\nGOTO B1\n'

### the case of the issue
test_output "${YANK}PASTEYANKED {\"ONE\"} 0 \"a\"\nRECALC\nGETNUM B1\nLET A0=5\nRECALC\nGETNUM B1" '1\n5'

### types of paste. a: as it is, c: references adjusted, t: transposed, v: just the value
for conf in 'SET autocalc' 'SET noautocalc'; do
    test_output "$conf\n${YANK}PASTEYANKED {\"ONE\"} 0 \"a\"\nLET A0=5\nRECALC\nGETNUM B1\nGETEXP B1" '5\nA0'
    test_output "$conf\n${YANK}PASTEYANKED {\"ONE\"} 0 \"c\"\nLET A1=20\nRECALC\nGETNUM B1\nGETEXP B1" '20\nA1'
    test_output "$conf\n${YANK}PASTEYANKED {\"ONE\"} 0 \"t\"\nLET A0=5\nRECALC\nGETNUM B1\nGETEXP B1" '5\nA0'
    test_output "$conf\nRECALC\n${YANK}PASTEYANKED {\"ONE\"} 0 \"v\"\nLET A0=5\nRECALC\nGETNUM B1\nGETNUM B0" '1\n5'
    # strings
    test_output "$conf\nYANKAREA {\"ONE\"}!C0:D0 \"a\"\nGOTO C2\nPASTEYANKED {\"ONE\"} 0 \"c\"\nLEFTSTRING C2=\"two\"\nRECALC\nGETSTRING D2\nGETSTRING D0" 'TWO\nONE'
    # other sheet
    test_output "$conf\nYANKAREA {\"ONE\"}!B0:B0 \"a\"\nMOVETOSHEET \"TWO\"\nGOTO E3\nPASTEYANKED {\"TWO\"} 0 \"a\"\nMOVETOSHEET \"ONE\"\nLET A0=5\nRECALC\nMOVETOSHEET \"TWO\"\nGETNUM E3" '5'
    # over a formula that needed other cell, and with other cell that depends on it
    test_output "$conf\nLET B1=A1\nLET B2=B1+1\n${YANK}PASTEYANKED {\"ONE\"} 0 \"a\"\nLET A0=5\nRECALC\nGETNUM B1:B2" '5\n6'
    # undo and redo
    test_output "$conf\n${YANK}PASTEYANKED {\"ONE\"} 0 \"a\"\nUNDO\nREDO\nLET A0=5\nRECALC\nGETNUM B1\nGETNUM B0" '5\n5'
    # formulas that are pasted together, and depend on each other
    test_output "$conf\nLET B1=B0+1\nLET B2=B1+1\nYANKAREA {\"ONE\"}!B0:B2 \"a\"\nGOTO F0\nPASTEYANKED {\"ONE\"} 0 \"c\"\nLET E0=7\nRECALC\nGETNUM F0:F2" '7\n8\n9'
done

### with the keyboard. with autocalc, the pasted cell changes at once. without it, once @ is pressed, but not before
for paste in 'yy j p' 'yy j Pt'; do
    test_keys "$paste gg0 +"            '2.00,2.00,one,ONE\n10.00,2.00'
    test_keys "$NOAUTO $paste gg0 +"    '2.00,1.00,one,ONE\n10.00,1.00'
    test_keys "$NOAUTO $paste gg0 + @"  '2.00,2.00,one,ONE\n10.00,2.00'
done
test_keys "yy j Pc 0 +"                 '1.00,1.00,one,ONE\n11.00,11.00'
test_keys "$NOAUTO yy j Pc 0 + @"       '1.00,1.00,one,ONE\n11.00,11.00'
# repeat the paste, and paste in several cells
test_keys "$NOAUTO yy j p j . gg0 + @"  '2.00,2.00,one,ONE\n10.00,2.00\n,2.00'
test_keys "$NOAUTO yr j p gg0 + @"      '2.00,2.00,one,ONE\n10.00\n1.00,2.00,one,ONE'

### special keys after a command of EDIT mode that waits for a character: the command is cancelled
E='gg0ll E 0'
for key in '\x1bOA' '\x1bOC' '\x1bOH' '\x1b[15~' '\x1b[6~' '\x1b[3~' '\x1b'; do
    test_keys "$E r $key \n"            '1.00,1.00,one,ONE\n10.00'
done
test_keys "$E f \x1bOB x \n"            '1.00,1.00,ne,NE\n10.00'
# characters are still accepted. also the ones with the same number than a key: a breve (up), a ogonek (right), c caron (F5)
test_keys "$E r X \n"                   '1.00,1.00,Xne,XNE\n10.00'
for c in '\xc4\x83' '\xc4\x85' '\xc4\x8d' '\xc3\xb1'; do
    test_keys "$E r $c \n"              "1.00,1.00,$(echo -e "$c")ne,$(echo -e "$c")NE\n10.00"
done
test_keys "$E f n r X \n"               '1.00,1.00,oXe,OXE\n10.00'
# digraph
test_keys "$E r \x0ba* \n"              "1.00,1.00,$(echo -e '\xce\xb1')ne,$(echo -e '\xce\xb1')NE\n10.00"

rm -f ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
