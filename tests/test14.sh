#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# import a csv whose last line is the longest one and has no newline at the end

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test14

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# created here, since an editor could add the final newline to a csv file
printf 'name,qty\napple,10\na last line much longer than the others,999' > ${NAME}_in.csv

CMD='EXECUTE "load! test14_in.csv"\nGETSTRING A0:A2\nGETNUM B1:B2\nGETSTRING A3'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -v '^$\|Interp\|loading'" "name\napple\na last line much longer than the others\n10\n999"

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

# only one line
printf 'abc,def,123' > ${NAME}_in.csv
CMD='EXECUTE "load! test14_in.csv"\nGETSTRING A0:B0\nGETNUM C0'
assert "echo -e '${CMD}' | ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -v '^$\|Interp\|loading'" "abc\ndef\n123"

rm -f ${NAME}_in.csv
assert_end ${NAME}
