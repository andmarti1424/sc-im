#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# import of xlsx files written by other programs, as pandas and openpyxl (issue 928): dates, errors, texts, and cells without position. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test58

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

FEATURES=$(../src/sc-im --version 2>&1)
if ! grep -q '^-DXLSX$' <<< "$FEATURES"; then echo "$NAME: xlsx import not compiled in. Skipped."; exit 0; fi

# write ${NAME}_in.xlsx. $1 content of sheetData. $2 formats of numbers, one in each line: style 1 is the first one.
# a number is the id of a predefined format. $3 content of sharedStrings
xlsx() {
    python3 -c 'import sys, zipfile
from xml.sax.saxutils import quoteattr
ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
formats = [f for f in sys.argv[3].split("\n") if f]
ids = [int(f) if f.isdigit() else 200 + i for i, f in enumerate(formats)]
custom = "".join("<numFmt numFmtId=\"%d\" formatCode=%s/>" % (n, quoteattr(f)) for n, f in zip(ids, formats) if not f.isdigit())
z = zipfile.ZipFile(sys.argv[1], "w")
z.writestr("xl/workbook.xml", "<workbook " + ns + "><sheets><sheet name=\"S\" sheetId=\"1\"/></sheets></workbook>")
z.writestr("xl/styles.xml", "<styleSheet " + ns + ">" + ("<numFmts>" + custom + "</numFmts>" if custom else "") +
    "<cellStyleXfs><xf numFmtId=\"0\"/></cellStyleXfs><cellXfs><xf numFmtId=\"0\"/>" +
    "".join("<xf numFmtId=\"%d\"/>" % n for n in ids) + "</cellXfs></styleSheet>")
if sys.argv[4]: z.writestr("xl/sharedStrings.xml", "<sst " + ns + ">" + sys.argv[4] + "</sst>")
z.writestr("xl/worksheets/sheet1.xml", "<worksheet " + ns + "><sheetData>" + sys.argv[2] + "</sheetData></worksheet>")
z.close()' ${NAME}_in.xlsx "$1" "$2" "$3"
}

# $1 commands $2 expected
test_xlsx() {
    CMD="$1"
    assert "output ${NAME}_in.xlsx \"\$CMD\"" "$2"
    check_vallog
}

# print what a xlsx has: $1 "texts" or "formats"
show() {
    python3 -c 'import sys, zipfile, xml.etree.ElementTree as e
z = zipfile.ZipFile(sys.argv[1]); n = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
if sys.argv[2] == "texts": print("\n".join("".join(t.text for t in s.iter(n + "t")) for s in e.fromstring(z.read("xl/sharedStrings.xml"))))
else: print("\n".join(sorted(f.get("formatCode") for f in e.fromstring(z.read("xl/styles.xml")).iter(n + "numFmt"))))' $1 $2
}

### issue 928: an empty text
xlsx '<row r="1"><c r="A1" t="inlineStr"><is><t>X</t></is></c></row><row r="2"><c r="A2" t="n"><v>1</v></c><c r="B2" t="inlineStr"></c></row><row r="3"><c r="A3" t="inlineStr"><is></is></c><c r="B3" t="inlineStr"><is><t/></is></c><c r="C3" t="s"/><c r="D3"/><c r="E3"><v/></c><c r="F3"><f/><v/></c><c r="G3" t="n"><v>2</v></c></row>'
test_xlsx 'GETSTRING A0\nGETNUM A1\nGETNUM G2'      'X\n1\n2'

### cells and rows without position: they are after the previous one
xlsx '<row><c><v>1</v></c><c t="inlineStr"><is><t>b</t></is></c></row><row><c><v>2</v></c><c r="D2"><v>3</v></c><c><v>4</v></c></row><row r="5"><c><v>5</v></c></row><row><c r="C6"><v>6</v></c></row>'
test_xlsx 'GETNUM A0\nGETSTRING B0\nGETNUM A1\nGETNUM D1:E1\nGETNUM A4\nGETNUM C5'   '1\nb\n2\n3\n4\n5\n6'

