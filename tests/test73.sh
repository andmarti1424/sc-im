#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# formulas that use other sheets, in xlsx files: 'Other sheet'!A1. Both writing and reading them. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test73

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}

# $1 arguments. $2 commands sent with a pipe. Print the messages, and the exit status if it is not 0
run() {
    eval "$VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload" <<< "$2" 2>&1 | grep -v '^$\|Interp'
    [ ${PIPESTATUS[0]} == 0 ] || echo "exit with error"
}

# print the formulas of a sheet of a xlsx file, with their results. $1 file. $2 name of the sheet
formulas() {
    python3 -c 'import sys, zipfile
import xml.etree.ElementTree as ET
m = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
z = zipfile.ZipFile(sys.argv[1])
names = [s.get("name") for s in ET.fromstring(z.read("xl/workbook.xml")).iter(m + "sheet")]
for c in ET.fromstring(z.read("xl/worksheets/sheet%d.xml" % (names.index(sys.argv[2]) + 1))).iter(m + "c"):
    if c.find(m + "f") is not None:
        sys.stdout.buffer.write(("%s =%s %s\n" % (c.get("r"), c.find(m + "f").text, c.find(m + "v").text)).encode("utf-8"))' "$1" "$2"
}

# write a xlsx file as other programs do. $1 file. Each one of the others is "sheet|cell|formula|result"
# (no result: it was not saved. no formula: a number)
xlsx() {
    python3 -c 'import sys, zipfile
from xml.sax.saxutils import escape, quoteattr
sheets = {}
for arg in sys.argv[2:]:
    sheet, cell, formula, result = arg.split("|")
    sheets.setdefault(sheet, []).append("<row r=\"%s\"><c r=\"%s\">%s%s</c></row>" % (cell[1:], cell,
        "<f>%s</f>" % escape(formula) if formula else "", "<v>%s</v>" % result if result else ""))
ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
z = zipfile.ZipFile(sys.argv[1], "w")
z.writestr("xl/workbook.xml", "<workbook %s xmlns:r=\"%s\"><sheets>%s</sheets></workbook>" % (ns, rel,
    "".join("<sheet name=%s sheetId=\"%d\" r:id=\"rId%d\"/>" % (quoteattr(s), n, n) for n, s in enumerate(sheets, 1))))
z.writestr("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">%s</Relationships>" %
    "".join("<Relationship Id=\"rId%d\" Type=\"%s/worksheet\" Target=\"worksheets/sheet%d.xml\"/>" % (n, rel, n) for n in range(1, len(sheets) + 1)))
for n, rows in enumerate(sheets.values(), 1):
    z.writestr("xl/worksheets/sheet%d.xml" % n, "<worksheet %s><sheetData>%s</sheetData></worksheet>" % (ns, "".join(rows)))
z.close()' "$@"
}

F=${NAME}_out.xlsx
rm -f ${NAME}_out*

FEATURES=$(../src/sc-im --version 2>&1)
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
### export. The rows of Excel begin with 1, and the ones of sc-im with 0.
### The name of the sheet goes between quotes if it has something that is not a letter, or if it could be other thing.
### A quote in the name is written twice. The second end of a range has not the name.
assert "run '${NAME}.sc --xlsx_readformulas --export_xlsx=$F' ''; formulas $F Two" "\
A1 =ONE!A1+1 6
B1 =A1+ONE!A1 11
A2 ='My sheet'!B2*2 14
B2 =A1*2 12
A3 ='it''s'!A1 30
B3 =sum(A1:A2) 20
A4 ='2020'!A1 40
B4 =\$A\$1-A2 -8
A5 ='AB12'!A1 50
A6 ='a-b'!A1 60
A7 ='RC'!A1 70
A8 ='Año'!A1 80
A9 =ONE!\$A\$2+ONE!\$A3+ONE!A\$1 35
A10 =sum(ONE!A1:A3) 35
A11 =max('My sheet'!A1:C6)+ONE!A1 12
A12 =Last!A1*2 6"
check_vallog
assert "formulas $F ONE"                                    'B1 =Last!A1+1 4'

### sc-im reads what it wrote, and the formulas are the same ones
ALL='GETNUM A0:A11\nGETNUM B0:B3\nGETEXP A0:A11'
VALUES='6\n14\n30\n40\n50\n60\n70\n80\n35\n35\n12\n6\n11\n12\n20\n-8'
FORMULAS='{"ONE"}!A0+1\n{"My sheet"}!B1*2\n{"it'"'"'s"}!A0\n{"2020"}!A0\n{"AB12"}!A0\n{"a-b"}!A0\n{"RC"}!A0\n{"Año"}!A0'
FORMULAS="$FORMULAS"'\n{"ONE"}!$A$1+{"ONE"}!$A2+{"ONE"}!A$0\n@sum({"ONE"}!A0:{"ONE"}!A2)\n@max({"My sheet"}!A0:{"My sheet"}!C5)+{"ONE"}!A0\n{"Last"}!A0*2'
CMD="$(echo -e 'MOVETOSHEET "Two"\n'"$ALL")"
if grep -q '^-DXLSX$' <<< "$FEATURES"; then
assert 'run "$F --xlsx_readformulas" "$CMD"'                "$VALUES\n$FORMULAS"
check_vallog
# they are formulas: they are recalculated
assert "run '$F --xlsx_readformulas' \$'MOVETOSHEET \"ONE\"\nLET A0=6\nMOVETOSHEET \"Last\"\nLET A0=4\nMOVETOSHEET \"Two\"\nRECALC\nGETNUM A0\nGETNUM A9\nGETNUM A11\nMOVETOSHEET \"ONE\"\nGETNUM B0'" '7\n36\n8\n5'
check_vallog
fi
rm -f $F

