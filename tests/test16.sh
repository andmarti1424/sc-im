#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# locked cells with an empty cell at their left, and marks in row 0, must be saved

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test16

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

CMD='EXECUTE "w! test16_out.sc"'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep 'written'" 'File "test16_out.sc" written'
assert "grep '^lock' ${NAME}_out.sc" "lock A0\nlock C2\nlock B4\nlock D4:E4"
assert "grep '^mark' ${NAME}_out.sc" 'mark a "Sheet1" A0\nmark b "Sheet1" D0\nmark c "Sheet1" A3\nmark d "Sheet1" C2'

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

rm -f ${NAME}_out.sc
assert_end ${NAME}
