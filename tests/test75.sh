#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# texts with several lines (\n): column width, row height, and xlsx files. Issue #848. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test75

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# there are texts that are not ascii
export LC_ALL=C.UTF-8
FEATURES=$(../src/sc-im --version 2>&1)

# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im
RC=$XDG_CONFIG_HOME/sc-im/scimrc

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$2" 2>&1 | grep -v '^$\|Interp\|Writing file\|written' || true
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
O=${NAME}_out.sc
X=${NAME}_out.xlsx

# print the sizes of columns and rows of a sheet. the ones of default (width 10, height 1) are not saved
sizes() { grep '^format ' $1 || true; }

# $1 content of the sheet. $2 keys. $3 expected sizes
test_keys() {
    printf '%s\n' "$1" > $F
    keys $F "$2 :w!\x20$O\r :q!\r" > /dev/null
    assert "sizes $O"                                       "$3"
    check_vallog curses
    rm -f $O
}

# $1 content of the sheet. $2 commands. $3 expected sizes
test_run() {
    printf '%s\n' "$1" > $F
    run $F "$2
EXECUTE \"w! $O\"" > /dev/null
    assert "sizes $O"                                       "$3"
    check_vallog
    rm -f $O
}

### aa: the width is the one of the longest line, and the row grows to show all of them
ISSUE='leftstring A0 = "multiline\nlabel\nexample"'
test_keys "$ISSUE" 'aa'                                     'format 0 3'
LARGO='leftstring A0 = "uno\nlargolargolargo\ntres"'
test_keys "$LARGO" 'aa'                                     'format A 15 2 0\nformat 0 3'
test_keys "$LARGO" ':autofit\r'                             'format A 15 2 0\nformat 0 3'
# the ones that are not in the selected columns are not taken into account
test_keys "$LARGO
rightstring B0 = \"a\nb\nc\nd\ne\"
label B2 = \"1234567890123\n1\"" 'aa'                       'format A 15 2 0\nformat 0 3'
test_keys "$LARGO
rightstring B0 = \"a\nb\nc\nd\ne\"
label B2 = \"1234567890123\n1\"" 'vl\n'                    'format A 15 2 0\nformat B 13 2 0\nformat 0 5\nformat 2 2'
# the row does not get smaller
test_keys "format 0 5
$LARGO" 'aa'                                                'format A 15 2 0\nformat 0 5'
# characters that use two columns of the terminal, and padding
test_keys 'leftstring A0 = "ñandú\n日本語日本語x"' 'aa'     'format A 13 2 0\nformat 0 2'
test_keys "$LARGO
pad 2 A0" 'aa'                                              'format A 17 2 0\nformat 0 3'
# texts with just one line are as always
test_keys 'leftstring A0 = "largolargolargo"' 'aa'          'format A 15 2 0'
# undo and redo: both of them
test_keys "$LARGO" 'aa u'                                   ''
test_keys "$LARGO" 'aa u \x12'                              'format A 15 2 0\nformat 0 3'

### when a text is entered the row grows, and the column does not change
test_keys 'let C5 = 1' '<uno\\ndos\r'                       'format 0 2'
test_keys 'let C5 = 1' '>uno\\ndos\\ntres\r'                'format 0 3'
test_keys 'let C5 = 1' '\\uno\\ndos\r'                      'format 0 2'
test_keys 'let C5 = 1' '<uno\\ndos\r u'                     ''
test_keys 'let C5 = 1' '<uno\\ndos\r u \x12'                'format 0 2'
test_run 'let C5 = 1' 'LEFTSTRING B2="a\nb\nc"'             'format 2 3'
test_run 'format 2 4' 'LEFTSTRING B2="a\nb\nc"'             'format 2 4'
test_run 'let C5 = 1' 'LEFTSTRING B2="a\nb"#"\nc"'          'format 2 3'
# the maximum height of a row
test_run 'let C5 = 1' "LEFTSTRING B2=\"$(printf 'a\\n%.0s' $(seq 300))\"" 'format 2 255'
# the height that a sheet has is not changed when it is opened
test_run "$ISSUE" ''                                        ''

### what is shown: asterisks if a line does not fit in the width, or if there are more lines than the height of the row
# $1 content of the sheet. $2 expected output
test_txt() {
    printf '%s\n' "$1" > $F
    assert "eval \$VALGRIND_CMD ../src/sc-im $F --nocurses --nodebug --quit_afterload --export_txt < /dev/null" "$2"
    check_vallog
}
test_txt 'format 0 3
leftstring A0 = "multiline\nlabel\nexample"
leftstring B0 = "x"' 'multiline x         
label               
example             '
# lines with the same width as the column
test_txt 'format 0 2
leftstring A0 = "1234567890\nabcdefghij"
leftstring B0 = "123456789\n日本語日本"' '1234567890123456789 
abcdefghij日本語日本'
# not enough height
test_txt 'format 0 2
leftstring A0 = "a\nb\nc"
leftstring B0 = "x\ny"' '**********x         
          y         '