### dates and times. they are shown as Excel and LibreOffice do: d, m and h have one digit if there is no need of two
# $1 format $2 how it is shown $3 number. 45296.75 is 2024-01-05 18:00
test_date() {
    xlsx "<row r=\"1\"><c r=\"A1\" s=\"1\"><v>${3-45296.75}</v></c></row>" "$1"
    assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.xlsx --nocurses --nodebug --quit_afterload --export_csv < /dev/null 2> /dev/null | grep ." "$2"
    check_vallog
}
export LC_ALL=C
test_date 'yyyy-mm-dd'                      '2024-01-05'
test_date 'YYYY-MM-DD HH:MM:SS'             '2024-01-05 18:00:00'
test_date 'yyyy-mm-dd h:mm:ss'              '2024-01-05 18:00:00'
test_date 'yyyy-mm-dd h:mm:ss'              '2024-01-05 6:00:00'        45296.25
test_date 'dd/mm/yyyy'                      '05/01/2024'
test_date 'd/m/yyyy'                        '5/1/2024'
test_date 'd/m/yyyy'                        '20/11/2024'                45616
test_date 'm/d/yy'                          '1/5/24'
test_date 'dd/mm/yyyy hh:mm'                '05/01/2024 18:00'
test_date 'd-mmm-yy'                        '5-Jan-24'
test_date 'd-mmm-yy'                        '20-Nov-24'                 45616
test_date '[$-409]d\-mmmm\-yyyy;@'          '5-January-2024'
test_date 'dddd, mmm d'                     '"Friday, Jan 5"'
test_date 'yyyy"-W"mm'                      '2024-W01'
test_date 'dd.mm.yyyy'                      '05.01.2024'
test_date 'mmmm yyyy'                       'January 2024'
test_date 'h:mm AM/PM'                      '6:00 PM'
test_date 'hh:mm AM/PM'                     '06:00 PM'
test_date 'h:mm AM/PM'                      '12:00 AM'                  45616
test_date 'hh:mm:ss'                        '18:00:00'
test_date 'hh:mm:ss'                        '06:00:00'                  45296.25
test_date 'h:mm:ss'                         '6:00:00'                   45296.25
test_date 'mm:ss'                           '00:00'
# predefined formats. 14 and 22 are the ones of the regional settings: here they are always dd/mm/yyyy
test_date '14'                              '05/01/2024'
test_date '15'                              '5-Jan-24'
test_date '16'                              '5-Jan'
test_date '17'                              'Jan-24'
test_date '18'                              '6:00 PM'
test_date '19'                              '6:00:00 PM'
test_date '20'                              '18:00'
test_date '20'                              '6:00'                      45296.25
test_date '21'                              '6:00:00'                   45296.25
test_date '22'                              '05/01/2024 18:00'
test_date '22'                              '05/01/2024 6:00'           45296.25
test_date '45'                              '00:00'
# not supported: the parts of a second (Excel shows 18:00:00.000)
test_date 'hh:mm:ss.000'                    '18:00:00'
# these are numbers
for f in 0 2 General '0.00 "days"' '#,##0.00;[Red]-#,##0.00' '0.00E+00' '[Blue]0.00' '0.00\d' '0.00_d' '0.00*y' '@' '$#,##0.00'; do
    test_date "$f"                          '45296.75'
done
# not supported: times of more than one day (Excel shows 1087122:00:00). the number of days is imported
for f in '[h]:mm:ss' 46; do
    test_date "$f"                          '45296.75'
done
# the column is wide enough to show them
xlsx '<row r="1"><c r="A1" s="1"><v>45296.75</v></c><c r="B1" s="2"><v>45296</v></c></row>' "$(printf 'yyyy-mm-dd hh:mm:ss\ndddd d mmmm yyyy')"
LC_ALL=C keys ${NAME}_in.xlsx '' ':w!\x20'${NAME}'_out.sc\n :q!\n' '' > /dev/null
assert "grep -h '^format' ${NAME}_out.sc" 'format A 19 2 0\nformat B 21 2 0'
check_vallog curses
rm -f ${NAME}_out.sc
# the time is kept, and the format too when it is saved
xlsx '<row r="1"><c r="A1" s="1"><v>45296.75</v></c><c r="B1" s="2"><v>45296</v></c><c r="C1" s="3"><v>0.5</v></c><c r="D1" s="1"><f>B1</f><v>45296.5</v></c></row>' "$(printf 'yyyy-mm-dd hh:mm:ss\ndd/mm/yyyy\nh:mm AM/PM')"
assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.xlsx --nocurses --nodebug --quit_afterload --export_csv < /dev/null 2> /dev/null | grep ." '2024-01-05 18:00:00,05/01/2024,12:00 PM,2024-01-05 12:00:00'
check_vallog
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
    output ${NAME}_in.xlsx "EXECUTE \"w! ${NAME}_out.xlsx\"" > /dev/null
    assert "show ${NAME}_out.xlsx formats"  'dd/mm/yyyy\nh:mm AM/PM\nyyyy-mm-dd hh:mm:ss'
    assert "$VALGRIND_CMD ../src/sc-im ${NAME}_out.xlsx --nocurses --nodebug --quit_afterload --export_csv < /dev/null 2> /dev/null | grep ." '2024-01-05 18:00:00,05/01/2024,12:00 PM,2024-01-05 12:00:00'
    check_vallog
    rm -f ${NAME}_out.xlsx
