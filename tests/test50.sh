#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# the output of sc-im is a pipe, and the other side closes it before sc-im ends

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test50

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

# run sc-im when nobody reads its output anymore
# $1 arguments $2 redirection of stderr $3 commands. Print the exit status: not 0 if it did not end
closed_pipe() {
    echo -e "$3" > ${NAME}_cmds
    { sleep 0.5; eval "timeout -s KILL 10 $VALGRIND_CMD ../src/sc-im $1 < ${NAME}_cmds $2" && echo 0 > ${NAME}_status || echo $? > ${NAME}_status; } | true
    cat ${NAME}_status
    rm -f ${NAME}_status ${NAME}_cmds
}

GET='GETNUM A0:B0\nGETSTRING A1\nGETNUM A0'
for redir in '2>&1' '2> /dev/null'; do
    for option in --version --help "${NAME}.sc --nocurses --nodebug --quit_afterload"; do
        assert "closed_pipe '$option' '$redir' '$GET'" '0'
        check_vallog
    done
done

# the commands that do not write to the pipe are done anyway
assert "closed_pipe '${NAME}.sc --nocurses --quit_afterload' '2>&1' 'GETNUM A0\nLET A0 = 7\nRECALC\nEXECUTE \"w! ${NAME}_out.sc\"'" '0'
check_vallog
assert "grep -c '^let A0 = 7$' ${NAME}_out.sc" '1'
rm -f ${NAME}_out.sc

# and all is shown if the pipe is read
assert "../src/sc-im ${NAME}.sc --nocurses --quit_afterload <<< \$'$GET' 2>&1 | cat | grep -v 'Interp\|^$'" '5\n10\nhello\n5'
assert "../src/sc-im --help 2>&1 | grep -c -- --version" '1'

rm -f ${NAME}_vallog
assert_end ${NAME}
