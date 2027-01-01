#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# errors that were lost in a formula with @sum and other functions, and errors and colors in xlsx files. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test81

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
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)
sys.stdout.buffer.write(out)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}


F=${NAME}_in.sc
### A0 has an error, like #DIV/0! in Excel. it does not matter in which part of the formula it is
# $1 formula. $2 its value
value() {
    printf 'let A0 = 1/0\nlet A1 = 5\nlet A2 = 7\nlet A3 = @ref\nlet B1 = 50\nlet B2 = 70\nlet C0 = %s\n' "$1" > $F
    assert 'run $F "GETNUM C0"'                            "$2"
    check_vallog
}
for f in '@sum(A1:A2)' '@count(A1:A2)' '@avg(A1:A2)' '@prod(A1:A2)' '@stddev(A1:A2)' '@max(A1:A2)' '@min(A1:A2)' \
         '@max(A1,3)' '@min(A1,3)' '@index(A1:A2,1)' '@lookup(A1:A2,5)' '@vlookup(A1:B2,5,1)' '@hlookup(A1:B2,5,1)'; do
    value "A0+$f"                                          'ERROR'
    value "$f+A0"                                          'ERROR'
done
value 'A3+@sum(A1:A2)'                                     'REF'
value '(A0+1)*@sum(A1:A2)'                                 'ERROR'
value '@sum(A1:A2)+@sum(A0:A1)+@sum(A1:A2)'                'ERROR'
value '@sum(A1:A2)+@count(A1:A2)'                          '14'
value '@max(A1:A2)+@max(A1,3)+@vlookup(A1:B2,5,1)'         '62'
# the cells where the condition has an error are not used, as in SUMIF
value '@sum(A0:A2,A0>6)'                                   '7'
value '1+@sum(A0:A2,A0>6)'                                 '8'
value 'A0+@sum(A0:A2,A0>6)'                                'ERROR'
# it is also lost in a text
echo -e 'let A0 = 1/0\nlet A1 = 5\nleftstring C0 = A0#@fmt("%.0f",@sum(A1:A1))' > $F
assert 'run $F "GETSTRING C0\nLET A0=1\nGETSTRING C0"'     'ERROR\n5'
check_vallog

### xlsx files
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES" && grep -q '^-DXLSX$' <<< "$FEATURES"; then
    X=${NAME}_out.xlsx
    # print each cell of the first sheet: its formula, and its value if it is not a text of the file
    cells() {
        python3 -c 'import re, sys, zipfile
d = zipfile.ZipFile(sys.argv[1]).read("xl/worksheets/sheet1.xml").decode()
for ref, attrs, c in re.findall("<c r=\"([A-Z]+[0-9]+)\"([^>]*)>(.*?)</c>", d):
    f, v = re.findall("<f>(.*?)</f>", c), re.findall("<v>(.*?)</v>", c)
    print(ref, *["=" + i for i in f], *(["text"] if "t=\"s\"" in attrs else v))' $1
    }
    echo 'let A0 = 1/0
let A1 = A0+1
let A2 = @ref
let A3 = 5
let A4 = @err
let A5 = A2+1
let A6 = 1/0
fmt A6 "d%Y"
leftstring B0 = A0#"x"
leftstring B1 = A2#"x"
leftstring B2 = "abc"' > $F
    # the errors are not a number nor a text. sc-im does not know which one of the ones of Excel it is: #VALUE!, or #REF!
    assert 'run $F "EXECUTE \"e! xlsx $X\""; cells $X'     'A1 =#VALUE! #VALUE!\nB1 =#VALUE! #VALUE!\nA2 =#VALUE! #VALUE!\nB2 =#REF! #REF!\nA3 =#REF! #REF!\nB3 text\nA4 5\nA5 =#VALUE! #VALUE!\nA6 =#REF! #REF!\nA7 =#VALUE! #VALUE!'
    check_vallog
    # the file can be read again
    for o in "" "--xlsx_readformulas"; do
        assert 'run "$o $X" "GETNUM A0:A6\nGETNUM B0:B1\nGETSTRING B2"'  'ERROR\nERROR\nREF\n5\nERROR\nREF\nERROR\nERROR\nREF\nabc'
        check_vallog
    done
    # with the formulas
    sed -i '/^fmt\|string/d' $F
    assert 'run "--xlsx_readformulas $F" "EXECUTE \"e! xlsx $X\""; cells $X'  'A1 =1/0 #VALUE!\nA2 =A1+1 #VALUE!\nA3 =#REF! #REF!\nA4 5\nA5 =#VALUE! #VALUE!\nA6 =A3+1 #REF!\nA7 =1/0 #VALUE!'
    check_vallog
    for o in "" "--xlsx_readformulas"; do
        assert 'run "$o $X" "GETNUM A0:A6"'                'ERROR\nERROR\nREF\n5\nERROR\nREF\nERROR'
        check_vallog
    done
    assert 'run "--xlsx_readformulas $X" "GETEXP A0:A5"'   '1/0\n{"Sheet1"}!A0+1\n@ref\n@err\n{"Sheet1"}!A2+1'
    check_vallog

    # errors in the formulas that Excel writes
    python3 -c 'import sys, zipfile
