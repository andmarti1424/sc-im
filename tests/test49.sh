#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# order of the evaluation of the entire graph: cells that depend on others that are after them, circular references and big chains

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test49

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im
echo 'set external_functions' > $XDG_CONFIG_HOME/sc-im/scimrc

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

# $1 file $2 commands $3 expected
test_eval() {
    CMD="$2"
    assert "output $1 \"\$CMD\"" "$3"
    check_vallog
}

# write a file with the lines of $1
write_file() {
    echo -e "$1" > ${NAME}_in.sc
}

GET_ONE='GETNUM A0:A3\nGETNUM B0:B2\nGETNUM C0:C5\nGETSTRING D0:D2'
VALUES='8\n7\n6\n5\n14\n15\n45\n19\n8\n5\n3\n2\n1\n8x\n8x\n8'

# when loading, and when all is evaluated again
test_eval ${NAME}.sc "$GET_ONE" "$VALUES"
test_eval ${NAME}.sc "RECALC\nRECALC\n$GET_ONE" "$VALUES"
test_eval ${NAME}.sc 'MOVETOSHEET "TWO"\nGETNUM A0:A2' '9\n16\n15'
test_eval ${NAME}.sc 'MOVETOSHEET "TWO"\nLET B0 = 6\nMOVETOSHEET "ONE"\nRECALC\nGETNUM A0:A3\nGETNUM B0\nGETSTRING D0' '9\n8\n7\n6\n16\n9x'

# the graph is changed between two evaluations
test_eval ${NAME}.sc 'LET C5 = C6\nLET C6 = 2\nRECALC\nGETNUM C0:C5' '38\n16\n10\n6\n4\n2'
test_eval ${NAME}.sc 'DELETEROW 3\nRECALC\nGETNUM C3:C4' '2\n1'

# circular references: neither they nor what depends on them are evaluated. all the others are. it does not hang
CIRC='let A0 = A1+1\nlet A1 = A2+1\nlet A2 = A0+1\nlet A3 = A4+1\nlet A4 = 7\nlet B0 = B0+1\nlet B1 = A0+C1\nlet B2 = A3+C1\nlet C1 = 3'
write_file "$CIRC"
MSG='Circular reference in eval (cell A0)\nCircular reference in eval (cell B0)\nCircular reference in eval (cell A0)\n'
test_eval ${NAME}_in.sc 'GETNUM A3:A4\nGETNUM B2\nGETNUM C1' "$MSG"'8\n7\n11\n3'
test_eval ${NAME}_in.sc 'GETNUM A0:A2\nRECALC\nRECALC\nGETNUM A0:A2\nGETNUM B0:B2' "$MSG"'ERROR\nERROR\nERROR\nERROR\nERROR\nERROR\nERROR\nERROR\n11'
# a cell that uses itself, in any way, is an error too
for f in 'B0+1' '@sum(B0:B1)' '@sum(A0:C3)' '@if(A0>0,B0,1)' '@nval("B",0)' '@getent(0,1)' '@getent(@myrow,@mycol)'; do
    write_file "let A0 = 1\nlet B0 = $f\nlet C5 = B0+1\nlet C6 = 2"
    CMD='RECALC\nGETNUM B0\nGETNUM C5:C6\nLET B0=5\nRECALC\nGETNUM B0\nGETNUM C5'
    assert "output ${NAME}_in.sc \"\$CMD\" | grep -v '^Circular'" 'ERROR\nERROR\n2\n5\n6'
done
write_file "$CIRC"
# it is fixed later
test_eval ${NAME}_in.sc 'LET A2 = 1\nRECALC\nGETNUM A0:A2\nGETNUM B1' "$MSG"'3\n2\n1\n6'

# errors go through all the chain
write_file 'let A0 = A1+1\nlet A1 = A2+1\nlet A2 = 1/A3\nlet A3 = 0'
test_eval ${NAME}_in.sc 'RECALC\nEXECUTE "e! csv '${NAME}'_out.csv"' 'File "'${NAME}'_out.csv" written'
assert "cat ${NAME}_out.csv" 'ERROR\nERROR\nERROR\n0.00'
rm -f ${NAME}_out.csv

# a cell used many times, and a cell that uses the same one more than once
write_file 'let A0 = A9+A9*A9+@sum(A9:A9)\nlet A1 = A9+A0\nlet A2 = A0+A1+A9\nlet A9 = A10\nlet A10 = 2'
test_eval ${NAME}_in.sc 'GETNUM A0:A2' '8\n10\n20'

# references that are only known when evaluating
write_file 'let A0 = @index(B0:B2,C0)\nlet B0 = B1+1\nlet B1 = B2+1\nlet B2 = 5\nlet C0 = C1\nlet C1 = 2\nlet D0 = @nval("B",0)\nlet D1 = @lookup(6,B0:B2)'
test_eval ${NAME}_in.sc 'RECALC\nGETNUM A0\nGETNUM D0' '6\n7'

# each command of @ext is run once, no matter the order
printf '#!/bin/sh\necho x >> %s_count\necho r$1\n' ${NAME} > ${NAME}_ext
chmod +x ${NAME}_ext
write_file 'leftstring A0 = @ext("./'${NAME}'_ext",A1)\nlet A1 = A2\nlet A2 = 4'
rm -f ${NAME}_count
assert "output ${NAME}_in.sc 'GETSTRING A0' | grep -v 'Running external'; grep -c x ${NAME}_count" 'r4\n1'
check_vallog
rm -f ${NAME}_ext ${NAME}_count

# big chains. each cell needs the next one, or the previous one. valgrind is not used, as it would take too long
big() {
    printf 'RECALC\nRECALC\n%s\n' "$1" > ${NAME}_cmds
    timeout 15 ../src/sc-im ${NAME}_in.sc --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: ' || true
    rm ${NAME}_cmds
}
awk 'BEGIN { for (i = 0; i < 30000; i++) printf "let A%d = A%d+1\n", i, i+1; print "let A30000 = 1" }' > ${NAME}_in.sc
assert "big 'GETNUM A0'" '30001'
awk 'BEGIN { print "let A0 = 1"; for (i = 1; i <= 30000; i++) printf "let A%d = A%d+1\n", i, i-1 }' > ${NAME}_in.sc
assert "big 'GETNUM A30000'" '30001'
# many cells that need the same one, and one that needs all of them
awk 'BEGIN { print "let A0 = @sum(B1:B5000)"; for (i = 1; i <= 5000; i++) printf "let B%d = C5001+%d\n", i, i; print "let C5001 = C5002\nlet C5002 = 1" }' > ${NAME}_in.sc
assert "big 'GETNUM A0'" '12507500'

rm -f ${NAME}_in.sc ${NAME}_vallog
rm -rf ${NAME}_conf
assert_end ${NAME}
