#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# import of xlsx files: the file of each sheet is taken from the relations of the workbook, and styles.xml is optional. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test59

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


FEATURES=$(../src/sc-im --version 2>&1)
if ! grep -q '^-DXLSX$' <<< "$FEATURES"; then echo "$NAME: xlsx import not compiled in. Skipped."; exit 0; fi

# write ${NAME}_in.xlsx. $1 sheets of the workbook, one in each line: name sheetId rId
# $2 relations, one in each line: rId type target. "-" if the file of relations does not exist
# $3 files with sheets, one in each line: name value. A0 has the value, with the style of a date if it is 45296, and B0 has the text 0 of sharedStrings
# $4 files that are not written, or name=content to write something else
xlsx() {
    python3 -c 'import sys, zipfile
main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
lines = lambda s: [l.split(" ") for l in s.split("\n") if l]
files = {}
files["xl/workbook.xml"] = "<workbook xmlns=\"%s\" xmlns:r=\"%s\"><sheets>%s</sheets></workbook>" % (main, rel, "".join(
    "<sheet name=\"%s\" sheetId=\"%s\"%s/>" % (s[0], s[1], " r:id=\"%s\"" % s[2] if len(s) > 2 else "") for s in lines(sys.argv[2])))
if sys.argv[3] != "-":
    files["xl/_rels/workbook.xml.rels"] = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">%s</Relationships>" % "".join(
        "<Relationship Id=\"%s\" Type=\"%s/%s\" Target=\"%s\"/>" % (r[0], rel, r[1], r[2]) for r in lines(sys.argv[3]))
files["xl/styles.xml"] = "<styleSheet xmlns=\"%s\"><cellXfs><xf numFmtId=\"0\"/><xf numFmtId=\"14\"/></cellXfs></styleSheet>" % main
files["xl/sharedStrings.xml"] = "<sst xmlns=\"%s\"><si><t>text</t></si></sst>" % main
for f in lines(sys.argv[4]):
    files[f[0]] = "<worksheet xmlns=\"%s\"><sheetData><row r=\"1\"><c r=\"A1\" s=\"%d\"><v>%s</v></c><c r=\"B1\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>" % (main, f[1] == "45296", f[1])
for f in sys.argv[5:]:
    if "=" in f: files.__setitem__(*f.split("=", 1))
    elif f: del files[f]
z = zipfile.ZipFile(sys.argv[1], "w")
for name in files: z.writestr(name, files[name])
z.close()' ${NAME}_in.xlsx "$@"
}

# $1 commands $2 expected
test_xlsx() {
    CMD="$1"
    assert "output ${NAME}_in.xlsx \"\$CMD\"" "$2"
    check_vallog
}

W=xl/worksheets
ONE='GETNUM {"one"}!A0\nGETSTRING {"one"}!B0'
TWO='GETNUM {"one"}!A0\nGETNUM {"two"}!A0\nGETSTRING {"two"}!B0'

### the usual file
xlsx $'one 1 rId1\ntwo 2 rId2' $'rId1 worksheet worksheets/sheet1.xml\nrId2 worksheet worksheets/sheet2.xml\nrId3 styles styles.xml' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20"
test_xlsx "$TWO"                            '10\n20\ntext'

### the first sheet was deleted: the ids are not the numbers of the files
xlsx $'one 2 rId1\ntwo 3 rId2' $'rId1 worksheet worksheets/sheet1.xml\nrId2 worksheet worksheets/sheet2.xml' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20"
test_xlsx "$TWO"                            '10\n20\ntext'

### the sheets were moved: every sheet has its own content, and not the one of the other
xlsx $'one 1 rId7\ntwo 2 rId5' $'rId5 worksheet worksheets/sheet1.xml\nrId7 worksheet worksheets/sheet2.xml' "$W/sheet1.xml 20"$'\n'"$W/sheet2.xml 10"
test_xlsx "$TWO"                            '10\n20\ntext'

### absolute targets, as openpyxl writes them, and files with other names
xlsx $'one 5 rId1\ntwo 9 rId2' $'rId1 worksheet /xl/worksheets/sheet1.xml\nrId2 worksheet other/data.xml' "$W/sheet1.xml 10"$'\n''xl/other/data.xml 20'
test_xlsx "$TWO"                            '10\n20\ntext'

### without relations, or without the one of the sheet, the number of the file is the id
xlsx $'one 1 rId1\ntwo 2 rId2' '-' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20"
test_xlsx "$TWO"                            '10\n20\ntext'
xlsx $'one 1\ntwo 2' '' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20"
test_xlsx "$TWO"                            '10\n20\ntext'
xlsx $'one 1 rId1\ntwo 2 rId9' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20"
test_xlsx "$TWO"                            '10\n20\ntext'

### a sheet that is only a chart has no cells: it is skipped, and the other ones are loaded
xlsx $'one 1 rId1\nchart 2 rId2\ntwo 3 rId3' $'rId1 worksheet worksheets/sheet1.xml\nrId2 chartsheet chartsheets/sheet1.xml\nrId3 worksheet worksheets/sheet2.xml' "$W/sheet1.xml 10"$'\n'"$W/sheet2.xml 20" 'xl/chartsheets/sheet1.xml=<chartsheet/>'
test_xlsx "$TWO"                            '10\n20\ntext'

### styles.xml is optional: there are no dates
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 45296" xl/styles.xml
test_xlsx "$ONE\nGETFMT A0"                 '45296\ntext'
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 45296" xl/styles.xml=
test_xlsx "$ONE"                            '45296\ntext'
# with it, that is a date
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 45296"
assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.xlsx --nocurses --nodebug --quit_afterload --export_csv < /dev/null 2> /dev/null | grep ." '05/01/2024,text'
check_vallog

### files that are wrong: a message, and neither a crash nor lost memory
# $1 message
test_wrong() {
    assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.xlsx --nocurses --nodebug --quit_afterload < /dev/null 2>&1 | grep -o \"$1\"" "$1"
    check_vallog
}
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' ''
test_wrong "cannot open xl/worksheets/sheet1.xml file"
# sheet1.xml could be other sheet: it is not used
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/missing.xml' "$W/sheet1.xml 10"
test_wrong "cannot open xl/worksheets/missing.xml file"
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' '' "$W/sheet1.xml=<worksheet"
test_wrong "cannot parse xl/worksheets/sheet1.xml file"
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 10" xl/workbook.xml
test_wrong "cannot open xl/workbook.xml file"
xlsx 'one 1 rId1' 'rId1 worksheet worksheets/sheet1.xml' "$W/sheet1.xml 10" 'xl/workbook.xml=<workbook/>'
test_wrong "xl/workbook.xml has no sheets"
xlsx 'one 1 rId1' 'rId1 chartsheet chartsheets/sheet1.xml' '' 'xl/chartsheets/sheet1.xml=<chartsheet/>'
test_wrong "xl/workbook.xml has no sheets"

rm ${NAME}_in.xlsx

#we check valgrind log
assert_end ${NAME}
