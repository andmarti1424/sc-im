#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# subtotal, over examples/sc/subtotals.sc (issue 813): values, empty and numeric groups, and undo

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test32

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
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written\|Removed formulas' | sed 's/{"Sheet1"}!//g'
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
    KEYS="$1"$':w! test32_out.sc\n:q!\n'; COLS="$2"
    assert 'keys "$KEYS"; table "$COLS"' "$3"
    check_vallog curses
}

FILE=../examples/sc/subtotals.sc
HEAD='1:barrio|sala|num chicos'
ORI="$HEAD\n2:caballito|A|2\n3:flores|B|4\n4:caballito|B|2\n5:flores|A|6\n6:congreso|A|4\n7:flores|A|3\n8:caballito|B|4\n9:congreso|B|5"

# $1 function. $2, $3 and $4: values
by_a() {
    echo "$HEAD\n2:caballito|A|2\n3:caballito|B|2\n4:caballito|B|4\n5:+$1(caballito)||$2\n6:congreso|A|4\n7:congreso|B|5\n8:+$1(congreso)||$3\n9:flores|B|4\n10:flores|A|6\n11:flores|A|3\n12:+$1(flores)||$4"
}

### the example of the help, and of the issue
SUM="$(by_a @sum 8 9 13)"
test_keys  $'gg0jvlljjjjjjjj:subtotal A @sum C\n' 'ABC' "$SUM"
test_table 'subtotal A1:C9 A "@sum" C'  'ABC' "$SUM"
test_table 'rsubtotal A1:C9 A "@sum" C' 'ABC' "$SUM"
# the data at the right remains in its place
test_table 'subtotal A1:C9 A "@sum" C'  'FG'  '1:sala|num chicos\n2:A|2\n3:B|4\n4:B|2\n5:A|6\n6:A|4\n7:A|3\n8:B|4\n9:B|5'
# all the functions
test_table 'subtotal A1:C9 A "@max" C'    'ABC' "$(by_a @max 4 5 6)"
test_table 'subtotal A1:C9 A "@min" C'    'ABC' "$(by_a @min 2 4 3)"
test_table 'subtotal A1:C9 A "@count" C'  'ABC' "$(by_a @count 3 2 3)"
test_table 'subtotal A1:C9 A "@prod" C'   'ABC' "$(by_a @prod 16 20 72)"
# without the header
test_table 'subtotal A2:C9 A "@sum" C'  'ABC' "$SUM"
# other column
test_table 'subtotal A1:C9 B "@sum" C'  'ABC' "$HEAD\n2:caballito|A|2\n3:flores|A|6\n4:congreso|A|4\n5:flores|A|3\n6:|+@sum(A)|15\n7:flores|B|4\n8:caballito|B|2\n9:caballito|B|4\n10:congreso|B|5\n11:|+@sum(B)|15"
# do it again: the subtotals are replaced
test_table 'subtotal A1:C9 A "@sum" C\nsubtotal A1:C12 A "@sum" C' 'ABC' "$SUM"
test_table 'subtotal A1:C9 A "@sum" C\nsubtotal A1:C12 A "@max" C' 'ABC' "$(by_a @max 4 5 6)"

### empty cells
test_table 'LET A10=\nLET C10=7\nsubtotal A1:C10 A "@sum" C' 'ABC' "$SUM\n13:||7\n14:+@sum()||7"
test_keys  $'gg0jjjjjjjjjjll=7\ngg0jvlljjjjjjjjj:subtotal A @sum C\n' 'ABC' "$SUM\n13:||7\n14:+@sum()||7"
# the group is empty in a row that is not the last one. the row has to be moved as it is
test_keys  $'gg0jjjxgg0jvlljjjjjjjj:subtotal A @sum C\n' 'ABC' "$HEAD\n2:caballito|A|2\n3:caballito|B|2\n4:caballito|B|4\n5:+@sum(caballito)||8\n6:congreso|A|4\n7:congreso|B|5\n8:+@sum(congreso)||9\n9:flores|A|6\n10:flores|A|3\n11:+@sum(flores)||9\n12:|B|4\n13:+@sum()||4"
# without a value to sum, also in the first row
test_keys  $'gg0jjllxgg0jvlljjjjjjjj:subtotal A @sum C\n' 'ABC' "$(by_a @sum 6 9 13 | sed 's/caballito|A|2/caballito|A|/')"
test_table 'LEFTSTRING A10="ana"\nLEFTSTRING B10="C"\nsubtotal A1:C10 A "@sum" C' 'ABC' "$HEAD\n2:ana|C|\n3:+@sum(ana)||0\n4:caballito|A|2\n5:caballito|B|2\n6:caballito|B|4\n7:+@sum(caballito)||8\n8:congreso|A|4\n9:congreso|B|5\n10:+@sum(congreso)||9\n11:flores|B|4\n12:flores|A|6\n13:flores|A|3\n14:+@sum(flores)||13"

