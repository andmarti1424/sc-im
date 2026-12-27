#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# formulas of a xlsx file, both reading them (xlsx_readformulas) or when their results were not saved in it

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test19

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# xlsx support is optional: see what was compiled in
FEATURES=$(../src/sc-im --version 2>&1)

# test19.xlsx has formulas without results
RESULTS="1.00,6.00\n2.00,14.00\n3.00,10.00\n,2.00\n,6.00\n,3.00\n,3.00\n,150.00"

if ! grep -q '^-DXLSX$' <<< "$FEATURES"; then
    echo "${NAME}: xlsx import not compiled in. Skipped."
else
  for OPTION in "" "--xlsx_readformulas"; do
    assert "$VALGRIND_CMD ../src/sc-im ${NAME}.xlsx --nocurses --nodebug --quit_afterload $OPTION --export_csv 2>/dev/null" "$RESULTS"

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

assert_end ${NAME}