fi
unset LC_ALL

### errors
xlsx '<row r="1"><c r="A1" t="e"><v>#N/A</v></c><c r="B1" t="e"><f>1/0</f><v>#DIV/0!</v></c><c r="C1" t="e"><v>#REF!</v></c><c r="D1"><v>4</v></c></row>'
test_xlsx 'GETNUM A0:D0\nLET E0=A0+1\nLET F0=D0+1\nRECALC\nGETNUM E0:F0'      'ERROR\nERROR\nREF\n4\nERROR\n5'

### texts with several formats: they have many parts. the phonetic ones are not part of the text
xlsx '<row r="1"><c r="A1" t="s"><v>1</v></c><c r="B1" t="s"><v>0</v></c><c r="C1" t="inlineStr"><is><r><rPr><b/></rPr><t>ne</t></r><r><t xml:space="preserve">gro y</t></r><r><t xml:space="preserve"> </t></r><r><t>blanco</t></r></is></c><c r="D1" t="s"><v>2</v></c><c r="E1" t="s"><v>9</v></c></row>' '' '<si><t>uno</t></si><si><r><rPr><b/></rPr><t>ne</t></r><r><t>gro</t></r></si><si><t>kan</t><rPh sb="0" eb="1"><t>xx</t></rPh></si>'
test_xlsx 'GETSTRING A0:D0'                 'negro\nuno\nnegro y blanco\nkan'

### long texts, and texts with quotes and other characters
X=$(printf 'x%.0s' $(seq 5000))
xlsx "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"inlineStr\"><is><t>$X</t></is></c><c r=\"C1\" t=\"s\"><v>1</v></c><c r=\"D1\" t=\"inlineStr\"><is><t>\"</t></is></c><c r=\"E1\" t=\"inlineStr\"><is><t>c:\\x\\</t></is></c><c r=\"F1\" t=\"inlineStr\"><is><t>&lt;a&gt; &amp; 100%s</t></is></c></row>" '' "<si><t>$X</t></si><si><t>dijo \"hola\"</t></si>"
test_xlsx 'GETSTRING A0:F0'                 "$X\n$X\ndijo \"hola\"\n\"\nc:\\\\x\\\\\n<a> & 100%s"
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
    output ${NAME}_in.xlsx "EXECUTE \"w! ${NAME}_out.xlsx\"" > /dev/null
    assert "show ${NAME}_out.xlsx texts"    "$X\ndijo \"hola\"\n\"\nc:\\\\x\\\\\n<a> & 100%s"
    check_vallog
    rm -f ${NAME}_out.xlsx
fi

### numbers
xlsx '<row r="1"><c r="A1"><v>1E-20</v></c><c r="B1"><v>-3.2e-300</v></c><c r="C1"><v>0.1</v></c><c r="D1"><v>123456789012345</v></c><c r="E1"><v>1.5E+20</v></c><c r="F1"><v>0.30000000000000004</v></c><c r="G1"><v>-7</v></c><c r="H1" t="b"><v>1</v></c><c r="I1" t="b"><v>0</v></c></row>'
test_xlsx 'GETNUM A0:I0'                    '1e-20\n-3.2e-300\n0.1\n123456789012345\n1.5e+20\n0.3\n-7\n1\n0'

### results of formulas
F='<row r="1"><c r="A1"><v>2</v></c><c r="B1"><f>A1*3</f><v>6</v></c><c r="C1" t="str"><f>A1&amp;"x"</f><v>2x</v></c><c r="D1"><f>SUM(A1:B1)</f><v></v></c><c r="E1" t="str"><f>"a"</f><v></v></c><c r="F1" t="b"><f>A1=2</f><v>1</v></c></row>'
xlsx "$F"
test_xlsx 'GETNUM A0:B0\nGETSTRING C0\nGETNUM D0\nGETNUM F0' '2\n6\n2x\n8\n1'
test_xlsx 'GETEXP B0\nGETEXP D0'            '@sum({"S"}!A0:{"S"}!B0)'
assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.xlsx --xlsx_readformulas --nocurses --nodebug --quit_afterload <<< \$'GETEXP B0\nGETSTRING C0\nGETNUM B0' 2>&1 | grep -v 'Interp\|^$'" '{"S"}!A0*3\n2x\n6'
check_vallog

rm -f ${NAME}_in.xlsx ${NAME}_cmds
assert_end ${NAME}
