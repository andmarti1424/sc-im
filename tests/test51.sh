#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# number of times that @lua runs its script (issue 636), its result, and scripts that change cells (issue 679). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test51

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

if ! grep -q '^-DXLUA$' <<< "$(../src/sc-im --version 2>&1)"; then echo "$NAME: no lua support"; exit 0; fi

# $1 file $2 commands. Print the output, without the name of the sheet ONE in the formulas
output() {
    echo -e "$2" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file\|^Lua script .* not found in ' | sed 's/{"ONE"}!//g; s/{"Sheet1"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys sent before sc-im starts. $3 keys to send, separated by a space. Print the content of ${NAME}_out.csv
keys() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    time.sleep(0.5)
    if sys.argv[3]:
        r, w = os.pipe()
        os.write(w, sys.argv[3].encode().decode("unicode_escape").encode())
        os.close(w)
        os.dup2(r, 0)
    os.execvp(sys.argv[4], sys.argv[4:])
os.write(fd, sys.argv[1].encode())
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[2].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.3)[0]:
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}

COUNT="local f = io.open('${NAME}_count', 'a'); f:write('x\n'); f:close()"
echo "$COUNT; return 'r'..tostring(sc.lgetnum(0, 0))" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
echo "$COUNT; return '7'" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_num.lua
echo "$COUNT; local c, r = sc.a2colrow('B1'); sc.lsetnum(c, r, sc.lgetnum(c, r) + 1)" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_inc.lua
echo "$COUNT; sc.lsetform(4, 0, 'A0/B0')" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_form.lua
echo "$COUNT; sc.sc('newsheet \"'..sc.lquery('name')..'\"')" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_query.lua
echo "$COUNT; if n then return nil end; n = 1; return 'first'" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_once.lua
echo "$COUNT; sc.lsetform(c, r, '5')" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_own.lua
echo "$COUNT; error('bad')" > $XDG_CONFIG_HOME/sc-im/lua/${NAME}_err.lua
T="@lua(\"${NAME}.lua\",0)"
N="@ston(@lua(\"${NAME}_num.lua\",0))"

# $1 file $2 commands $3 expected $4 number of executions
test_lua() {
    rm -f ${NAME}_count; touch ${NAME}_count
    CMD="$2"
    assert "output $1 \"\$CMD\"" "$3"
    assert "grep -c x ${NAME}_count" "$4"
    check_vallog
}

### when entering the formula. with --nocurses, the value of the cell is shown after RECALC
test_lua ${NAME}.sc "LEFTSTRING C0=$T"                                             '' 1
test_lua ${NAME}.sc "LEFTSTRING C0=@lua(\"${NAME}.lua\",1)\nRECALC\nGETSTRING C0" 'r100.0' 2
test_lua ${NAME}.sc "LET C0=$N"                                                    '' 1
test_lua ${NAME}.sc "LEFTSTRING C0=$T#\"z\"\nRECALC\nGETSTRING C0\nGETEXP C0"     "r100.0z\n$T#\"z\"" 2
test_lua ${NAME}.sc "SET noautocalc\nLEFTSTRING C0=$T"                             '' 1
test_lua ${NAME}.sc "LEFTSTRING C0=@lua(\"${NAME}_inc.lua\",0)\nGETNUM B1"        '2' 1
# each RECALC runs it once more
test_lua ${NAME}.sc "LEFTSTRING C0=$T\nLET A0=5\nRECALC\nRECALC\nGETSTRING C0"    'r5.0' 3
test_lua ${NAME}.sc "LET C0=$N\nRECALC\nGETNUM C0"                                '7' 2
# a numeric formula does not change the text of its cell
test_lua ${NAME}.sc "LET C0=$N\nGETSTRING C0\nRECALC\nGETSTRING C0\nGETNUM C0"   '7' 2
test_lua ${NAME}.sc "RIGHTSTRING C0=\"abc\"\nLET C0=$N\nGETSTRING C0\nRECALC\nGETSTRING C0\nGETNUM C0" 'abc\nabc\n7' 2
test_lua ${NAME}.sc "LET C0=1\nLET C0=$N\nLET C0=$N+1\nRECALC\nGETSTRING C0\nGETNUM C0" '8' 3
rm -f ${NAME}_count
assert "output ${NAME}.sc \"\$(printf 'LET C0=%s\nRECALC\nEXECUTE \"w! %s_out.sc\"' '$N' ${NAME})\" > /dev/null; grep -c 'string C0' ${NAME}_out.sc" '0'
rm -f ${NAME}_out.sc
check_vallog
# the text formulas show LUA until they are evaluated
test_lua ${NAME}.sc "LEFTSTRING C0=$T\nGETSTRING C0\nRECALC\nGETSTRING C0"      'r100.0\nr100.0' 2
# other cells
test_lua ${NAME}.sc "LET C0=$N\nLET D0=C0+1\nLET D5=2\nRECALC\nGETNUM D0"         '8' 2
# the formula is entered again
test_lua ${NAME}.sc "LET C0=$N\nLET C0=$N+1\nRECALC\nGETNUM C0"                   '8' 3
# cells changed by the script (issue 679)
test_lua ${NAME}.sc "LEFTSTRING C0=@lua(\"${NAME}_form.lua\",0)\nRECALC\nGETNUM E0" '4' 2
test_lua ${NAME}.sc "LEFTSTRING C0=@lua(\"${NAME}_form.lua\",0)\nUNDO\nREDO\nUNDO\nRECALC\nGETNUM E0" '4' 3
# a script that does not return anything the second time
test_lua ${NAME}.sc "LEFTSTRING C0=@lua(\"${NAME}_once.lua\",0)\nRECALC\nGETSTRING C0" '' 2
# a script that does not exist does not return the result of the previous one
test_lua ${NAME}.sc "LEFTSTRING C0=$T\nLEFTSTRING D0=@lua(\"none.lua\",0)\nRECALC\nGETSTRING C0:D0" 'r100.0' 2
# it was disabled
test_lua ${NAME}.sc "SET exec_lua=0\nLEFTSTRING C0=$T"                            'Execution of LUA scripts disabled' 0
# errors
rm -f ${NAME}_count
CMD="LET C0=@ston(@lua(\"${NAME}_err.lua\",0))"
assert "output ${NAME}.sc \"\$CMD\" | grep -c 'FATAL ERROR: lua_pcall() failed'; grep -c x ${NAME}_count" '1\n1'
check_vallog

