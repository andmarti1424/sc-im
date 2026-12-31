#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# dates and times must be the same after importing or exporting a xlsx file, in any time zone

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test17

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# xlsx support is optional: see what was compiled in
FEATURES=$(../src/sc-im --version 2>&1)

# The last two are written with their rules, so they do not depend on tzdata. One is
# from the northern hemisphere and the other from the southern: at any time of the
# year, daylight saving time is in use at least in one of them. In the last one the
# clock changes at midnight, so 06/09/2026 begins at 01:00.
ZONES="UTC0 <-03>3 <+0530>-5:30 CET-1CEST,M3.5.0,M10.5.0/3 <-04>4<-03>,M9.1.6/24,M4.1.6/24"

# the format of the times is h:mm:ss, so the hour has just the digits that it needs
DATES="01/01/1970,01/01/1970,0:00:00\n29/02/2024,29/02/2024,4:04:04\n15/01/2026,15/01/2026,23:59:59\n15/07/2026,15/07/2026\n06/09/2026,06/09/2026\n31/12/2026,31/12/2026"

# print the numbers saved in a xlsx file. Reading it back with sc-im would not do:
# the same error in import and export would go unnoticed.
serials() {
    python3 -c 'import re, sys, zipfile
xml = zipfile.ZipFile(sys.argv[1]).read("xl/worksheets/sheet1.xml").decode()
print("\n".join("%.10g" % float(v) for v in re.findall("<v>([^<]*)</v>", xml)))' $1
}

if ! grep -q '^-DXLSX$' <<< "$FEATURES"; then
    echo "${NAME}: xlsx import not compiled in. Skipped."
else
  for ZONE in $ZONES; do
    export TZ="$ZONE"
    assert "$VALGRIND_CMD ../src/sc-im ${NAME}.xlsx --nocurses --nodebug --quit_afterload --export_csv 2>/dev/null" "$DATES"

    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$1" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
  done
fi

if ! grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES"; then
    echo "${NAME}: xlsx export not compiled in. Skipped."
else
  CMD='EXECUTE "w! test17_out.xlsx"'
  for ZONE in $ZONES; do
    export TZ="$ZONE"
    assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep 'written'" 'File "test17_out.xlsx" written'
    assert "serials ${NAME}_out.xlsx" "25569\n45351\n46037\n46218\n46387"

    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$1" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
  done
  rm -f test17_out.xlsx
fi

assert_end ${NAME}
