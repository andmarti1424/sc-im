#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# files with more rows or columns than the ones that sc-im can have: 65536 and 702. Issue #908. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test80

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$(echo -e "$2")" 2>&1 | grep -v '^$\|Interp\|Writing file\|written\|^Change: \|^Config variable\|^loading line' || true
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


# $1 name of the file. $2 rows. $3 columns. $4 rows that are added after them, without values, and $5 columns.
# the first row has the number of each column. the first column has just the number of its row in the first, the
# second and the last two ones. The format depends on the extension
new_file() {
    python3 -c 'import sys, zipfile
name, rows, cols, more_rows, more_cols = sys.argv[1], *map(int, sys.argv[2:])
def col(c): return (col((c - 1) // 26) if c > 26 else "") + chr(65 + (c - 1) % 26)
cells = {(1, c): c for c in range(1, cols + 1)}
cells.update({(r, 1): r for r in (2, rows - 1, rows) if r > 0})
ext = name.split(".")[-1]
if ext == "xlsx":
    cells.update({(rows + 1, 1): None, (1, cols + 1): None} if more_rows else {})
    data = ""
    for r in sorted({r for r, c in cells}):
        data += "<row r=\"%d\">" % r + "".join("<c r=\"%s%d\">%s</c>" % (col(c), r, "" if v is None else "<v>%d</v>" % v)
                for (r2, c), v in sorted(cells.items()) if r2 == r) + "</row>"
    with zipfile.ZipFile(name, "w") as z:
        z.writestr("xl/workbook.xml", "<workbook xmlns:r=\"r\"><sheets><sheet name=\"One\" sheetId=\"1\"/></sheets></workbook>")
        z.writestr("xl/worksheets/sheet1.xml", "<worksheet><sheetData>%s</sheetData></worksheet>" % data)
elif ext == "sc":
    open(name, "w").write("".join("let %s%d = %d\n" % (col(c), r - 1, v) for (r, c), v in sorted(cells.items())) + "goto A0\n")
elif ext == "md":
    lines = ["|" + "|".join(str(cells.get((r, c), " ")) for c in range(1, (cols if r == 1 else 1) + 1)) + "|" for r in range(1, rows + 1)]
    lines.insert(1, "|" + "|".join(["---"] * cols) + "|")
    open(name, "w").write("\n".join(lines) + "\n")
else:
    d = "\t" if ext == "tsv" else ","
    lines = [d.join(str(cells.get((r, c), "")) for c in range(1, (cols if r == 1 else 1) + 1)) for r in range(1, rows + 1)]
    lines[0] += d * more_cols
    open(name, "w").write("\n".join(lines + [""] * more_rows) + "\n")' $1 $2 $3 ${4:-0} ${5:-0}
}
# $1 file. $2 commands. $3 expected
loaded() {
    FILE=$1; CMD=$2
    assert 'run $FILE "$CMD"'                              "$3"
    check_vallog
}
ROWS="Warning: the file has 65537 rows, and just the first 65536 were loaded"
COLS="Warning: the file has 710 columns, and just the first 702 were loaded"

### rows. the limit is the one of the documentation: 65536, from 0 to 65535
for ext in csv tsv sc md; do
    F=${NAME}_in.$ext
    new_file $F 65536 1
    loaded $F 'GETNUM A0:A1\nGETNUM A65534:A65535'         '1\n2\n65535\n65536'
    # the rows that are loaded are not changed by the other ones
    new_file $F 65537 1
    loaded $F 'GETNUM A0:A1\nGETNUM A65535'                "$ROWS\n1\n2\n65536"
done
F=${NAME}_in.csv
new_file $F 200000 1
loaded $F 'GETNUM A0:A1'                                   'Warning: the file has 200000 rows, and just the first 65536 were loaded\n1\n2'
# the rows that have no values are not lost
new_file $F 65536 1 100
loaded $F 'GETNUM A65535'                                  '65536'

### columns: 702, from A to ZZ
for ext in csv tsv md; do
    F=${NAME}_in.$ext
    new_file $F 3 702
    loaded $F 'GETNUM A0:A2\nGETNUM ZY0:ZZ0'               '1\n2\n3\n701\n702'
    # the rows after the one that has too many columns are also loaded
    new_file $F 3 710
    loaded $F 'GETNUM A0:A2\nGETNUM ZY0:ZZ0'               "$COLS\n1\n2\n3\n701\n702"
done
F=${NAME}_in.csv
new_file $F 3 702 0 20
loaded $F 'GETNUM A0:A2\nGETNUM ZZ0'                       '1\n2\n3\n702'
new_file $F 3 703
loaded $F 'GETNUM A0:A2\nGETNUM ZZ0'                       'Warning: the file has 703 columns, and just the first 702 were loaded\n1\n2\n3\n702'

### both
new_file $F 70000 800
loaded $F 'GETNUM A0:A1\nGETNUM ZZ0'                       'Warning: the file has 70000 rows and 800 columns, and just the first 65536 rows and 702 columns were loaded\n1\n2\n702'

### texts and other commands of a sc file. there is just one warning
F=${NAME}_in.sc
echo 'let A65535 = 7
leftstring B65535 = "last"
leftstring A65536 = "a"
rightstring B69999 = "b"
label A65540 = "c"
let C65536 = A65535+1
fmt C65536 "0.00"
goto A65536' > $F
loaded $F 'GETNUM A65535\nGETSTRING B65535'                'Warning: the file has 70000 rows, and just the first 65536 were loaded\n7\nlast'

### xlsx. the first row of Excel is removed after the load, so there is one less
if grep -q '^-DXLSX$' <<< "$FEATURES"; then
    F=${NAME}_in.xlsx
    new_file $F 65535 702
    loaded $F 'GETNUM A0:A1\nGETNUM ZZ0\nGETNUM A65533:A65534'  '1\n2\n702\n65534\n65535'
    # cells without a value
    new_file $F 65535 702 1 1
    loaded $F 'GETNUM A0:A1\nGETNUM ZZ0\nGETNUM A65533:A65534'  '1\n2\n702\n65534\n65535'
    new_file $F 65536 702
    loaded $F 'GETNUM A0:A1\nGETNUM A65534'                'Warning: the file has 65536 rows, and just the first 65535 were loaded\n1\n2\n65535'
    new_file $F 3 710
    loaded $F 'GETNUM A0:A2\nGETNUM ZY0:ZZ0'               "$COLS\n1\n2\n3\n701\n702"
    # the limits of Excel
    new_file $F 1048576 16384
    loaded $F 'GETNUM A0:A1\nGETNUM ZZ0'                   'Warning: the file has 1048576 rows and 16384 columns, and just the first 65535 rows and 702 columns were loaded\n1\n2\n702'
else echo "$NAME: xlsx not compiled in. Skipped."; fi

### delete a row if the last one of the table is used: 99 in a new sheet, and it is what is done when a xlsx file is loaded
F=${NAME}_in.sc
echo -e 'let A0 = 1\nlet A1 = 2\nlet A99 = 3\nlet B0 = A99' > $F
loaded $F 'DELETEROW 0\nGETNUM A0\nGETNUM A97:A99'          '2\n3'
loaded $F 'DELETEROW 1\nGETNUM A97:B99\nGETEXP B0\nUNDO\nGETNUM A99\nGETNUM B0'  '3\n{"Sheet1"}!A98\n3\n3'

### with the interface, it waits for a key, as with the other errors of a load
F=${NAME}_in.csv
new_file $F 3 710
assert 'keys $F "\x20 :q!\r" | grep -ac "$COLS"'           '1'
check_vallog curses
new_file $F 3 702
assert 'keys $F ":q!\r" | grep -ac Warning || true'        '0'
check_vallog curses

clean
assert_end ${NAME}
