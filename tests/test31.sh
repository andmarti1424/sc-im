#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# sort, over examples/sc/sort.sc: values, empty cells, hidden rows and formulas

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test31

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

# $1 columns. Print those of the file that was saved: a line for each row, with its number and the content of the cells
table() {
    [ -f ${NAME}_out.sc ] || return 0
    sed -n 's/{"Sheet1"}!//g; s/^\(let\|label\|leftstring\|rightstring\) \([A-Z]*\)\([0-9]*\) = \(.*\)$/\3 \2 \4/p' ${NAME}_out.sc | sort -n -s -k 1,1 |
    awk -v cols="$1" -v max="${MAXROW:-99}" 'BEGIN { n = split(cols, col, ""); last = "none" }
        function show(  i, out, some) {
            for (i = 1; i <= n; i++) { some = some cell[i]; out = out (i > 1 ? "|" : "") cell[i]; cell[i] = "" }
            if (some != "") print last ":" out
        }
        $1 + 0 > max { next }
        $1 "" != last "" { if (last != "none") show(); last = $1 }
        { i = index(cols, $2); if (i && length($2) == 1) { row = $0; sub(/^[^ ]* [^ ]* /, "", row); gsub(/"/, "", row); cell[i] = cell[i] row } }
        END { if (last != "none") show() }'
}

# $1 file $2 commands. Print the output, without the name of the first sheet in the formulas
output() {
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written' | sed 's/{"Sheet1"}!//g'
}

# $1 keys to send. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.sc
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if not sent and b"Sheet1" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${FILE} --nodebug
}
# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${FILE} "$CMD"' "$2"
    check_vallog
}

# $1 commands. $2 columns to show. $3 expected content once saved
test_table() {
    rm -f ${NAME}_out.sc
    CMD="$1\nEXECUTE \"w! ${NAME}_out.sc\""; COLS="$2"
    assert 'output ${FILE} "$CMD" > /dev/null; table "$COLS"' "$3"
    check_vallog
}

# $1 keys. $2 columns to show. $3 expected content once saved
test_keys() {
    KEYS="$1"$':w! test31_out.sc\n:q!\n'; COLS="$2"
    assert 'keys "$KEYS"; table "$COLS"' "$3"
    check_vallog curses
}

FILE=../examples/sc/sort.sc
# in rows 10 to 13 there is other data
MAXROW=9
ORI='0:8|5|2\n1:1|9|4\n2:9|7|1\n3:2|1|6'

### the sheet has the expected result of the first one in I0:K3
test_table 'sort E0:G3 "+#E"' 'EFG' '0:1|9|4\n1:2|1|6\n2:8|5|2\n3:9|7|1\n6:original||'
test_table 'sort E0:G3 "+#E"' 'IJK' '0:1|9|4\n1:2|1|6\n2:8|5|2\n3:9|7|1\n6:sorted A||'
# the examples of the help
MAXROW=99 test_table 'sort C10:E13 "+#D"'     'CD' '10:2|1\n11:8|5\n12:9|7\n13:1|9'
MAXROW=99 test_table 'sort C10:E13 "+#C;-#D"' 'CD' '10:1|9\n11:2|1\n12:8|5\n13:9|7'
MAXROW=99 test_table 'sort C10:E13 "-#C"'     'CD' '10:9|7\n11:8|5\n12:2|1\n13:1|9'
# second criterion
MAXROW=99 test_table 'LET C11=8\nLET C13=8\nsort C10:E13 "+#C;-#D"' 'CD' '10:8|9\n11:8|5\n12:8|1\n13:9|7'
# the selected range, and undo and redo
test_keys $'gg0llllvlljjj:sort "+#E"\n'      'EFG' '0:1|9|4\n1:2|1|6\n2:8|5|2\n3:9|7|1\n6:original||'
test_keys $'gg0llllvlljjj:sort "+#E"\nu'     'EFG' "$ORI"'\n6:original||'
test_keys $'gg0llllvlljjj:sort "+#E"\nu\x12' 'EFG' '0:1|9|4\n1:2|1|6\n2:8|5|2\n3:9|7|1\n6:original||'

### empty cells are moved with their row. nothing can be taken from other row
test_table 'LET E4=5\nsort E0:G4 "+#E"' 'EFG' '0:1|9|4\n1:2|1|6\n2:5||\n3:8|5|2\n4:9|7|1\n6:original||'
test_table 'LET G4=7\nsort E0:G4 "+#G"' 'EFG' '0:9|7|1\n1:8|5|2\n2:1|9|4\n3:2|1|6\n4:||7\n6:original||'
test_table 'LET G4=0\nsort E0:G4 "+#G"' 'EFG' '0:||0\n1:9|7|1\n2:8|5|2\n3:1|9|4\n4:2|1|6\n6:original||'
# those without a value in the column go at the end
test_table 'LET G4=0\nsort E0:G4 "+#E"' 'EFG' '0:1|9|4\n1:2|1|6\n2:8|5|2\n3:9|7|1\n4:||0\n6:original||'
# with texts
NAMES='LEFTSTRING M0="zoe"\nLEFTSTRING N0="111"\nLEFTSTRING M1="ana"\nLEFTSTRING M2="luz"\nLEFTSTRING N2="333"'
test_table "$NAMES\nsort M0:N2 \"+\$M\"" 'MN' '0:ana|\n1:luz|333\n2:zoe|111'
test_table "$NAMES\nsort M0:N2 \"+\$M\"\nUNDO" 'MN' '0:zoe|111\n1:ana|\n2:luz|333'
test_table "$NAMES\nsort M0:N2 \"+\$M\"\nUNDO\nREDO" 'MN' '0:ana|\n1:luz|333\n2:zoe|111'
test_table "$NAMES\nsort M0:N4 \"+\$M\"" 'MN' '0:ana|\n1:luz|333\n2:zoe|111'

### hidden rows are not moved, and their content is not lost
HIDDEN='0:2|1|6\n1:1|9|4\n2:8|5|2\n3:9|7|1\n6:original||'
test_table 'hiderow 1\nsort E0:G3 "+#E"' 'EFG' "$HIDDEN"
test_table 'set ignore_hidden=1\nhiderow 1\nsort E0:G3 "+#E"' 'EFG' "$HIDDEN"
test_table 'hiderow 1\nsort E0:G3 "+#E"\nUNDO' 'EFG' "$ORI"'\n6:original||'

### formulas. relative references are adjusted, as if the formula was copied to the new row
F='LET H0=E0*10\nLET H1=E1*10\nLET H2=E2*10\nLET H3=E3*10\n'
test_table "${F}sort E0:H3 \"+#E\"" 'EH' '0:1|E0*10\n1:2|E1*10\n2:8|E2*10\n3:9|E3*10\n6:original|'
test_output "${F}sort E0:H3 \"+#E\"\nRECALC\nGETNUM H0:H3" '10\n20\n80\n90'
test_output "${F}sort E0:H3 \"+#E\"\nUNDO\nRECALC\nGETNUM H0:H3\nGETEXP H0" '80\n10\n90\n20\nE0*10'
test_output "${F}sort E0:H3 \"+#E\"\nUNDO\nREDO\nRECALC\nGETNUM H0:H3\nGETEXP H0" '10\n20\n80\n90\nE0*10'
# ranges in the same row, columns with $, and rows with $
test_table 'LET H0=@sum(E0:G0)\nLET H1=@sum(E1:G1)\nLET H2=@sum($E2:G2)\nLET H3=@max(E3:G3)+$G3\nsort E0:H3 "+#E"' 'H' '0:@sum(E0:G0)\n1:@max(E1:G1)+$G1\n2:@sum(E2:G2)\n3:@sum($E3:G3)'
test_table 'LET H0=E0*$C$10\nLET H1=E1*$C$10\nLET H2=E2*C$10\nLET H3=E3*C$10\nsort E0:H3 "+#E"' 'H' '0:E0*$C$10\n1:E1*C$10\n2:E2*$C$10\n3:E3*C$10'
test_table 'LET H0=E0\nLET H1=E1+E2\nLET H2=E2+@sum(E$0:E2)\nLET H3=E3\nsort E0:H3 "+#E"' 'H' '0:E0+E1\n1:E1\n2:E2\n3:E3+@sum(E$0:E3)'
# text
test_table 'LEFTSTRING M0="z"\nLEFTSTRING N0=M0#"!"\nLEFTSTRING M1="a"\nLEFTSTRING N1=M1#"?"\nsort M0:N1 "+$M"' 'MN' '0:a|M0#?\n1:z|M1#!'
# a row that would be before the first one
test_table 'LET H0=1\nLET H1=E0\nsort E0:H1 "+#E"' 'EH' '0:1|@ref\n1:8|1\n2:9|\n3:2|\n6:original|'
# references to other sheets are not modified
test_output 'NEWSHEET "Sheet2"\nLET A0=100\nLET A1=200\nMOVETOSHEET "Sheet1"\nLET H0={"Sheet2"}!A0\nLET H1={"Sheet2"}!A1\nsort E0:H1 "+#E"\nRECALC\nGETNUM H0:H1' '200\n100'
# what is not in the range is not modified, but its value is updated
test_output 'LET M0=E0*2\nsort E0:G3 "+#E"\nRECALC\nGETEXP M0\nGETNUM M0' 'E0*2\n2'

### invalid criteria. nothing changes
for i in '*#E' '+*E' '+' '+#' '+#Z' '+#E;-#A'; do
    test_table "sort E0:G3 \"$i\"" 'EFG' "$ORI"'\n6:original||'
done

rm -f ${NAME}_out.sc
assert_end ${NAME}
