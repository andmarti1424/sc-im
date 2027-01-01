#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# formulas with a sheet that does not exist, and markdown files with many columns. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test87

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
FEATURES=$(../src/sc-im --version 2>&1)

# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im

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
# $1 file. $2 commands. Without the interface
run() {
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$(echo -e "$2")" 2>&1 | grep -v '^$\|Interp\|Writing file\|^Change: \|^Config variable\|^loading line' || true
}

# $1 file. $2 keys, separated by a space. With the interface, in a terminal that can change its colors
keys() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.5)[0]:
        if keys and (b"NORMAL" in out or b"Warning" in out): os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)
sys.stdout.buffer.write(out)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}



F=${NAME}_in.sc
O=${NAME}_out
# $1 commands. $2 expected
script() {
    CMD=$1
    assert 'run $F "$CMD"'                                 "$2"
    check_vallog
}
# $1 the line that has a sheet that does not exist
no() { echo "Sheet \"${2:-Nope}\" does not exist: $1"; }

SHEETS='newsheet "One"
newsheet "My sheet"
movetosheet "My sheet"
let A0 = 100
let A1 = 200
movetosheet "One"
let A0 = 7
let A1 = 8
let B0 = 9'
echo "$SHEETS" > $F

### the formula is not entered, and what was in the cell remains. it pointed to the current sheet
for f in '{"Nope"}!A0+1' '1+{"Nope"}!A0' '{"Nope"}!$A$0' '{"Nope"}!$A0' '{"Nope"}!A$0' '@sum({"Nope"}!A0:A1)' '@sum({"Nope"}!A0:{"Nope"}!A1)' \
         '{"My sheet"}!A0+{"Nope"}!A0' '@slen({"Nope"}!A0)'; do
    script "LET B0=$f\nGETNUM B0\nGETEXP B0"               "$(no "let B0=$f")\n9"
done
script 'LET B0={"my sheet"}!A0\nGETNUM B0'                 "$(no 'let B0={"my sheet"}!A0' 'my sheet')\n9"
script 'RIGHTSTRING C0={"Nope"}!A0#"x"\nGETSTRING C0'      "$(no 'rightstring C0={"Nope"}!A0#"x"')"
# nothing is added to the list of changes
script 'LET A0=5\nLET B0={"Nope"}!A0\nUNDO\nGETNUM A0:B0'  "$(no 'let B0={"Nope"}!A0')\n7\n9"
# other commands
script 'GETNUM {"Nope"}!A0\nGETNUM A0'                     "$(no 'getnum {"Nope"}!A0')\n7"
# @evaluate
script 'RIGHTSTRING C0="{\"Nope\"}!A0+1"\nLET B0=@evaluate(C0)\nGETNUM B0'  "$(no 'eval {"Nope"}!A0+1')\nERROR"
script 'RIGHTSTRING C0="{\"My sheet\"}!A0+1"\nLET B0=@evaluate(C0)\nGETNUM B0'  '101'

### sheets that exist, and texts that look like one
script 'LET B0={"My sheet"}!A0+1\nGETNUM B0\nGETEXP B0'    '101\n{"My sheet"}!A0+1'
script 'LET B0=@sum({"My sheet"}!A0:A1)\nGETNUM B0'        '300'
script 'LET B0={"One"}!A0*2\nGETNUM B0'                    '14'
script 'GETNUM {"My sheet"}!A0'                            '100'
script 'RIGHTSTRING C0="see {\"Nope\"}!A0"\nGETSTRING C0'  'see {"Nope"}!A0'
script 'RIGHTSTRING C0="a\" {\"Nope\"}!A0"#"b"\nGETSTRING C0'  'a" {"Nope"}!A0b'
script 'RIGHTSTRING C0="{x}!"\nGETSTRING C0'               '{x}!'

### a file. the rest of it is loaded
cat > $F <<X
$SHEETS
let B1 = {"Nope"}!A0+1
let B2 = {"My sheet"}!A0+1
let B3 = {"Later"}!A0+1
newsheet "Later"
movetosheet "One"
let B4 = 4
X
script 'GETNUM B2\nGETNUM B4\nGETEXP B0:B3'                "$(no 'let B1 = {"Nope"}!A0+1')\n$(no 'let B3 = {"Later"}!A0+1' Later)\n101\n4\n{\"My sheet\"}!A0+1"

