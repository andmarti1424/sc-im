#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# --export_xlsx=file: export all the sheets to xlsx without interaction. Options with long values. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test72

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


# $1 arguments. $2 commands sent with a pipe. Print the messages, and the exit status if it is not 0
run() {
    eval "$VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload" <<< "$2" 2>&1 | grep -v '^$\|Interp'
    [ ${PIPESTATUS[0]} == 0 ] || echo "exit with error"
}

# print the content of a xlsx file: name of each sheet, and value of its cells. The rows begin with 1, as in Excel
content() {
    python3 -c 'import re, sys, zipfile
import xml.etree.ElementTree as ET
m = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
z = zipfile.ZipFile(sys.argv[1])
texts = ["".join(t.text or "" for t in si.iter(m + "t")) for si in ET.fromstring(z.read("xl/sharedStrings.xml"))] if "xl/sharedStrings.xml" in z.namelist() else []
for n, sheet in enumerate(ET.fromstring(z.read("xl/workbook.xml")).iter(m + "sheet"), 1):
    out = [sheet.get("name")]
    for c in ET.fromstring(z.read("xl/worksheets/sheet%d.xml" % n)).iter(m + "c"):
        v = c.find(m + "v")
        if v is not None: out.append(c.get("r") + "=" + (texts[int(v.text)] if c.get("t") == "s" else v.text))
    sys.stdout.buffer.write((" ".join(out) + "\n").encode("utf-8"))' "$1"
}
ALL='ONE A1=5 B1=10 A2=center B2=a "b" & <c> A4=ñandú C4=-1.5\nTwo B2=11\nEmpty'
F=${NAME}_out.xlsx
LONG=$(printf 'd%.0s' {1..120})
rm -rf ${NAME}_out* ${NAME}_dir

# $1 arguments. $2 commands. $3 expected content of $F
test_export() {
    ARGS="$1"
    CMD="$2"
    assert 'run "$ARGS" "$CMD"; content $F'                 "$3"
    check_vallog
    rm -f $F
}

FEATURES=$(../src/sc-im --version 2>&1)
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
### all the sheets are exported, and nothing is printed
test_export "${NAME}.sc --export_xlsx=$F" ''                "$ALL"
# no matter the order of the arguments
test_export "--export_xlsx=$F ${NAME}.sc" ''                "$ALL"
# the commands sent with a pipe are run before
test_export "${NAME}.sc --export_xlsx=$F" 'LET A0=7'        "$(echo "$ALL" | sed 's/A1=5 B1=10/A1=7 B1=14/; s/B2=11/B2=15/')"
# the file is replaced if it exists
echo 'other content' > $F
test_export "${NAME}.sc --export_xlsx=$F" ''                "$ALL"
# the sheet that is exported does not change
assert "cksum < ${NAME}.sc"                                 "$(cksum < ${NAME}.sc; ARGS="${NAME}.sc --export_xlsx=$F"; run "$ARGS" '')"
check_vallog
rm -f $F
# other formats can be imported
printf '1,abc\n2,def\n' > ${NAME}_out.csv
test_export "${NAME}_out.csv --export_xlsx=$F" ''           'Sheet1 A1=1 B1=abc A2=2 B2=def'
# together with other export
assert 'run "${NAME}_out.csv --export_csv --export_xlsx=$F" ""; content $F'  '1.00,abc\n2.00,def\nSheet1 A1=1 B1=abc A2=2 B2=def'
check_vallog
rm -f $F ${NAME}_out.csv

### names of files: with spaces, and long ones
mkdir -p ${NAME}_dir/$LONG
for n in "${NAME}_dir/a b.xlsx" "${NAME}_dir/$LONG/out.xlsx" "${NAME}_dir/a=b.xlsx" "|cat"; do
    assert 'run "${NAME}.sc --export_xlsx=\"$n\"" ""; content "$n"'  "$ALL"
    check_vallog
    rm -f "$n"
done
else echo "$NAME: xlsx export not compiled in. Skipped."; fi

# the other options accept them too
mkdir -p ${NAME}_dir/$LONG
assert 'run "${NAME}.sc --output=${NAME}_dir/$LONG/out.txt" "GETNUM B0" > /dev/null; cat ${NAME}_dir/$LONG/out.txt'  '10'
check_vallog

if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
### errors: a message, and the exit status is not 0
NO_NAME='The name of the file is needed: --export_xlsx=FILE'
for a in --export_xlsx --export_xlsx=; do
    assert 'run "${NAME}.sc $a" ""'                         "$NO_NAME\nexit with error"
    check_vallog
done
assert 'ls | grep "^1$\|\.xlsx$" | grep "^1$\|${NAME}"'     ''
assert 'run "${NAME}.sc --export_xlsx=${NAME}_dir/none/out.xlsx" ""'  "Could not write file \"${NAME}_dir/none/out.xlsx\"\nexit with error"
check_vallog
# without errors it is 0
assert_raises "../src/sc-im ${NAME}.sc --nocurses --quit_afterload --export_xlsx=$F < /dev/null" 0
rm -f $F
fi

### it is in the help of the arguments
assert '../src/sc-im --help < /dev/null | grep -c -- "--export_xlsx=FILE"'  '1'

rm -rf ${NAME}_out* ${NAME}_dir
assert_end ${NAME}