### when loading a file. the cells are ready when the script is run
echo -e "leftstring C0 = $T\nlet C1 = $N\nlet D0 = C1+1\nlet A0 = 3" > ${NAME}_in.sc
test_lua ${NAME}_in.sc 'GETSTRING C0\nGETNUM C1:D1\nGETNUM D0'                    'r3.0\n7\n8' 2
test_lua ${NAME}_in.sc 'RECALC\nGETSTRING C0'                                     'r3.0' 4
test_lua ${NAME}_in.sc 'DELETEROW 1\nGETSTRING C0'                                'r3.0' 3
echo -e "let B1 = 1\nleftstring C0 = @lua(\"${NAME}_inc.lua\",0)" > ${NAME}_in.sc
test_lua ${NAME}_in.sc 'GETNUM B1'                                                '2' 1

### with the interface. $1 keys $2 expected $3 number of executions
test_keys() {
    rm -f ${NAME}_count
    KEYS="$1"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert "keys ${NAME}.sc '' \"\$KEYS\" ''" "$2"
    assert "grep -c x ${NAME}_count" "$3"
    check_vallog curses
}
test_keys '\\"@lua("'${NAME}'.lua",0)\n'                           '100.00,25.00,r100.0\n,1.00' 1
test_keys '=@ston(@lua("'${NAME}'_num.lua",0))\n'                  '100.00,25.00,7.00\n,1.00' 1
test_keys ':set\x20noautocalc\n \\"@lua("'${NAME}'.lua",0)\n'      '100.00,25.00,LUA\n,1.00' 1
test_keys '\\"@lua("'${NAME}'_inc.lua",0)\n'                       '100.00,25.00\n,2.00' 1
test_keys '\\"@lua("'${NAME}'_query.lua",0)\n S1\n'                '' 1 # the new sheet is empty
test_keys '\\"@lua("'${NAME}'_form.lua",0)\n :int\x20RECALC\n'                     '100.00,25.00,,,4.00\n,1.00' 2
test_keys '\\"@lua("'${NAME}'.lua",0)\n j =3\n'                    '100.00,25.00,r100.0\n,1.00,3.00' 1
test_keys '\\"@lua("'${NAME}'.lua",0)\n u'                         '100.00,25.00\n,1.00' 1
test_keys '\\"@lua("'${NAME}'.lua",0)\n j j j dr'                  '100.00,25.00,r100.0\n,1.00' 2

### a script that replaces the formula that runs it
rm -f ${NAME}_count
CMD="LEFTSTRING C0=@lua(\"${NAME}_own.lua\",0)\nRECALC\nGETNUM A0"
assert "output ${NAME}.sc \"\$CMD\"" '100'
check_vallog

rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}*.lua ${NAME}_in.sc ${NAME}_count ${NAME}_out.csv ${NAME}_cmds
rm -rf ${NAME}_conf
assert_end ${NAME}