### with the interface
echo "$SHEETS" > $F
assert 'keys $F "={\"Nope\"}!A0\r :q!\r" | grep -aqF "Sheet \"Nope\" does not exist" && echo shown'  'shown'
check_vallog curses

### xlsx. it is a reference that does not exist, as #REF! in Excel
if grep -q '^-DXLSX$' <<< "$FEATURES"; then
    python3 -c 'import sys, zipfile
cells = ["<v>5</v>", "<f>Nope!A1+1</f><v>42</v>", "<f>SUM(Nope!A1:A2)</f><v>42</v>", "<f>Two!A1+1</f><v>8</v>"]
rows = lambda cells: "".join("<row r=\"%d\"><c r=\"A%d\">%s</c></row>" % (i, i, c) for i, c in enumerate(cells, 1))
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("xl/workbook.xml", "<workbook xmlns:r=\"r\"><sheets><sheet name=\"One\" sheetId=\"1\"/><sheet name=\"Two\" sheetId=\"2\"/></sheets></workbook>")
    z.writestr("xl/worksheets/sheet1.xml", "<worksheet><sheetData>%s</sheetData></worksheet>" % rows(cells))
    z.writestr("xl/worksheets/sheet2.xml", "<worksheet><sheetData>%s</sheetData></worksheet>" % rows(["<v>7</v>"]))' ${NAME}_in.xlsx
    assert 'run "--xlsx_readformulas ${NAME}_in.xlsx" "MOVETOSHEET \"One\"\nGETNUM A0:A3"'  '5\nREF\nREF\n8'
    check_vallog
else echo "$NAME: xlsx not compiled in. Skipped."; fi

### markdown files. with 80 columns or more, sc-im ended
# $1 columns. $2 width of the first one
sheet() {
    python3 -c 'import sys
def col(c): return (chr(64 + c // 26) if c > 25 else "") + chr(65 + c % 26)
n = int(sys.argv[1])
print("format A %s 2 0" % sys.argv[2])
for r in 0, 1:
    for c in range(n): print("let %s%d = %d" % (col(c), r, r * 1000 + c))' $1 ${2:-10} > $F
}
# print the number of lines and columns, if the second line has just the borders, with the width of the other ones, and the last number
table() {
    python3 -c 'import re, sys
t = open(sys.argv[1]).read().splitlines()
cells = [l.split("|")[1:-1] for l in t]
print(len(t), *sorted({len(c) for c in cells}), all(re.fullmatch("-+:", c) for c in cells[1]),
      [len(c) for c in cells[0]] == [len(c) for c in cells[1]], cells[-1][-1].strip())' $1
}
for n in 1 78 79 80 81 200 702; do
    sheet $n
    assert 'rm -f $O.md; run $F "EXECUTE \"e! mkd $O.md\"" > /dev/null; table $O.md'  "3 $n True True $((1000 + n - 1)).00"
    check_vallog
done
sheet 3 500
assert 'rm -f $O.md; run $F "EXECUTE \"e! mkd $O.md\"" > /dev/null; table $O.md'  '3 3 True True 1002.00'
check_vallog
# it can be loaded again
sheet 702
rm -f $O.md; run $F "EXECUTE \"e! mkd $O.md\"" > /dev/null
check_vallog
assert 'run $O.md "GETNUM A0\nGETNUM ZZ0:ZZ1"'             '0\n701\n1701'
check_vallog
# a range that does not start in the first row also has its header
printf 'let A0 = 1\nlet A3 = 3\nlet B3 = 4\nlet A4 = 5\nleftstring B4 = "x"\ngoto A3\n' > $F
assert 'keys $F "v l j :e!\x20mkd\x20$O.md\r :q!\r" > /dev/null; cat $O.md'  '|       3.00 |       4.00 |\n|-----------:|-----------:|\n|       5.00 | x          |'
check_vallog curses

clean
assert_end ${NAME}