f = ["#REF!+1", "A4*#REF!", "#DIV/0!", "1+#N/A", "#NAME?", "#NUM!+A4", "#NULL!", "2*A4"]
rows = "".join("<row r=\"%d\"><c r=\"A%d\" t=\"%s\"><f>%s</f><v>%s</v></c></row>" % (i, i, *("e", s, "#REF!" if "REF" in s else "#N/A"))
       for i, s in enumerate(f[:3], 1)) + "<row r=\"4\"><c r=\"A4\"><v>3</v></c></row>" + \
       "".join("<row r=\"%d\"><c r=\"A%d\"><f>%s</f></c></row>" % (i, i, s) for i, s in enumerate(f[3:], 5))
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("xl/workbook.xml", "<workbook xmlns:r=\"r\"><sheets><sheet name=\"One\" sheetId=\"1\"/></sheets></workbook>")
    z.writestr("xl/worksheets/sheet1.xml", "<worksheet><sheetData>%s</sheetData></worksheet>" % rows)' ${NAME}_in.xlsx
    assert 'run "--xlsx_readformulas ${NAME}_in.xlsx" "GETNUM A0:A8"'  'REF\nREF\nERROR\n3\nERROR\nERROR\nERROR\nERROR\n6'
    check_vallog

    ### colors. they are just used with the interface. the ones that do not have an equivalent in the file are not written
    echo 'define_color "orange" 255 128 0
let A0 = 1
let A1 = 2
let A2 = 3
let A3 = 4
let A4 = 5
cellcolor A0 "fg=RED"
cellcolor A1 "bg=BLUE"
cellcolor A2 "fg=WHITE bg=BLACK"
cellcolor A3 "fg=orange bg=orange"
cellcolor A4 "fg=DEFAULT_COLOR bg=GREEN"' > $F
    rm -f $X
    # print the color of the text and of the background of each cell. - is the one that it has by default
    colors() {
        python3 -c 'import re, sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); s = z.read("xl/styles.xml").decode(); d = z.read("xl/worksheets/sheet1.xml").decode()
color = lambda tag, t: (re.findall("<%s rgb=\"FF(\w+)\"" % tag, t) + ["-"])[0]
fonts = [color("color", f) for f in re.findall("<font>.*?</font>", s)]
fills = [color("fgColor", f) for f in re.findall("<fill>.*?</fill>", s)]
xfs = [(int(a), int(b)) for a, b in re.findall("fontId=\"(\d+)\" fillId=\"(\d+)\"", s.split("<cellXfs")[1])]
for a in re.findall("<c r=\"\w+\"([^>]*)>", d):
    f, b = xfs[int((re.findall("s=\"(\d+)\"", a) + [0])[0])]
    print(fonts[f], fills[b])' $1
    }
    keys $F ":e!\x20xlsx\x20$X\r :q!\r" > /dev/null
    check_vallog curses
    assert 'colors $X'                                     'FF0000 -\n- 0000FF\nFFFFFF 000000\n- -\n- 008000'
else echo "$NAME: xlsx not compiled in. Skipped."; fi

clean
assert_end ${NAME}