### the sheets do not change when they are exported
assert "run '${NAME}.sc --xlsx_readformulas' \$'EXECUTE \"w! $F\"\nMOVETOSHEET \"Two\"\nGETNUM A0:A11\nGETEXP A0:A11\nMOVETOSHEET \"ONE\"\nGETNUM A0:A2' | grep -v written" \
       "$(echo -e "$VALUES" | head -12)\n$FORMULAS\n5\n10\n20"
check_vallog
rm -f $F

### names of cells and ranges: Excel does not know them, so the cells are written
cat > ${NAME}_out.sc <<'EOF'
newsheet "ONE"
let A0 = 5
let A1 = 6
define "tax" A1
define "all" A0:A1
let B0 = tax*2
let B1 = @sum(all)
EOF
assert "run '${NAME}_out.sc --xlsx_readformulas --export_xlsx=$F' ''; formulas $F ONE" 'B1 =A2*2 12\nB2 =sum(A1:A2) 11'
check_vallog
rm -f $F

### a sheet that uses the last row
echo -e 'newsheet "ONE"\nlet A65535 = 7\nnewsheet "Two"\nlet A0 = {"ONE"}!A65535+1' > ${NAME}_out.sc
assert "run '${NAME}_out.sc --xlsx_readformulas --export_xlsx=$F' \$'MOVETOSHEET \"ONE\"'; formulas $F Two" 'A1 =ONE!A65536+1 8'
check_vallog
rm -f $F

### names of sheets that Excel does not allow: []:*?/\, more than 31 characters, or the same name with other case
LONG=$(printf 'x%.0s' $(seq 32))
for SHEET in 'a/b' 'a?b' 'a*b' 'a:b' 'a[b' $LONG 'one'; do
    echo -e "newsheet \"ONE\"\nlet A0 = 1\nnewsheet \"$SHEET\"\nlet A0 = 2" > ${NAME}_out.sc
    echo 'other content' > $F
    assert "run '${NAME}_out.sc --export_xlsx=$F' ''; cat $F" "The name of the sheet \"$SHEET\" is not valid in xlsx files\nCould not write file \"$F\"\nexit with error\nother content"
    check_vallog
    rm $F
    assert "run '${NAME}_out.sc --export_xlsx=$F' '' > /dev/null; ls $F 2> /dev/null" ''
done
rm -f ${NAME}_vallog
# 31 is right
echo -e "newsheet \"${LONG:1}\"\nlet A0 = 1\nnewsheet \"b\"\nlet A0 = {\"${LONG:1}\"}!A0" > ${NAME}_out.sc
assert "run '${NAME}_out.sc --xlsx_readformulas --export_xlsx=$F' ''; formulas $F b" "A1 =${LONG:1}!A1 1"
check_vallog
else echo "$NAME: xlsx export not compiled in. Skipped."; fi

if grep -q '^-DXLSX$' <<< "$FEATURES"; then
### read files of other programs, with the results or without them
for R in 1 ""; do
    V() { [ -z "$R" ] || echo "$1"; }
    xlsx $F "Sum total|A1|ONE!A1+1|$(V 6)" "Sum total|A2|'My sheet'!B2*2|$(V 14)" "Sum total|A3|SUM(ONE!A1:A3)|$(V 35)" \
            "Sum total|A4|ONE!\$A\$2+'it''s'!A1|$(V 40)" "Sum total|A5|'My sheet'!B2+Summary!A1+A1|$(V 22)" "Sum total|A6|ONE!B1|$(V 11)" \
            "ONE|A1||5" "ONE|A2||10" "ONE|A3||20" "ONE|B1|'Sum total'!A1+A1|$(V 11)" "My sheet|B2||7" "it's|A1||30" "Summary|A1||9"
    CMD="$(echo -e 'MOVETOSHEET "Sum total"\nGETNUM A0:A5\nGETEXP A0:A5\nMOVETOSHEET "ONE"\nGETNUM B0\nGETEXP B0')"
    assert 'run "$F --xlsx_readformulas" "$CMD"' '6\n14\n35\n40\n22\n11
{"ONE"}!A0+1\n{"My sheet"}!B1*2\n@sum({"ONE"}!A0:{"ONE"}!A2)\n{"ONE"}!$A$1+{"it'"'"'s"}!A0\n{"My sheet"}!B1+{"Summary"}!A0+{"Sum total"}!A0\n{"ONE"}!B0\n11\n{"Sum total"}!A0+{"ONE"}!A0'
    check_vallog
    rm $F
done

### files that were written by previous versions: {"ONE"}!A0, with the row of sc-im for the other sheets
xlsx $F 'ONE|A1||5' 'ONE|A2||10' 'Two|A1|{"ONE"}!A1+1|11' 'Two|A2|sum({"ONE"}!$A$0:{"ONE"}!A1)|15' 'Two|A3|{"Two"}!A1*2|22' 'Two|A4|{"Last"}!A0|3' 'Last|A1||3'
CMD="$(echo -e 'MOVETOSHEET "Two"\nGETNUM A0:A3\nGETEXP A0:A3')"
assert 'run "$F --xlsx_readformulas" "$CMD"'                '11\n15\n22\n3\n{"ONE"}!A1+1\n@sum({"ONE"}!$A$0:{"ONE"}!A1)\n{"Two"}!A0*2\n{"Last"}!A0'
check_vallog
else echo "$NAME: xlsx import not compiled in. Skipped."; fi
rm -f ${NAME}_out*

assert_end ${NAME}
