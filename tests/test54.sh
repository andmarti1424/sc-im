#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# commands that change what is shown in the screen, when there is not any (--nocurses)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test54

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


# $1 commands $2 expected
test_output() {
    CMD="$1"
    assert "output ${NAME}.sc \"\$CMD\"" "$2"
    check_vallog
}

### renamesheet closed sc-im
test_output 'renamesheet "new"\nGETNUM A0'                                          '5'
test_output 'renamesheet "a very long name for a sheet"\nmovetosheet "two"\nRECALC\nGETNUM A0' '6'
test_output 'renamesheet "new"\nmovetosheet "two"\nGETEXP A0\nmovetosheet "new"\nGETNUM A0' '{"new"}!A0+1\n5'
test_output 'renamesheet "new"\nEXECUTE "w! '${NAME}'_out.sc"'                      'File "'${NAME}'_out.sc" written'
assert "grep -c '^newsheet \"new\"$' ${NAME}_out.sc" '1'
assert "grep -c '\"one\"' ${NAME}_out.sc || true" '0'
rm -f ${NAME}_out.sc

### others
test_output 'nextsheet\nGETNUM A0\nprevsheet\nGETNUM A0'                            '6\n5'
test_output 'newsheet "x"\nLET A0=1\ndelsheet\nGETNUM A0'                           '6'
test_output 'set input_bar_bottom\nGETNUM A0\nset input_bar_bottom=0\nGETNUM A0'    '5\n5'
test_output 'HIDECOL A\nSHOWCOL A\nHIDEROW 0\nSHOWROW 0\nGETNUM A0'                 '5'

rm -f ${NAME}_cmds
assert_end ${NAME}