# a long line continues below if there is enough height, as the texts with one line
test_txt 'format 0 3
leftstring A0 = "123456789012345\nb"
leftstring B0 = "12345678901234567890\nb"' '12345678901234567890
12345     1234567890
b         b         '
test_txt 'format 0 2
leftstring A0 = "123456789012345\nb"' '**********
          '
# each line is aligned
test_txt 'format 0 2
leftstring A0 = "uno\ncuatro"
rightstring B0 = "uno\ncuatro"
label C0 = "tre\ncuatro"' 'uno              uno   tre    
cuatro        cuatro  cuatro  '
# truncate: what does not fit is cut
test_txt 'set truncate
format 0 2
leftstring A0 = "123456789012345\nb"
leftstring B0 = "x"' '1234567890x         
b                   '
# in the screen
printf 'format 0 2\nleftstring A0 = "1234567890\\nabcdefghij"\ngoto A9\n' > $F
keys $F ':q!\r' > ${NAME}_out
assert "grep -a -c '\*\*\*\*' ${NAME}_out"                  '0'
assert "grep -a -o 'abcdefghij' ${NAME}_out | head -1"      'abcdefghij'
check_vallog curses

### xlsx: line breaks are \n in sc-im
if grep -q '^-DXLSX$' <<< "$FEATURES"; then
# $1 xml of the row
xlsx() {
    python3 -c 'import sys, zipfile
ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
z = zipfile.ZipFile("test75_in.xlsx", "w")
z.writestr("xl/workbook.xml", "<workbook %s xmlns:r=\"%s\"><sheets><sheet name=\"S\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>" % (ns, rel))
z.writestr("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"%s/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>" % rel)
z.writestr("xl/worksheets/sheet1.xml", "<worksheet %s><sheetData>%s</sheetData></worksheet>" % (ns, sys.argv[1]))
z.close()' "$1"
}
cell() { echo "<c r=\"$1\" t=\"inlineStr\"><is>$2</is></c>"; }
xlsx "<row r=\"1\">$(cell A1 '<t>uno largo&#10;dos&#10;tres</t>')$(cell B1 '<r><t>rich&#10;</t></r><r><t>text</t></r>')</row>
<row r=\"2\">$(cell A2 '<t>a&#13;&#10;b</t>')$(cell B2 '<t>a&#10;&#10;b&#10;c</t>')</row>
<row r=\"3\">$(cell A3 '<t>one line</t>')<c r=\"B3\" t=\"str\"><f>A1</f><v>x&#10;y</v></c></row>"
assert "run ${NAME}_in.xlsx \$'GETSTRING A0:B2\nEXECUTE \"w! $O\"'; sizes $O" \
       'uno largo\\ndos\\ntres\nrich\\ntext\na\\nb\na\\n\\nb\\nc\none line\nx\\ny\nformat 0 3\nformat 1 4\nformat 2 2'
check_vallog
else echo "$NAME: xlsx import not compiled in. Skipped."; fi

if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
# print the texts of a xlsx file as python shows them, and if their cells have "wrap text", that Excel needs to show the lines
texts() {
    python3 -c 'import sys, zipfile
import xml.etree.ElementTree as ET
m = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
z = zipfile.ZipFile(sys.argv[1])
strings = ["".join(t.text or "" for t in si.iter(m + "t")) for si in ET.fromstring(z.read("xl/sharedStrings.xml"))]
xfs = list(ET.fromstring(z.read("xl/styles.xml")).find(m + "cellXfs"))
for c in ET.fromstring(z.read("xl/worksheets/sheet1.xml")).iter(m + "c"):
    if c.get("t") == "s":
        a = xfs[int(c.get("s", 0))].find(m + "alignment")
        print(c.get("r"), ascii(strings[int(c.find(m + "v").text)]), "wrap" if a is not None and a.get("wrapText") == "1" else "-")' $1
}
printf '%s\n' "$LARGO" 'rightstring B0 = "a\n\nb"' 'label A1 = "one line"' 'let B1 = 5' > $F
assert "run $F 'EXECUTE \"w! $X\"'; texts $X | sed 's/\\\\n/|/g'" "A1 'uno|largolargolargo|tres' wrap\nB1 'a||b' wrap\nA2 'one line' -"
check_vallog
# and sc-im reads the same texts
if grep -q '^-DXLSX$' <<< "$FEATURES"; then
assert "run $X \$'GETSTRING A0:B0\nGETSTRING A1'"           'uno\\nlargolargolargo\\ntres\na\\n\\nb\none line'
check_vallog
fi
else echo "$NAME: xlsx export not compiled in. Skipped."; fi

clean
assert_end ${NAME}