### group by numbers. the group is in the last column, too
YEARS='LEFTSTRING D1="year"\nLET D2=2026\nLET D3=2024\nLET D4=2024\nLET D5=2025\nLET D6=2026\nLET D7=2025\nLET D8=1.5\nLET D9=-3\n'
BYYEAR='1:num chicos|year\n2:5|-3\n3:5|+@sum(-3)\n4:4|1.5\n5:4|+@sum(1.5)\n6:4|2024\n7:2|2024\n8:6|+@sum(2024)\n9:6|2025\n10:3|2025\n11:9|+@sum(2025)\n12:2|2026\n13:4|2026\n14:6|+@sum(2026)'
test_table "${YEARS}subtotal A1:D9 D \"@sum\" C" 'CD' "$BYYEAR"
test_table "${YEARS}subtotal A1:D9 D \"@sum\" C\nsubtotal A1:D14 D \"@sum\" C" 'CD' "$BYYEAR"
# numbers, texts and empty cells
test_table 'LEFTSTRING D1="k"\nLET D2=5\nLEFTSTRING D3="x"\nLET D4=5\nLET D6=1\nsubtotal B1:D6 D "@sum" C' 'CD' '1:num chicos|k\n2:4|x\n3:4|+@sum(x)\n4:4|1\n5:4|+@sum(1)\n6:2|5\n7:2|5\n8:4|+@sum(5)\n9:6|\n10:6|+@sum()\n11:3|\n12:4|\n13:5|'

### texts with quotes and backslashes
test_table 'LEFTSTRING A2="a \\"x\\""\nLEFTSTRING A3="a \\"x\\""\nsubtotal A2:C3 A "@sum" C\nLEFTSTRING D9="end"' 'AC' '1:barrio|num chicos\n2:a \\x\\|2\n3:a \\x\\|4\n4:+@sum(a \\x\\)|6\n5:caballito|2\n6:flores|6\n7:congreso|4\n8:flores|3\n9:caballito|4\n10:congreso|5'

### formulas in the range: they refer to their own row after sorting
FORM='LEFTSTRING D1="x10"\nLET D2=C2*10\nLET D3=C3*10\nLET D4=C4*10\nLET D5=C5*10\nLET D6=C6*10\nLET D7=C7*10\nLET D8=C8*10\nLET D9=C9*10\n'
test_table "${FORM}subtotal A1:D9 A \"@sum\" D" 'CD' '1:num chicos|x10\n2:2|C2*10\n3:2|C3*10\n4:4|C4*10\n5:|80\n6:4|C6*10\n7:5|C7*10\n8:|90\n9:4|C9*10\n10:6|C10*10\n11:3|C11*10\n12:|130'

### undo and redo: it is just one change
S='subtotal A1:C9 A "@sum" C'
test_table "$S\nUNDO"             'ABC' "$ORI"
test_table "$S\nUNDO\nREDO"       'ABC' "$SUM"
test_table "$S\nUNDO\nREDO\nUNDO" 'ABC' "$ORI"
test_table "LET C2=20\n$S\nUNDO"  'ABC' "${ORI/caballito|A|2/caballito|A|20}"
test_table "LET C2=20\n$S\nUNDO\nUNDO" 'ABC' "$ORI"
test_table "$S\nLET C2=20\nUNDO"  'ABC' "$SUM"
test_output "$S\nUNDO\nUNDO"      "No UNDO's left."
test_output "$S\nREDO"            "No REDO's left."
test_output "$S\nUNDO\nREDO\nREDO" "No REDO's left."
# a new change after undo
test_table "$S\nUNDO\nLET C2=20\nUNDO" 'ABC' "$ORI"
# two of them
test_table "$S\nsubtotal A1:C12 A \"@max\" C\nUNDO" 'ABC' "$SUM"
test_table "$S\nsubtotal A1:C12 A \"@max\" C\nUNDO\nUNDO" 'ABC' "$ORI"
test_table "$S\nsubtotal A1:C12 A \"@max\" C\nUNDO\nUNDO\nREDO" 'ABC' "$SUM"
test_keys  $'gg0jvlljjjjjjjj:subtotal A @sum C\nu'     'ABC' "$ORI"
test_keys  $'gg0jvlljjjjjjjj:subtotal A @sum C\nu\x12' 'ABC' "$SUM"
test_table "${FORM}subtotal A1:D9 A \"@sum\" D\nUNDO" 'D' '1:x10\n2:C2*10\n3:C3*10\n4:C4*10\n5:C5*10\n6:C6*10\n7:C7*10\n8:C8*10\n9:C9*10'

### invalid parameters. nothing changes
test_table 'subtotal A1:C9 D "@sum" C' 'ABC' "$ORI"
test_table 'subtotal A1:C9 A "@sum" D' 'ABC' "$ORI"

rm -f ${NAME}_out.sc
assert_end ${NAME}
