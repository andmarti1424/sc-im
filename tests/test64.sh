#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# paste empty cells: they replace what is in the destination, as in Excel. and rows and columns that begin with empty cells keep the
# position of the other ones. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test64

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


# print the cells E0:G2 of the file that was saved, with their formats, in alphabetical order
cells() {
    sed -e 's/{"Sheet1"}!//g' ${NAME}_out.sc | awk '/^movetosheet/ { show = /Sheet1/ } show && /^(let|leftstring|rightstring|label|fmt|cellcolor) [EFG][0-2] /' | LC_ALL=C sort
}
# $1 commands $2 expected cells $3 expected values of I0 and I1
test_paste() {
    rm -f ${NAME}_out.sc
    CMD="$1\nGETNUM I0:I1\nEXECUTE \"w! ${NAME}_out.sc\""
    EXPECTED="$(echo -e "$2" | LC_ALL=C sort)"
    assert 'output ${NAME}.sc "$CMD" | grep -v "written\|Cells were locked"; cells' "$3\n$EXPECTED"
    check_vallog
    rm -f ${NAME}_out.sc
}
ORI='let E0 = 9\nfmt F0 "0.000"\nlet F0 = 9\nlet G0 = 9\nlet E1 = A0*9\nlet F1 = 9\nleftstring G1 = "old"\nlet E2 = 9\nfmt F2 "0.0"\nlet F2 = 9\nlet G2 = 1/0'
YANK='YANKAREA {"Sheet1"}!A0:C2 "a"\nGOTO E0\n'
P='PASTEYANKED {"Sheet1"} 0'
test_paste 'RECALC'                         "$ORI"                                              '54\n10'
### a range: A0, C0 and B1 have a number, and the other cells are empty
ALL='let E0 = 1\nlet G0 = 3\nlet F1 = 5'
test_paste "$YANK$P \"a\""                  "$ALL"                                              '6\n1'
test_paste "$YANK$P \"c\""                  "$ALL"                                              '6\n1'
test_paste "$YANK$P \"t\""                  'let E0 = 1\nlet F1 = 5\nlet E2 = 3'                '9\n1'
# just the values: the formats of the destination remain
test_paste "$YANK$P \"v\""                  'let E0 = 1\nfmt F0 "0.000"\nlet G0 = 3\nlet F1 = 5\nfmt F2 "0.0"'  '6\n1'
# just the formats: the content remains, also the error, and the cells have the format of the ones that were copied: none
test_paste "$YANK$P \"f\""                  'let E0 = 9\nlet F0 = 9\nlet G0 = 9\nlet E1 = A0*9\nlet F1 = 9\nleftstring G1 = "old"\nlet E2 = 9\nlet F2 = 9\nlet G2 = 1/0'  '54\n10'
# undo and redo
for t in a c t v f; do
    test_paste "$YANK$P \"$t\"\nUNDO\nRECALC"               "$ORI"                              '54\n10'
    test_paste "$YANK$P \"$t\"\nUNDO\nREDO\nUNDO\nRECALC"   "$ORI"                              '54\n10'
done
test_paste "$YANK$P \"a\"\nUNDO\nREDO"      "$ALL"                                              '6\n1'
test_paste "$YANK$P \"v\"\nUNDO\nREDO"      'let E0 = 1\nfmt F0 "0.000"\nlet G0 = 3\nlet F1 = 5\nfmt F2 "0.0"'  '6\n1'
# all of them are empty, and only one
test_paste "YANKAREA {\"Sheet1\"}!A2:C2 \"a\"\nGOTO E0\n$P \"a\""   "$(sed 's/^let E0.*let E1/let E1/' <<< "$ORI")"    '36\n10'
test_paste "YANKAREA {\"Sheet1\"}!M9:M9 \"e\"\nGOTO E1\n$P \"a\""   "${ORI/let E1 = A0\*9\\n/}"  '45\n1'
# a cell that is locked can not be changed, so nothing is pasted
test_paste "LOCK F0\n$YANK$P \"a\""         "$ORI"                                              '54\n10'
### other sheet
test_output() {
    CMD="$2"
    assert "output $1 \"\$CMD\"" "$3"
    check_vallog
}
test_output ${NAME}.sc 'YANKAREA {"Sheet1"}!A0:C1 "a"\nMOVETOSHEET "Two"\nGOTO A0\nPASTEYANKED {"Two"} 0 "a"\nEXECUTE "e! csv '${NAME}'_out.csv"'   "File \"${NAME}_out.csv\" written"
assert "cat ${NAME}_out.csv" '1.00,,3.00\n,5.00'
rm -f ${NAME}_out.csv

