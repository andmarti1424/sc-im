#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# cells must be recalculated after all the cells they depend on

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test12

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# A0 -> B0, C0 -> D0 -> E0. FILL changes A0 and reevals its dependents, without a full RECALC.
CMD='FILL A0:A0 10 0\nGETNUM A0:E0\nGETNUM A2:D2'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -v '^$\|Interp'" "10\n10\n10\n20\n20\n40\n50\n70\n120"

# and a RECALC of everything should not change the result
CMD='FILL A0:A0 10 0\nRECALC\nGETNUM A0:E0\nGETNUM A2:D2'
assert "echo -e '${CMD}' | ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -v '^$\|Interp'" "10\n10\n10\n20\n20\n40\n50\n70\n120"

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

assert_end ${NAME}
