#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# functions that Lua scripts have to work with the position of the cells: sc.a2colrow (issue 970), sc.colrow2a, sc.currow, etc.

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test43

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: Lua scripts
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im/lua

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

if ! ../src/sc-im --version 2>&1 | grep -q '^-DXLUA$'; then
    echo "${NAME}: Lua not compiled in. Skipped."
    exit 0
fi

# scripts are looked for in the lua directory

# $1 script. $2 commands. Print the output. the cell shows what the script returns once it is recalculated
lua() {
    echo -e "$1" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
    echo -e "RIGHTSTRING E9=@lua(\"${NAME}.lua\", 1)\n$2" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 |
        tr -d '\0' | grep -v '^$\|Interp\|Change: ' | sed 's/.*lua:[0-9]*: //'
}

# $1 script. $2 commands. $3 expected output
test_lua() {
    SCRIPT="$1"
    CMD="$2"
    assert 'lua "$SCRIPT" "$CMD"' "$3"
    check_vallog
}

### a2colrow
# all are done in one run, as each one takes a while
test_lua 's = ""
for _, a in ipairs({"A0", "N3", "n3", "Z1", "AA10", "aB7", "Ab7", "zz5", "ZZ65535"}) do
    c, r = sc.a2colrow(a)
    s = s .. c .. "," .. r .. "," .. sc.colrow2a(c, r) .. " "
end
return s'   'RECALC\nGETSTRING E9'   '0,0,A0 13,3,N3 13,3,N3 25,1,Z1 26,10,AA10 27,7,AB7 27,7,AB7 701,5,ZZ5 701,65535,ZZ65535 '
# the ones of the issue
test_lua 'col, row = sc.a2colrow("N3")
sc.lsetnum(0, 0, col)
sc.lsetnum(0, 1, row)
return "x"' 'GETNUM A0:A1'   '13\n3'
test_lua 'col, row = sc.a2colrow("N3")
sc.lsetstr(col, row, "hello")
return "x"' 'GETSTRING N3\nGETNUM A0' 'hello\n1'
# what is not a cell. the number of rows depends on how sc-im was built
ROWS=$(../src/sc-im --version 2>&1 | sed -n 's/^-DMAXROWS //p')
LONG=abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz
test_lua 's = ""
for _, a in ipairs({"", "3", "N", "ABC1", "N3x", "N 3", "N-3", "N+3", " N3", "$N$3", "A'$((ROWS-1))'", "A'$ROWS'", "A99999999999", "'$LONG'", "'$LONG'1"}) do
    s = s .. a .. ":" .. tostring(pcall(sc.a2colrow, a)) .. "\\n"
end
s = s .. "nil:" .. tostring(pcall(sc.a2colrow, nil)) .. " none:" .. tostring(pcall(sc.a2colrow))
return s'   'RECALC\nGETSTRING E9'   ":false\n3:false\nN:false\nABC1:false\nN3x:false\nN 3:false\nN-3:false\nN+3:false\n N3:false\n\$N\$3:false\nA$((ROWS-1)):true\nA$ROWS:false\nA99999999999:false\n$LONG:false\n${LONG}1:false\nnil:false none:false"
# the script ends with an error, and nothing is written. the message is shown just once, as the script is run once
test_lua 'c, r = sc.a2colrow("ABC1")
sc.lsetstr(c, r, "hello")
return "x"' 'GETNUM A0\nGETSTRING A0' 'a2colrow: ABC1 is not a cell\n1'
test_lua 'c, r = sc.a2colrow(nil)
return "x"' 'GETNUM A0'      'a2colrow: nil is not a cell\n1'

### the others are integers too
test_lua 'return "A" .. sc.currow() .. " " .. sc.curcol() .. " " .. sc.colrow2a(sc.curcol(), sc.currow())' 'RECALC\nGETSTRING E9' 'A5 3 D5'
test_lua 'return tostring(string.find(sc.maxrows() .. sc.maxcols(), "^%d+$"))' 'RECALC\nGETSTRING E9' '1'

rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua ${NAME}_cmds
rm -rf ${NAME}_conf
assert_end ${NAME}
