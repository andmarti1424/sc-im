#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# @nval and @sval with the name of a sheet (issue 967). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test53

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


# $1 file $2 commands $3 expected
test_output() {
    CMD="$2"
    assert "output $1 \"\$CMD\"" "$3"
    check_vallog
}
F=${NAME}.sc

### values. the two arguments form uses the sheet of the formula
# the empty ones, A2 and B4, are not shown by output
VALUES='20\n42\n10\n10\nREF\n11\n0\n0\nhi\nhi!\nhi\nhi\nhi'
test_output $F 'GETNUM A0:A8\nGETSTRING B0:B5'                                      "$VALUES"
test_output $F 'RECALC\nRECALC\nGETNUM A0:A8\nGETSTRING B0:B5'                      "$VALUES"
# and the same from other sheet
test_output $F 'movetosheet "data 1"\nLET E0=@nval("main","A",0)+@nval("B",1)\nLEFTSTRING E1=@sval("main","B",1)#@sval("A",1)\nRECALC\nGETNUM E0\nGETSTRING E1' '41\nhi!hi'

### the formulas
test_output $F 'GETEXP A1\nGETEXP A3:A4\nGETEXP B1\nGETEXP B2' '@nval("data 1","B",@myrow)*2\n@nval({"main"}!A2,"A",0)\n@nval("A",3)\n@sval("data 1",@coltoa(0),1)#"!"\n@sval("B",0)'
# saved, and loaded again
test_output $F 'EXECUTE "w! '${NAME}'_in.sc"' 'File "'${NAME}'_in.sc" written'
test_output ${NAME}_in.sc 'GETNUM A0:A8\nGETSTRING B0:B5'                           "$VALUES"
rm -f ${NAME}_in.sc

### they are updated when the other sheet changes
CH='movetosheet "data 1"\nFILL B0:B0 5 1\nmovetosheet "main"\n'
test_output $F "${CH}GETNUM A0:A1"                                                  '5\n12'
test_output $F "${CH}UNDO\nmovetosheet \"main\"\nGETNUM A0:A1"                                            '20\n42'
test_output $F 'movetosheet "data 1"\nLEFTSTRING A1="bye"\nRECALC\nmovetosheet "main"\nGETSTRING B0:B2' 'bye\nbye!\nbye'
# the name of the sheet is in a cell
test_output $F 'LEFTSTRING A2="main"\nLET A0=@nval(A2,"A",9)\nLET A9=3\nRECALC\nGETNUM A0\nGETNUM A3' '3\n3'
# copied: the row is relative
test_output $F 'YANKAREA {"main"}!A1:A1 "a"\nGOTO E0\nPASTEYANKED {"main"} 0 "a"\nRECALC\nGETEXP E0\nGETNUM E0' '@nval("data 1","B",@myrow)*2\n40'

### errors
# what depends on them, and a cell with an error
test_output $F 'LET E0=A5+1\nLET E1=@nval("data 1","C",0)\nRECALC\nGETNUM E0:E1'     'REF\nINVALID'
# the formula remains, and works once the sheet exists
test_output $F 'LET E0=@nval("new","B",0)\nLEFTSTRING E1=@sval("new","B",1)\nGETEXP E0\nnewsheet "new"\nmovetosheet "new"\nLET B0=7\nLEFTSTRING B1="t"\nmovetosheet "main"\nRECALC\nGETNUM E0\nGETSTRING E1' '@nval("new","B",0)\n7\nt'
# the cell uses itself
test_output $F 'LET E0=@nval("E",0)'                                                'Circular reference in eval (cell E0)'
test_output $F 'LET E0=@nval("main","E",0)+1'                                       'Circular reference in eval (cell E0)'
test_output $F 'LEFTSTRING E0=@sval("main","E",0)'                                  'Circular reference in seval (cell E0)\nCircular reference in seval (cell E0)'
# but not if it is the same position of other sheet
test_output $F 'LET B0=@nval("data 1","B",0)\nRECALC\nGETNUM B0'                    '20'

### a sheet that is deleted
test_output $F 'movetosheet "data 1"\ndelsheet!\nRECALC\nGETNUM A0:A1\nGETNUM A4\nGETSTRING B0' 'REF\nREF\nREF'

### it is evaluated after the cells it uses, no matter the sheet
echo -e 'newsheet "a"\nnewsheet "b"\nmovetosheet "a"\nlet A0 = @nval("b","A",0)+1\nlet A1 = 3\nmovetosheet "b"\nlet A0 = @nval("b","A",1)+1\nlet A1 = @nval("a","A",1)+1\nmovetosheet "a"\ngoto A0' > ${NAME}_in.sc
test_output ${NAME}_in.sc 'GETNUM A0'                                               '6'
test_output ${NAME}_in.sc 'FILL A1:A1 10 1\nGETNUM A0'                              '13'
rm -f ${NAME}_in.sc

### with the interface
KEYS='j j j j j j j j j =@nval("data\x201","B",0)\n l \\"@sval("data\x201","A",1)\n gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
assert "keys $F '' \"\$KEYS\" '' | tail -1" '20.00,hi'
check_vallog curses

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
