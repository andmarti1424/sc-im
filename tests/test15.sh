#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# the autobackup of a csv file must include the first row

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test15

. assert.sh

rm -f .${NAME}_out.csv.bak .${NAME}.sc.bak

# The autobackup is made from the main loop, that reads from the terminal, so
# python is used just to give sc-im one. The backup is removed on exit: wait for
# it and print it before quitting.
wait_for() {
    for i in $(seq 200); do
        [ -s $1 ] && return
        sleep 0.1
    done
}

session() {
    wait_for .${NAME}.sc.bak       # the first backup tells that sc-im is ready
    echo 'EXECUTE "file test15_out.csv"'
    sleep 3                        # autobackup is set to 1 second
    echo 'LET C5 = 1'
    wait_for .${NAME}_out.csv.bak
    cat .${NAME}_out.csv.bak >&3
    echo 'QUIT'
    sleep 1
}

run() {
    session | python3 -c 'import pty, sys; pty.spawn(sys.argv[1:])' \
        valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no \
        ../src/sc-im ${NAME}.sc --nocurses --nodebug --autobackup=1
}
assert "run 3>&1 >/dev/null |head -3" "header,total\nrow1,1.00\nrow2,2.00"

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

rm -f .${NAME}_out.csv.bak .${NAME}.sc.bak
assert_end ${NAME}