### with the keyboard. $1 file $2 keys $3 expected content
test_keys() {
    KEYS="$2"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert "keys $1 '' \"\$KEYS\" ''" "$3"
    check_vallog curses
}
F=${NAME}_in.sc
# one empty cell over other one, and over a cell that others need
echo -e 'let A0 = 1\nlet B0 = 2\nlet C0 = B0+1\ngoto A0' > $F
test_keys $F 'j yy k l p'                   '1.00,,1.00'
test_keys $F 'j yy k l p u'                 '1.00,2.00,3.00'
test_keys $F 'j yy k l Pv'                  '1.00,,1.00'
test_keys $F 'j j dd k k l p'               '1.00,,1.00'
# a range over itself: 1, empty, 3 is pasted one column to the right
echo -e 'let A0 = 1\nlet C0 = 3\nlet D0 = 4\nlet E0 = 5\ngoto A0' > $F
test_keys $F 'v l l y l p'                  '1.00,1.00,,3.00,5.00'
# a selected range that is bigger is filled with copies of it
echo -e 'let A0 = 1\nlet C0 = 9\nlet D0 = 9\nlet E0 = 9\nlet F0 = 9\nlet C1 = 9\nlet D1 = 9\nlet E1 = 9\nlet F1 = 9\ngoto A0' > $F
test_keys $F 'v l y l l v l l l j p'        '1.00,,1.00,,1.00\n,,1.00,,1.00'
# copy the range of a mark
echo -e 'let A0 = 1\nlet C0 = 3\nlet A1 = 9\nlet B1 = 9\nlet C1 = 9\nmark a A0 C0\ngoto A1' > $F
test_keys $F 'ca'                           '1.00,,3.00\n1.00,,3.00'

# the color is replaced as the other formats, but not if just the values are pasted
echo -e 'let A0 = 1\nlet B0 = 2\ncellcolor B0 "fg=RED"\ngoto A0' > $F
for t in 'p 0' 'Pf 0' 'Pv 1' 'Pc 0'; do
    KEYS="j yy k l ${t% *}"' :w!\x20'${NAME}'_out.sc\n :q!\n'
    assert "keys $F '' \"\$KEYS\" ''; grep -c '^cellcolor B0' ${NAME}_out.sc" "${t#* }"
    check_vallog curses
    rm -f ${NAME}_out.sc
done

### rows and columns that begin with empty cells. the cursor is not in the first one
ROW='let C0 = 3\nlet D0 = 4\nlet A1 = 5\nlet A2 = 6\ngoto C0'
echo -e "$ROW" > $F
test_keys $F 'yr j p'                       ',,3.00,4.00\n5.00\n,,3.00,4.00\n6.00'
test_keys $F 'yr j t'                       ',,3.00,4.00\n,,3.00,4.00\n5.00\n6.00'
test_keys $F 'yr j Pc'                      ',,3.00,4.00\n5.00\n,,3.00,4.00\n6.00'
test_keys $F 'yr j p u'                     ',,3.00,4.00\n5.00\n6.00'
test_keys $F 'yr j p u \x12'                ',,3.00,4.00\n5.00\n,,3.00,4.00\n6.00'
test_keys $F 'dr p'                         '5.00\n,,3.00,4.00\n6.00'
test_keys $F '2yr j j p'                    ',,3.00,4.00\n5.00\n6.00\n,,3.00,4.00\n5.00'
COL='let A2 = 3\nlet A3 = 4\nlet B0 = 5\nlet C0 = 6\ngoto A2'
echo -e "$COL" > $F
test_keys $F 'yc l t'                       ',5.00,,6.00\n\n3.00,,3.00\n4.00,,4.00'
test_keys $F 'yc l p'                       ',,5.00,6.00\n\n3.00,3.00\n4.00,4.00'
test_keys $F 'yc l p u'                     ',5.00,6.00\n\n3.00\n4.00'
test_keys $F 'dc p'                         ',5.00,6.00\n\n3.00\n4.00'
# an empty row is inserted, and what is below moves
echo -e 'let A0 = 1\nlet A3 = 3\ngoto A3' > $F
test_keys $F 'k k yr k p'                   '1.00\n\n\n\n3.00'
# a row pasted as a column: there are 9 cells under the cursor, and the row has 4 cells, the first two are empty
echo -e 'let C0 = 3\nlet D0 = 4\nlet A2 = 9\nlet A3 = 9\nlet A4 = 9\nlet A5 = 9\nlet A6 = 9\ngoto C0' > $F
test_keys $F 'yr j j h h Pt'                ',,3.00,4.00\n\n\n\n3.00\n4.00\n9.00'

rm -f $F ${NAME}_out.csv
assert_end ${NAME}
